import Foundation
import AppKit
import Darwin

struct SourceAppInfo: Equatable {
    let bundleID: String
    let appName: String
    let pid: pid_t
    let resolutionMethod: String
}

enum ProcessResolver {
    static let selfBundleID = Bundle.main.bundleIdentifier ?? "local.app.LinkRouter"

    /// 根据 AppleEvent 的发送方 PID 溯源最外层 .app（支持 Electron Helper 子进程和 /usr/bin/open 父进程链回溯）
    static func resolveSourceApp(senderPID: pid_t?, lastActiveExternalApp: NSRunningApplication?) -> SourceAppInfo? {
        if let startPID = senderPID, startPID > 1 {
            var currentPID = startPID
            var visited = Set<pid_t>()

            for depth in 0..<8 {
                if currentPID <= 1 || visited.contains(currentPID) {
                    break
                }
                visited.insert(currentPID)

                // 1. 通过可执行文件路径直接定位最外层 .app 包（完美解决 Electron Helper / XPC 子进程问题）
                if let path = executablePath(for: currentPID),
                   let outerAppURL = outermostAppBundleURL(fromExecutablePath: path),
                   let bundle = Bundle(url: outerAppURL),
                   let bid = bundle.bundleIdentifier,
                   bid != selfBundleID {
                    let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                        ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                        ?? outerAppURL.deletingPathExtension().lastPathComponent
                    return SourceAppInfo(
                        bundleID: bid,
                        appName: name,
                        pid: currentPID,
                        resolutionMethod: depth == 0 ? "AppleEvent PID" : "父进程链(\(depth)层)"
                    )
                }

                // 2. 通过 NSRunningApplication 兜底检查
                if let runningApp = NSRunningApplication(processIdentifier: currentPID),
                   let bid = runningApp.bundleIdentifier,
                   bid != selfBundleID {
                    // 若是 helper bundle id，尝试取其 bundleURL 的最外层 .app
                    if let bundleURL = runningApp.bundleURL,
                       let outerURL = outermostAppBundleURL(fromExecutablePath: bundleURL.path),
                       let outerBundle = Bundle(url: outerURL),
                       let outerBID = outerBundle.bundleIdentifier,
                       outerBID != selfBundleID {
                        let name = outerURL.deletingPathExtension().lastPathComponent
                        return SourceAppInfo(
                            bundleID: outerBID,
                            appName: name,
                            pid: currentPID,
                            resolutionMethod: depth == 0 ? "RunningApp" : "父进程RunningApp"
                        )
                    }
                    let name = runningApp.localizedName ?? bid
                    return SourceAppInfo(
                        bundleID: bid,
                        appName: name,
                        pid: currentPID,
                        resolutionMethod: "RunningApp"
                    )
                }

                // 3. 如当前进程是 /usr/bin/open 等命令行工具，继续查父进程 ppid
                guard let ppid = parentPID(of: currentPID), ppid > 1 else {
                    break
                }
                currentPID = ppid
            }
        }

        // 4. 终极兜底：当前前台活动窗口（排除自身）或最近记录的外部活跃应用
        if let front = NSWorkspace.shared.frontmostApplication,
           let bid = front.bundleIdentifier,
           bid != selfBundleID {
            return SourceAppInfo(
                bundleID: bid,
                appName: front.localizedName ?? bid,
                pid: front.processIdentifier,
                resolutionMethod: "前台活动应用"
            )
        }

        if let last = lastActiveExternalApp,
           let bid = last.bundleIdentifier,
           bid != selfBundleID {
            return SourceAppInfo(
                bundleID: bid,
                appName: last.localizedName ?? bid,
                pid: last.processIdentifier,
                resolutionMethod: "最近活跃应用"
            )
        }

        return nil
    }

    private static func executablePath(for pid: pid_t) -> String? {
        // PROC_PIDPATHINFO_MAXSIZE = 4 * MAXPATHLEN = 4096
        var buffer = [CChar](repeating: 0, count: 4096)
        let ret = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard ret > 0 else { return nil }
        return String(cString: buffer)
    }

    /// 从任意嵌套路径（如 /Applications/Antigravity.app/Contents/Frameworks/...Helper.app/...）提取最外层 .app
    private static func outermostAppBundleURL(fromExecutablePath path: String) -> URL? {
        let components = (path as NSString).pathComponents
        var builtPath = ""
        for comp in components {
            if comp == "/" {
                builtPath = "/"
                continue
            }
            if builtPath == "/" {
                builtPath += comp
            } else {
                builtPath += "/" + comp
            }
            if comp.hasSuffix(".app") {
                // 跳过系统核心守护进程路径（如 CoreServices 下的 launchservices）
                if builtPath.hasPrefix("/System/Library/CoreServices/") {
                    return nil
                }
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
