import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var store: RouterStore
    @State private var selectedTab: Int = 0
    @State private var newDomainPattern: String = ""
    @State private var newDomainBrowserID: String = "com.microsoft.edgemac"

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(spacing: 14) {
            statusHeaderCard
            globalControlsCard

            Picker("视图", selection: $selectedTab) {
                Text("来源应用规则 (\(store.config.appRules.count))").tag(0)
                Text("域名/IP 规则 (\(store.config.domainRules.count))").tag(1)
                Text("最近分流日志 (\(store.recentLogs.count))").tag(2)
            }
            .pickerStyle(.segmented)

            Group {
                if selectedTab == 0 {
                    appRulesSection
                } else if selectedTab == 1 {
                    domainRulesSection
                } else {
                    logsSection
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let msg = store.statusMessage {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(msg)
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("关闭") { store.statusMessage = nil }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
                .padding(8)
                .background(Color.orange.opacity(0.1))
                .cornerRadius(8)
            }
        }
        .padding(16)
        .frame(minWidth: 640, minHeight: 500)
        .onAppear {
            store.refreshBrowsers()
            if !store.browsers.contains(where: { $0.bundleID == newDomainBrowserID }) {
                newDomainBrowserID = store.config.defaultBrowserBundleID
            }
        }
    }

    // MARK: - 顶部默认浏览器状态卡片

    private var statusHeaderCard: some View {
        HStack(spacing: 12) {
            Image(systemName: store.isDefaultBrowser ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 24))
                .foregroundColor(store.isDefaultBrowser ? .green : .orange)

            VStack(alignment: .leading, spacing: 3) {
                if store.isDefaultBrowser {
                    Text("已生效：LinkRouter 当前为系统默认浏览器")
                        .font(.headline)
                    Text("点击外部链接时将按下方规则自动分流，无弹窗无闪烁")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    Text("尚未接管：当前系统默认浏览器为「\(store.currentSystemDefaultName)」")
                        .font(.headline)
                    Text("请先将 LinkRouter 设为系统默认浏览器，分流规则才能生效")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            if !store.isDefaultBrowser {
                Button("设为系统默认浏览器") {
                    store.requestSetAsDefaultBrowser()
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("刷新状态") {
                    store.refreshSystemStatus()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(store.isDefaultBrowser ? Color.green.opacity(0.10) : Color.orange.opacity(0.12))
        )
    }

    // MARK: - 全局兜底浏览器与开关

    private var globalControlsCard: some View {
        HStack(spacing: 18) {
            HStack(spacing: 8) {
                Text("默认兜底浏览器：")
                    .fontWeight(.medium)
                Picker("", selection: $store.config.defaultBrowserBundleID) {
                    ForEach(store.browsers) { browser in
                        Text(browser.name).tag(browser.bundleID)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }

            Divider().frame(height: 18)

            Toggle("启用分流规则", isOn: $store.config.isRoutingEnabled)
                .toggleStyle(.switch)

            Toggle("开机自启", isOn: Binding(
                get: { store.launchAtLogin },
                set: { store.setLaunchAtLogin($0) }
            ))
            .toggleStyle(.switch)

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }

    // MARK: - 来源应用规则列表

    private var appRulesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("从以下应用点击网页链接时，使用指定浏览器打开；其余应用走「\(store.browserName(for: store.config.defaultBrowserBundleID))」")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Button {
                    pickApplicationToAddRule()
                } label: {
                    Label("选择应用添加规则…", systemImage: "plus")
                }
            }

            List {
                ForEach($store.config.appRules) { $rule in
                    HStack(spacing: 12) {
                        Toggle("", isOn: $rule.isEnabled)
                            .labelsHidden()

                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.sourceAppName)
                                .fontWeight(.medium)
                            Text(rule.sourceBundleID)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        Image(systemName: "arrow.right")
                            .foregroundColor(.secondary)
                            .font(.caption)

                        Picker("", selection: $rule.targetBrowserBundleID) {
                            ForEach(store.browsers) { browser in
                                Text(browser.name).tag(browser.bundleID)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)

                        Button(role: .destructive) {
                            let targetID = rule.id
                            store.config.appRules.removeAll { $0.id == targetID }
                        } label: {
                            Image(systemName: "trash")
                                .foregroundColor(.red.opacity(0.8))
                        }
                        .buttonStyle(.borderless)
                        .help("删除此规则")
                    }
                    .padding(.vertical, 3)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
        }
    }

    // MARK: - 域名/IP 规则列表

    private var domainRulesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle("域名规则优先于来源应用规则（适合固定单位内网 OA 域名走特定浏览器）", isOn: $store.config.domainRulesFirst)
                    .font(.caption)
                Spacer()
            }

            HStack(spacing: 8) {
                TextField("输入域名后缀或 IP（如 corp.example.com 或 192.168.1.10）", text: $newDomainPattern)
                    .textFieldStyle(.roundedBorder)

                Picker("", selection: $newDomainBrowserID) {
                    ForEach(store.browsers) { browser in
                        Text(browser.name).tag(browser.bundleID)
                    }
                }
                .labelsHidden()
                .frame(width: 165)

                Button("添加") {
                    let trimmed = newDomainPattern.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    store.config.domainRules.append(
                        DomainRule(
                            domainPattern: trimmed,
                            targetBrowserBundleID: newDomainBrowserID,
                            isEnabled: true
                        )
                    )
                    newDomainPattern = ""
                }
                .disabled(newDomainPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if store.config.domainRules.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Text("暂无域名分流规则")
                        .foregroundColor(.secondary)
                    Text("提示：可添加企业内网域名 → Microsoft Edge，确保任何地方点开内网链接都固定走指定浏览器")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))
            } else {
                List {
                    ForEach($store.config.domainRules) { $rule in
                        HStack(spacing: 12) {
                            Toggle("", isOn: $rule.isEnabled)
                                .labelsHidden()

                            Text(rule.domainPattern)
                                .font(.system(.body, design: .monospaced))

                            Spacer()

                            Image(systemName: "arrow.right")
                                .foregroundColor(.secondary)
                                .font(.caption)

                            Picker("", selection: $rule.targetBrowserBundleID) {
                                ForEach(store.browsers) { browser in
                                    Text(browser.name).tag(browser.bundleID)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)

                            Button(role: .destructive) {
                                let targetID = rule.id
                                store.config.domainRules.removeAll { $0.id == targetID }
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundColor(.red.opacity(0.8))
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 3)
                    }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
            }
        }
    }

    // MARK: - 内存脱敏日志

    private var logsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("仅保存在内存中（最多 30 条），自动剥离 URL 参数（?query），退出即销毁不落盘")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Button("清空日志") {
                    store.recentLogs.removeAll()
                }
                .disabled(store.recentLogs.isEmpty)
            }

            if store.recentLogs.isEmpty {
                VStack {
                    Spacer()
                    Text("暂无分流记录")
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))
            } else {
                List(store.recentLogs) { log in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(Self.timeFormatter.string(from: log.timestamp))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundColor(.secondary)
                            Text("\(log.sourceDescription) → \(log.targetBrowserName)")
                                .fontWeight(.medium)
                            Spacer()
                            Text(log.matchedRuleDescription)
                                .font(.caption)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.12))
                                .cornerRadius(4)
                        }
                        Text(log.sanitizedURL)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
            }
        }
    }

    // MARK: - 选择本地 .app 添加来源规则

    private func pickApplicationToAddRule() {
        let panel = NSOpenPanel()
        panel.title = "选择来源应用程序"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        guard panel.runModal() == .OK else { return }

        let preferChrome = store.browsers.contains { $0.bundleID == "com.google.Chrome" }
        let defaultTarget = preferChrome ? "com.google.Chrome" : store.config.defaultBrowserBundleID

        for url in panel.urls {
            guard let bundle = Bundle(url: url),
                  let bid = bundle.bundleIdentifier else {
                continue
            }
            if store.config.appRules.contains(where: { $0.sourceBundleID.caseInsensitiveCompare(bid) == .orderedSame }) {
                continue
            }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent

            store.config.appRules.append(
                SourceAppRule(
                    sourceBundleID: bid,
                    sourceAppName: name,
                    targetBrowserBundleID: defaultTarget,
                    isEnabled: true
                )
            )
        }
    }
}
