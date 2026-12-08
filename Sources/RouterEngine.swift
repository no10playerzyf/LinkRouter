import Foundation
import AppKit
import ServiceManagement

@MainActor
final class RouterStore: ObservableObject {
    static let shared = RouterStore()

    @Published var browsers: [BrowserOption] = []
    @Published var config: RouterConfig {
        didSet {
            if config != oldValue {
                saveConfig()
            }
        }
    }
    @Published var recentLogs: [RouteLogEntry] = []
    @Published var isDefaultBrowser: Bool = false
    @Published var currentSystemDefaultName: String = "未知"
    @Published var launchAtLogin: Bool = false
    @Published var statusMessage: String?

    /// 记录最近一次处于前台的非本应用进程，用于极端情况下兜底溯源
    var lastActiveExternalApp: NSRunningApplication?

    private let configFileURL: URL
    private let selfBundleID = Bundle.main.bundleIdentifier ?? "local.app.LinkRouter"

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("LinkRouter", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.configFileURL = dir.appendingPathComponent("config.json")

        let discovered = Self.discoverBrowsers(excluding: selfBundleID)
        self.browsers = discovered

        if let data = try? Data(contentsOf: configFileURL),
           let decoded = try? JSONDecoder().decode(RouterConfig.self, from: data) {
            self.config = decoded
        } else {
            let initial = RouterConfig.makeDefault(installedBrowsers: discovered)
            self.config = initial
            Self.writeConfig(initial, to: configFileURL)
        }

        refreshSystemStatus()
        observeWorkspaceActivation()
    }

    private func observeWorkspaceActivation() {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.activationPolicy == .regular,
           let bid = front.bundleIdentifier,
           !ProcessResolver.isSystemBroker(bundleID: bid, bundleOrExecPath: front.bundleURL?.path) {
            lastActiveExternalApp = front
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self = self else { return }
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               app.activationPolicy == .regular,
               let bid = app.bundleIdentifier,
               !ProcessResolver.isSystemBroker(bundleID: bid, bundleOrExecPath: app.bundleURL?.path) {
                Task { @MainActor in
                    self.lastActiveExternalApp = app
                }
            }
        }
    }

    func refreshBrowsers() {
        browsers = Self.discoverBrowsers(excluding: selfBundleID)
        refreshSystemStatus()
    }

