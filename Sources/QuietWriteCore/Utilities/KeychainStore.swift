// Copyright 2026 Quill contributors
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Foundation
import Security

public enum KeychainStore {
    public static let service = "com.quietwrite.app"
    public static let chatKeyAccount = "chat.apiKey"
    public static let embeddingKeyAccount = "embedding.apiKey"

    /// 仅供测试：开启后所有读写走进程内字典，完全不触碰系统钥匙串。
    /// 测试进程默认开启，即使某个新测试忘了显式打开也不会弹钥匙串密码框。
    public static var usesInMemoryStore = isRunningUnderTests

    private static let isRunningUnderTests: Bool = {
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil || env["XCTestBundlePath"] != nil { return true }
        let name = ProcessInfo.processInfo.processName
        return name == "swiftpm-testing-helper" || name == "xctest"
    }()

    private static var memoryStore: [String: String] = [:]

    /// 仅供测试：显式启用内存替身并清空其中的测试数据。
    public static func enableInMemoryStoreForTesting() {
        usesInMemoryStore = true
        memoryStore.removeAll()
    }

    public static func resetForTesting() {
        usesInMemoryStore = false
        memoryStore.removeAll()
    }

    /// 每个模型配置（ChatProfile）独立保存一条 API Key；旧版 `chatKeyAccount` 作为首次升级回退。
    public static func chatKeyAccount(forProfile id: String) -> String {
        "chat.profile.\(id)"
    }

    /// 保存 API Key。空字符串表示删除已保存的 Key。
    /// 先更新已有条目、仅在不存在时新增，避免写入失败时把旧 Key 先删掉。
    @discardableResult
    public static func save(_ value: String, account: String) -> Bool {
        if usesInMemoryStore {
            if value.isEmpty { memoryStore.removeValue(forKey: account) }
            else { memoryStore[account] = value }
            return true
        }
        if value.isEmpty {
            delete(account: account)
            return true
        }
        guard let data = value.data(using: .utf8) else { return false }
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    public static func read(account: String) -> String {
        if usesInMemoryStore { return memoryStore[account] ?? "" }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            return ""
        }
        return value
    }

    /// 把旧版本按默认可访问性保存的 Key 迁移为「仅本机可用、不随备份同步」。
    public static func migrateAccessibility(accounts: [String] = [chatKeyAccount, embeddingKeyAccount]) {
        if usesInMemoryStore { return }
        let target = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
        for account in accounts {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnAttributes as String: true,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
                  let dict = item as? [String: Any],
                  let data = dict[kSecValueData as String] as? Data,
                  let value = String(data: data, encoding: .utf8), !value.isEmpty else { continue }
            if (dict[kSecAttrAccessible as String] as? String) == target { continue }
            _ = save(value, account: account)
        }
    }

    public static func delete(account: String) {
        if usesInMemoryStore {
            memoryStore.removeValue(forKey: account)
            return
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
