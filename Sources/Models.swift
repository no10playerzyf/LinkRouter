import Foundation
import AppKit
import ServiceManagement

struct BrowserOption: Identifiable, Hashable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let appURL: URL
    let icon: NSImage
}

struct SourceAppRule: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var sourceBundleID: String
    var sourceAppName: String
    var targetBrowserBundleID: String
    var isEnabled: Bool = true
}

struct DomainRule: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var domainPattern: String   // 例如 "corp.example.com"（自动匹配子域名）或 "192.168.1.10"
    var targetBrowserBundleID: String
    var isEnabled: Bool = true
}

struct RouterConfig: Codable, Equatable {
    var isRoutingEnabled: Bool = true
    var defaultBrowserBundleID: String
    var domainRulesFirst: Bool = true
    var appRules: [SourceAppRule]
    var domainRules: [DomainRule]

    static func makeDefault(installedBrowsers: [BrowserOption]) -> RouterConfig {
        let hasEdge = installedBrowsers.contains { $0.bundleID == "com.microsoft.edgemac" }
        let hasChrome = installedBrowsers.contains { $0.bundleID == "com.google.Chrome" }

        let fallbackDefault = hasEdge
            ? "com.microsoft.edgemac"
            : (installedBrowsers.first?.bundleID ?? "com.apple.Safari")
        let chromeTarget = hasChrome ? "com.google.Chrome" : fallbackDefault

        let defaultAppRules: [SourceAppRule] = [
            SourceAppRule(
                sourceBundleID: "com.google.GeminiMacOS",
                sourceAppName: "Gemini",
                targetBrowserBundleID: chromeTarget,
                isEnabled: true
            ),
            SourceAppRule(
                sourceBundleID: "com.google.antigravity",
                sourceAppName: "Antigravity",
                targetBrowserBundleID: chromeTarget,
                isEnabled: true
            ),
            SourceAppRule(
                sourceBundleID: "com.google.antigravity-ide",
                sourceAppName: "Antigravity IDE",
                targetBrowserBundleID: chromeTarget,
                isEnabled: true
            )
        ]

        return RouterConfig(
            isRoutingEnabled: true,
            defaultBrowserBundleID: fallbackDefault,
            domainRulesFirst: true,
            appRules: defaultAppRules,
            domainRules: []
        )
    }
}

struct RouteLogEntry: Identifiable {
    let id = UUID()
    let timestamp: Date
    let sanitizedURL: String
    let sourceDescription: String
    let targetBrowserName: String
    let matchedRuleDescription: String
}
