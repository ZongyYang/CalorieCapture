import SwiftUI
import SwiftData
import Security
import UIKit

struct GitHubCredentials: Codable {
    let token: String
    let key: String
}

enum GitHubSyncKeychain {
    private static let service = "com.zyyang116.caloriecapture.github-sync"
    private static let account = "github-token"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    static func read() -> GitHubCredentials? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(GitHubCredentials.self, from: data)
    }
    static func save(_ credentials: GitHubCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw KeychainError.unavailable }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw KeychainError.unavailable }
    }
    static func remove() { SecItemDelete(query as CFDictionary) }
    enum KeychainError: LocalizedError { case unavailable; var errorDescription: String? { "无法保存令牌到钥匙串" } }
}

struct GitHubSyncSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var token = ""
    @State private var key = ""
    @State private var confirmUpload = false
    @State private var copied = false
    @State private var disputes: [SyncDispute] = []
    @State private var choices: [String: SyncChoice] = [:]
    @State private var saveToken = true
    @State private var busy = false
    @State private var message = ""
    @AppStorage("github.sync.auto") private var automaticSync = false
    @AppStorage("github.sync.status") private var automaticStatus = ""

    var body: some View {
        Form {
            Section("数据仓库") {
                LabeledContent("GitHub", value: "ZongyYang/CalorieCapture-data")
                Text("仅同步食物记录和习惯。上传前加密，编辑和删除也会同步。每次同步前在本机备份。")
                    .font(.footnote).foregroundStyle(.secondary)
                Link("打开网页版", destination: URL(string: "https://zongyyang.github.io/CalorieCapture/web/")!)
            }
            Section("同步密钥") {
                SecureField("首次使用请生成，已有密钥请粘贴", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: key) { _, _ in copied = false }
                if key.isEmpty {
                    Button("生成新密钥") { key = SyncCipher.generateKey() }
                } else {
                    Button(copied ? "已复制（2 分钟后过期）" : "复制同步密钥") {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": key]], options: [.expirationDate: Date().addingTimeInterval(120)])
                        copied = true
                    }
                }
                Text("请在密码管理器中另存密钥，网页端也需要它。密钥丢失后无法解密云端记录。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("访问令牌") {
                SecureField("GitHub 访问令牌", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("在本机钥匙串保存令牌和同步密钥", isOn: $saveToken)
                Link("如何创建仅限数据仓库的令牌", destination: URL(string: "https://docs.github.com/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens")!)
                Text("请使用仅授权 CalorieCapture-data 仓库 Contents 读写的细粒度令牌。不要把令牌发送到聊天中。")
                    .font(.footnote).foregroundStyle(.secondary)
                if GitHubSyncKeychain.read() != nil {
                    Button("移除本机凭据", role: .destructive) {
                        GitHubSyncKeychain.remove(); token = ""; key = ""; automaticSync = false
                        automaticStatus = ""; message = ""
                    }
                }
            }
            if !disputes.isEmpty {
                Section("选择要保留的版本，再点立即同步") {
                    ForEach(disputes) { dispute in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("本机：\(SyncDispute.label(dispute.local))").font(.footnote)
                            Text("云端：\(SyncDispute.label(dispute.remote))").font(.footnote)
                            Picker("保留", selection: Binding(
                                get: { choices[dispute.id]?.keepLocal },
                                set: { option in
                                    choices[dispute.id] = option.map { SyncChoice(dispute: dispute, keepLocal: $0) }
                                }
                            )) {
                                Text("待选择").tag(nil as Bool?)
                                Text("本机").tag(Optional(true))
                                Text("云端").tag(Optional(false))
                            }.pickerStyle(.segmented)
                        }
                    }
                }
            }
            Section("同步") {
                Toggle("打开 App 或记录变化时自动同步", isOn: $automaticSync)
                    .disabled(GitHubSyncKeychain.read() == nil)
                Button(busy ? "正在同步…" : "立即同步") {
                    if GitHubSyncKeychain.read()?.key == key { Task { await sync() } }
                    else { confirmUpload = true }
                }
                .disabled(busy || key.isEmpty || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || disputes.contains { choices[$0.id] == nil })
                .confirmationDialog("确认已另存密钥，并将本机食物记录和习惯与私有仓库双向合并？", isPresented: $confirmUpload, titleVisibility: .visible) {
                    Button("备份并同步") { Task { await sync() } }
                    Button("取消", role: .cancel) {}
                }
                if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
                if !automaticStatus.isEmpty { Text(automaticStatus).font(.footnote).foregroundStyle(.secondary) }
                Text("另一台设备新增的记录不会在本机重复写入健康 App。网页创建的记录也不会自动写入健康 App。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .disabled(busy)
        .navigationTitle("GitHub 数据同步")
        .onAppear {
            if let credentials = GitHubSyncKeychain.read() {
                token = credentials.token; key = credentials.key
            }
        }
    }

    private func sync() async {
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        busy = true; message = "正在备份并同步…"
        defer { busy = false }
        do {
            let credentials = GitHubCredentials(token: cleaned, key: key.trimmingCharacters(in: .whitespacesAndNewlines))
            let count = try await GitHubSyncCoordinator.synchronize(container: modelContext.container, token: cleaned, key: credentials.key, choices: choices)
            disputes = []; choices = [:]
            if saveToken {
                let first = GitHubSyncKeychain.read() == nil
                try GitHubSyncKeychain.save(credentials)
                if first { automaticSync = true }
            } else {
                automaticSync = false
                GitHubSyncKeychain.remove()
            }
            automaticStatus = ""
            message = "同步完成，共 \(count) 条记录和习惯。"
        } catch GitHubSyncCoordinatorError.conflicts(let rows) {
            disputes = rows
            for row in rows { choices.removeValue(forKey: row.id) }
            message = "有 \(rows.count) 项冲突，请在上方选择。"
        } catch { message = error.localizedDescription }
    }
}