    func refreshSystemStatus() {
        if let probeURL = URL(string: "https://example.com"),
           let handlerURL = NSWorkspace.shared.urlForApplication(toOpen: probeURL),
           let bundle = Bundle(url: handlerURL) {
            let handlerBID = bundle.bundleIdentifier ?? ""
            isDefaultBrowser = (handlerBID == selfBundleID)
            currentSystemDefaultName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? handlerURL.deletingPathExtension().lastPathComponent
        } else {
            isDefaultBrowser = false
            currentSystemDefaultName = "未检测到"
        }

        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    func requestSetAsDefaultBrowser() {
        let appURL = Bundle.main.bundleURL
        NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "http") { error in
            Task { @MainActor in
                if let error = error {
                    RouterStore.shared.statusMessage = "设置默认浏览器失败：\(error.localizedDescription)"
                } else {
                    // 同步确保 https 也绑定到本应用
                    NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "https") { _ in
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 500_000_000)
                            RouterStore.shared.refreshSystemStatus()
                        }
                    }
                }
                RouterStore.shared.refreshSystemStatus()
            }
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            statusMessage = nil
        } catch {
            statusMessage = "开机自启设置失败：\(error.localizedDescription)（请将 App 放入 /Applications 后再试）"
        }
        refreshSystemStatus()
    }

    // MARK: - 核心分流路由执行

    func route(url: URL, senderPID: pid_t?) {
        let sourceInfo = ProcessResolver.resolveSourceApp(
            senderPID: senderPID,
            lastActiveExternalApp: lastActiveExternalApp
        )

        let decision = decideTargetBrowser(for: url, source: sourceInfo)
        openURL(url, with: decision.browser)

        // 仅在内存中记录脱敏后的日志（剥离 query/fragment，绝不落盘或暴露 OAuth token）
        let sanitized = Self.sanitizeURLForLog(url)
        let sourceText: String
        if let src = sourceInfo {
            sourceText = "\(src.appName) (\(src.bundleID)) [\(src.resolutionMethod)]"
        } else {
            sourceText = "未知来源"
        }

        let entry = RouteLogEntry(
            timestamp: Date(),
            sanitizedURL: sanitized,
            sourceDescription: sourceText,
            targetBrowserName: decision.browser.name,
            matchedRuleDescription: decision.reason
        )
        recentLogs.insert(entry, at: 0)
        if recentLogs.count > 30 {
            recentLogs.removeLast(recentLogs.count - 30)
        }
    }

    func decideTargetBrowser(for url: URL, source: SourceAppInfo?) -> (browser: BrowserOption, reason: String) {
        guard config.isRoutingEnabled else {
            let fallback = browser(for: config.defaultBrowserBundleID)
            return (fallback, "分流已暂停 → 默认浏览器")
        }

        if config.domainRulesFirst {
            if let domainHit = matchDomainRule(url: url) {
                return domainHit
            }
            if let appHit = matchAppRule(source: source) {
                return appHit
            }
        } else {
            if let appHit = matchAppRule(source: source) {
                return appHit
            }
            if let domainHit = matchDomainRule(url: url) {
                return domainHit
            }
        }

        let fallback = browser(for: config.defaultBrowserBundleID)
        return (fallback, "未命中专属规则 → 默认浏览器")
    }

    private func matchAppRule(source: SourceAppInfo?) -> (browser: BrowserOption, reason: String)? {
        guard let src = source else { return nil }
        let srcID = src.bundleID.lowercased()
        for rule in config.appRules where rule.isEnabled {
            let ruleID = rule.sourceBundleID.lowercased()
            if srcID == ruleID || srcID.hasPrefix(ruleID + ".") {
                let target = browser(for: rule.targetBrowserBundleID)
                return (target, "命中应用规则：\(rule.sourceAppName)")
            }
        }
        return nil
    }

    private func matchDomainRule(url: URL) -> (browser: BrowserOption, reason: String)? {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        for rule in config.domainRules where rule.isEnabled {
            let pattern = rule.domainPattern
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !pattern.isEmpty else { continue }
            if host == pattern || host.hasSuffix("." + pattern) {
                let target = browser(for: rule.targetBrowserBundleID)
                return (target, "命中域名规则：\(rule.domainPattern)")
            }
        }
        return nil
    }

    func browser(for bundleID: String) -> BrowserOption {
        if let found = browsers.first(where: { $0.bundleID == bundleID }) {
            return found
        }
        // 如果配置的目标浏览器被移动或卸载，安全回退到列表中第一个可用浏览器或 Safari
        if let first = browsers.first {
            return first
        }
        let safariURL = URL(fileURLWithPath: "/System/Applications/Safari.app")
        return BrowserOption(
            bundleID: "com.apple.Safari",
            name: "Safari",
            appURL: safariURL,
            icon: NSWorkspace.shared.icon(forFile: safariURL.path)
        )
    }

    func browserName(for bundleID: String) -> String {
        browsers.first(where: { $0.bundleID == bundleID })?.name ?? bundleID
    }

    private func openURL(_ url: URL, with target: BrowserOption) {
        // 防死循环硬保护：绝不调用自身
        guard target.bundleID != selfBundleID else { return }
        let openConfig = NSWorkspace.OpenConfiguration()
        openConfig.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: target.appURL, configuration: openConfig) { [weak self] _, error in
            if let error = error {
                Task { @MainActor in
                    self?.statusMessage = "启动 \(target.name) 失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private static func sanitizeURLForLog(_ url: URL) -> String {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.scheme.map { "\($0)://..." } ?? "url"
        }
        let hasQuery = (comps.query != nil && !comps.query!.isEmpty)
        comps.query = nil
        comps.fragment = nil
        comps.user = nil
        comps.password = nil
        let base = comps.string ?? (url.host ?? "")
        return hasQuery ? "\(base)?…" : base
    }

    private func saveConfig() {
        Self.writeConfig(config, to: configFileURL)
    }

    private static func writeConfig(_ cfg: RouterConfig, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(cfg) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func discoverBrowsers(excluding excludedBundleID: String) -> [BrowserOption] {
        var urls: [URL] = []
        if let probe = URL(string: "https://example.com") {
            urls = NSWorkspace.shared.urlsForApplications(toOpen: probe)
        }

        let commonPaths = [
            "/Applications/Google Chrome.app",
            "/Applications/Microsoft Edge.app",
            "/Applications/Safari.app",
            "/System/Applications/Safari.app",
            "/Applications/Firefox.app",
            "/Applications/Arc.app",
            "/Applications/Brave Browser.app"
        ]
        for path in commonPaths where FileManager.default.fileExists(atPath: path) {
            let u = URL(fileURLWithPath: path)
            if !urls.contains(u) {
                urls.append(u)
            }
        }

        var seen = Set<String>()
        var results: [BrowserOption] = []

        for appURL in urls {
            guard let bundle = Bundle(url: appURL),
                  let bid = bundle.bundleIdentifier,
                  bid != excludedBundleID,
                  !seen.contains(bid) else {
                continue
            }
            seen.insert(bid)
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? appURL.deletingPathExtension().lastPathComponent
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            icon.size = NSSize(width: 18, height: 18)
            results.append(BrowserOption(bundleID: bid, name: name, appURL: appURL, icon: icon))
        }

        results.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return results
    }
}
