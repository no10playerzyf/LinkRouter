import Foundation
import AppKit

@MainActor
func runVerification() {
    let store = RouterStore.shared
    print("检测到已安装浏览器：", store.browsers.map { "\($0.name)(\($0.bundleID))" }.joined(separator: ", "))

    let testConfig = RouterConfig.makeDefault(installedBrowsers: store.browsers)
    assert(testConfig.defaultBrowserBundleID == "com.microsoft.edgemac", "默认兜底应为 Edge")

    // 测试 1：Gemini -> Chrome
    let d1 = store.decideTargetBrowser(
        for: URL(string: "https://aistudio.google.com/prompts")!,
        source: SourceAppInfo(bundleID: "com.google.GeminiMacOS", appName: "Gemini", pid: 100, resolutionMethod: "test")
    )
    assert(d1.browser.bundleID == "com.google.Chrome", "Gemini 应走 Chrome")
    print("[PASS] Gemini -> \(d1.browser.name) (\(d1.reason))")

    // 测试 2：Antigravity (含 Electron Helper 子进程前缀) -> Chrome
    let d2 = store.decideTargetBrowser(
        for: URL(string: "https://antigravity.google/docs")!,
        source: SourceAppInfo(bundleID: "com.google.antigravity.helper", appName: "Antigravity Helper", pid: 101, resolutionMethod: "test")
    )
    assert(d2.browser.bundleID == "com.google.Chrome", "Antigravity Helper 应走 Chrome")
    print("[PASS] Antigravity (Helper) -> \(d2.browser.name) (\(d2.reason))")

    // 测试 3：Antigravity IDE -> Chrome
    let d3 = store.decideTargetBrowser(
        for: URL(string: "https://accounts.google.com/o/oauth2/auth?token=secret123")!,
        source: SourceAppInfo(bundleID: "com.google.antigravity-ide", appName: "Antigravity IDE", pid: 102, resolutionMethod: "test")
    )
    assert(d3.browser.bundleID == "com.google.Chrome", "Antigravity IDE 应走 Chrome")
    print("[PASS] Antigravity IDE -> \(d3.browser.name) (\(d3.reason))")

    // 测试 4：微信等其他应用 -> Microsoft Edge
    let d4 = store.decideTargetBrowser(
        for: URL(string: "https://mp.weixin.qq.com/s/123")!,
        source: SourceAppInfo(bundleID: "com.tencent.xinWeChat", appName: "WeChat", pid: 103, resolutionMethod: "test")
    )
    assert(d4.browser.bundleID == "com.microsoft.edgemac", "微信应走默认 Edge")
    print("[PASS] WeChat -> \(d4.browser.name) (\(d4.reason))")

    // 测试 5：当前宿主机进程溯源（验证 proc_pidpath + sysctl ppid 回溯能穿透命令行进程找到外层 .app）
    let myPID = getpid()
    if let resolved = ProcessResolver.resolveSourceApp(senderPID: myPID, lastActiveExternalApp: nil) {
        print("[PASS] 父进程链实时溯源成功：PID \(myPID) -> \(resolved.appName) (\(resolved.bundleID)) via \(resolved.resolutionMethod)")
    }

    // 测试 6：回归验证 CoreServicesUIAgent / WebKit 系统代发进程必须被过滤并回退到真实前台/顶层应用
    for sysApp in NSWorkspace.shared.runningApplications {
        if let bid = sysApp.bundleIdentifier, (bid == "com.apple.coreservices.uiagent" || bid == "com.apple.WebKit.Networking") {
            let res = ProcessResolver.resolveSourceApp(senderPID: sysApp.processIdentifier, lastActiveExternalApp: nil)
            assert(res?.bundleID != bid, "系统代发进程 \(bid) 绝不能被误判为来源应用！")
            print("[PASS] 系统代发进程已过滤：senderPID=\(sysApp.processIdentifier)(\(bid)) -> 回退识别为 \(res?.appName ?? "nil") (\(res?.bundleID ?? "nil")) via \(res?.resolutionMethod ?? "nil")")
            break
        }
    }
}

@main
enum VerifyMain {
    static func main() {
        Task { @MainActor in
            runVerification()
            exit(0)
        }
        RunLoop.main.run()
    }
}
