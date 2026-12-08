import AppKit
import SwiftUI
import CoreServices
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var didReceiveURLEventOnLaunch = false
    private var cancellables = Set<AnyCancellable>()

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 常驻菜单栏应用：禁止系统自动终止/突然终止（无窗口时 macOS 会将其标记为可回收）
        ProcessInfo.processInfo.disableAutomaticTermination("LinkRouter must stay resident")
        ProcessInfo.processInfo.disableSuddenTermination()

        // 在 WillFinishLaunching 阶段注册 GURL AppleEvent，确保冷启动点开链接也能第一时间捕获发送方 PID
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusBar()

        // 监听配置和日志变化自动刷新状态栏菜单
        RouterStore.shared.$config
            .sink { [weak self] _ in self?.rebuildMenu() }
            .store(in: &cancellables)

        RouterStore.shared.$recentLogs
            .sink { [weak self] _ in self?.rebuildMenu() }
            .store(in: &cancellables)

        // 若是用户手动双击启动（而非点击外部链接冷启动唤起），且尚未设为默认浏览器，则自动弹出设置窗口引导
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self = self else { return }
            if !self.didReceiveURLEventOnLaunch && !RouterStore.shared.isDefaultBrowser {
                self.showSettingsWindow()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettingsWindow()
        return true
    }

    private var lastHandledURLTime: Date = .distantPast
    private var lastHandledURLString: String = ""

    // MARK: - 拦截 http/https 打开事件并提取发送方进程 PID

    @objc private func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor) {
        didReceiveURLEventOnLaunch = true

        guard let urlString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: urlString) else {
            return
        }

        lastHandledURLTime = Date()
        lastHandledURLString = urlString

        // keySenderPIDAttr ('spid') 包含触发该链接点击事件的源进程 PID
        var senderPID: pid_t? = nil
        if let pidDesc = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr)) {
            let pidVal = pidDesc.int32Value
            if pidVal > 0 {
                senderPID = pidVal
            }
        }

        RouterStore.shared.route(url: url, senderPID: senderPID)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        didReceiveURLEventOnLaunch = true
        let now = Date()
        for url in urls {
            // 若 0.2s 内已由 handleGetURLEvent 处理过同一 URL，跳过避免重复打开
            if url.absoluteString == lastHandledURLString && now.timeIntervalSince(lastHandledURLTime) < 0.2 {
                continue
            }
            RouterStore.shared.route(url: url, senderPID: nil)
        }
    }

    // MARK: - 菜单栏图标与快捷菜单

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusIcon()
        rebuildMenu()
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let symbolName = RouterStore.shared.config.isRoutingEnabled
            ? "arrow.triangle.branch"
            : "pause.circle"
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "LinkRouter") {
            img.isTemplate = true
            button.image = img
        } else {
            button.title = "LR"
        }
    }

    private func rebuildMenu() {
        updateStatusIcon()
        let store = RouterStore.shared
        let menu = NSMenu()

        let defaultName = store.browserName(for: store.config.defaultBrowserBundleID)
        let titleItem = NSMenuItem(title: "LinkRouter（默认：\(defaultName)）", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)

        let toggleTitle = store.config.isRoutingEnabled ? "✓ 已启用规则分流" : "已暂停分流（点击恢复）"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleRouting), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        // 活跃规则摘要
        let enabledAppRules = store.config.appRules.filter(\.isEnabled)
        if !enabledAppRules.isEmpty {
            let header = NSMenuItem(title: "生效中的应用规则：", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for rule in enabledAppRules.prefix(6) {
                let targetName = store.browserName(for: rule.targetBrowserBundleID)
                let item = NSMenuItem(title: "  • \(rule.sourceAppName) → \(targetName)", action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        // 最近 5 条分流记录方便即时核验
        if !store.recentLogs.isEmpty {
            let logHeader = NSMenuItem(title: "最近分流：", action: nil, keyEquivalent: "")
            logHeader.isEnabled = false
            menu.addItem(logHeader)
            for log in store.recentLogs.prefix(5) {
                let line = "  \(log.sourceDescription.components(separatedBy: " (").first ?? "") → \(log.targetBrowserName)"
                let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
                item.toolTip = "\(log.sanitizedURL)\n(\(log.matchedRuleDescription))"
                item.isEnabled = false
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        let settingsItem = NSMenuItem(title: "分流规则设置…", action: #selector(showSettingsWindow), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "退出 LinkRouter", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func toggleRouting() {
        RouterStore.shared.config.isRoutingEnabled.toggle()
    }

    @objc func showSettingsWindow() {
        RouterStore.shared.refreshBrowsers()
        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hostingController = NSHostingController(rootView: SettingsView(store: RouterStore.shared))
        let window = NSWindow(contentViewController: hostingController)
        window.title = "LinkRouter — 浏览器链接分流设置"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 660, height: 520))
        window.center()
        window.isReleasedWhenClosed = false
        self.settingsWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

@main
enum LinkRouterMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
