import Foundation
import AppKit
import CoreGraphics
import Darwin

struct SourceAppInfo: Equatable {
    let bundleID: String
    let appName: String
    let pid: pid_t
    let resolutionMethod: String
}

enum ProcessResolver {
    static let selfBundleID = Bundle.main.bundleIdentifier ?? "local.app.LinkRouter"

    /// macOS 系统内部代发 URL / XPC 的守护进程前缀（它们不是用户实际点击链接的宿主应用）
    private static let systemBrokerPrefixes: [String] = [
        "com.apple.coreservices.",
        "com.apple.webkit.",
        "com.apple.dock",
        "com.apple.loginwindow",
        "com.apple.windowmanager",
        "com.apple.systemuiserver",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.usernotificationcenter",
        "com.apple.uikitsystemapp",
        "com.apple.universalcontrol",
        "com.apple.accessibilityuiserver",
        "local.app.linkrouter",
        "local.fange.linkrouter"
    ]

    static func isSystemBroker(bundleID: String, bundleOrExecPath: String?) -> Bool {
        let lowerID = bundleID.lowercased()
        if lowerID == selfBundleID.lowercased() {
            return true
        }
        for prefix in systemBrokerPrefixes where lowerID.hasPrefix(prefix) {
            return true
        }
        if let p = bundleOrExecPath {
            // 允许 Finder（用户可能从桌面/访达双击 .webloc 链接），其余 /System/Library 与 Cryptexes 均为系统底层服务
            if p.hasPrefix("/System/Library/CoreServices/Finder.app") {
                return false
            }
            if p.hasPrefix("/System/Library/") || p.hasPrefix("/System/Volumes/") {
                return true
            }
        }
        return false
    }

    /// 四级溯源：
    /// 1. AppleEvent 发送方 PID 及父进程链（过滤 CoreServicesUIAgent / WebKit XPC 等系统代发进程）
    /// 2. 当前前台活跃常规应用（NSWorkspace.frontmostApplication）
    /// 3. 屏幕 Layer 0 最顶层常规应用窗口（CGWindowList Z-Order，无需任何额外录屏权限）
    /// 4. 最近激活过的常规外部应用记录
    static func resolveSourceApp(senderPID: pid_t?, lastActiveExternalApp: NSRunningApplication?) -> SourceAppInfo? {
        // 第 1 级：由 AppleEvent senderPID 沿父进程链向上查找真实宿主 .app
        if let startPID = senderPID, startPID > 1 {
            var currentPID = startPID
            var visited = Set<pid_t>()

            for depth in 0..<8 {
                if currentPID <= 1 || visited.contains(currentPID) {
                    break
                }
                visited.insert(currentPID)

                let execPath = executablePath(for: currentPID)

                // 1A. 通过可执行文件路径提取最外层 .app 包（穿透 Electron Helper 子进程）
                if let path = execPath,
                   let outerAppURL = outermostAppBundleURL(fromExecutablePath: path),
                   let bundle = Bundle(url: outerAppURL),
                   let bid = bundle.bundleIdentifier {
                    if isSystemBroker(bundleID: bid, bundleOrExecPath: outerAppURL.path) {
                        // 命中 CoreServicesUIAgent 等系统代发守护进程，停止沿 launchd 上溯，交给前台窗口判定
                        break
                    }
                    let name = displayName(for: bundle, fallbackURL: outerAppURL)
                    return SourceAppInfo(
                        bundleID: bid,
                        appName: name,
                        pid: currentPID,
                        resolutionMethod: depth == 0 ? "AppleEvent PID" : "父进程链(\(depth)层)"
                    )
                }

                // 1B. 通过 NSRunningApplication 检查（同样严格过滤系统代发进程）
                if let runningApp = NSRunningApplication(processIdentifier: currentPID),
                   let bid = runningApp.bundleIdentifier {
                    let appPath = runningApp.bundleURL?.path ?? execPath
                    if isSystemBroker(bundleID: bid, bundleOrExecPath: appPath) {
                        break
                    }
                    if let bundleURL = runningApp.bundleURL,
                       let outerURL = outermostAppBundleURL(fromExecutablePath: bundleURL.path),
                       let outerBundle = Bundle(url: outerURL),
                       let outerBID = outerBundle.bundleIdentifier,
                       !isSystemBroker(bundleID: outerBID, bundleOrExecPath: outerURL.path) {
                        return SourceAppInfo(
                            bundleID: outerBID,
                            appName: displayName(for: outerBundle, fallbackURL: outerURL),
                            pid: currentPID,
                            resolutionMethod: depth == 0 ? "RunningApp" : "父进程RunningApp"
                        )
                    }
                    if runningApp.activationPolicy == .regular {
                        return SourceAppInfo(
                            bundleID: bid,
                            appName: runningApp.localizedName ?? bid,
                            pid: currentPID,
                            resolutionMethod: "RunningApp"
                        )
                    }
                }

                // 1C. 如果是 /usr/bin/open 等命令行工具，继续向父进程 ppid 回溯
                guard let ppid = parentPID(of: currentPID), ppid > 1 else {
                    break
                }
                currentPID = ppid
            }
        }

        // 第 2 级：当前前台活跃常规应用（排除自身与后台 UIAgent）
        if let front = NSWorkspace.shared.frontmostApplication,
           let bid = front.bundleIdentifier,
           front.activationPolicy == .regular,
           !isSystemBroker(bundleID: bid, bundleOrExecPath: front.bundleURL?.path) {
            return SourceAppInfo(
                bundleID: bid,
                appName: front.localizedName ?? bid,
                pid: front.processIdentifier,
                resolutionMethod: "前台活动应用"
            )
        }

        // 第 3 级：屏幕最顶层常规窗口（CGWindowList Z 序，防止点击瞬间焦点短暂切给 UIAgent）
        if let topWinApp = topmostOnScreenRegularApp() {
            return topWinApp
        }

        // 第 4 级：最近一次记录的常规外部应用
        if let last = lastActiveExternalApp,
           let bid = last.bundleIdentifier,
           !isSystemBroker(bundleID: bid, bundleOrExecPath: last.bundleURL?.path) {
            return SourceAppInfo(
                bundleID: bid,
                appName: last.localizedName ?? bid,
                pid: last.processIdentifier,
                resolutionMethod: "最近活跃应用"
            )
        }

        return nil
    }

    /// 读取屏幕 Layer 0 最顶层常规应用窗口的所属进程（无需录屏权限）
    static func topmostOnScreenRegularApp() -> SourceAppInfo? {
        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for win in windowList {
            guard let layer = win[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = win[kCGWindowOwnerPID as String] as? Int32, pid > 1,
                  let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular,
                  let bid = app.bundleIdentifier,
                  !isSystemBroker(bundleID: bid, bundleOrExecPath: app.bundleURL?.path) else {
                continue
            }
            return SourceAppInfo(
                bundleID: bid,
                appName: app.localizedName ?? bid,
                pid: pid,
                resolutionMethod: "顶层活动窗口"
            )
        }
        return nil
    }

    private static func displayName(for bundle: Bundle, fallbackURL: URL) -> String {
        (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? fallbackURL.deletingPathExtension().lastPathComponent
    }

    private static func executablePath(for pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let ret = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard ret > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func outermostAppBundleURL(fromExecutablePath path: String) -> URL? {
        let components = (path as NSString).pathComponents
        var builtPath = ""
        for comp in components {
            if comp == "/" {
                builtPath = "/"
                continue
            }
            builtPath += (builtPath == "/" ? comp : "/" + comp)
            if comp.hasSuffix(".app") {
                return URL(fileURLWithPath: builtPath)
            }
        }
        return nil
    }

    private static func parentPID(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        let status = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        guard status == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}
