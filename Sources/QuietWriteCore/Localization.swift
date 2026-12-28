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

/// 应用界面语言。rawValue 用于 `settings.json` 持久化，保持稳定。
public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case zh = "zh"
    case en = "en"

    public var id: String { rawValue }

    /// 使用各语言自身名称，不随界面语言变化。
    public var displayName: String {
        switch self {
        case .zh: return "简体中文"
        case .en: return "English"
        }
    }

    public var localeIdentifier: String {
        switch self {
        case .zh: return "zh-Hans"
        case .en: return "en"
        }
    }

    public var speechLocaleIdentifier: String {
        switch self {
        case .zh: return "zh-CN"
        case .en: return "en-US"
        }
    }

    /// 系统首选语言为简体中文/繁体中文时使用中文，否则英文。
    public static func suggested(preferredLanguages: [String]) -> AppLanguage {
        guard let first = preferredLanguages.first else { return .en }
        return first.lowercased().hasPrefix("zh") ? .zh : .en
    }

    public static func suggestedForSystem() -> AppLanguage {
        suggested(preferredLanguages: Locale.preferredLanguages)
    }
}

/// 当前界面语言与字符串查表入口。
public enum L10n {
    public static var language: AppLanguage = .zh

    public static func localize(_ key: String) -> String {
        guard language == .en else { return key }
        if let value = EnglishStrings.table[key], !value.isEmpty {
            return value
        }
        #if DEBUG
        assertionFailure("Missing English translation for: \(key)")
        #endif
        return key
    }

    public static func format(_ key: String, _ args: [CVarArg]) -> String {
        guard language == .en else {
            return String(format: key, locale: Locale(identifier: "zh_CN"), arguments: args)
        }
        let template = localize(key)
        return String(format: template, locale: Locale(identifier: "en_US"), arguments: args)
    }

    public static func english(_ key: String) -> String {
        EnglishStrings.table[key] ?? ""
    }

    /// 提取 printf 格式占位符（忽略 `%%`），用于译文占位符一致性测试。
    public static func formatSpecifiers(in text: String) -> [String] {
        let pattern = #"(?<!%)(%(?:\d+\$)?[-+#0 ]*\d*(?:\.\d+)?[diuXxOfFeEgGcSa@])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            return ns.substring(with: match.range(at: 1))
        }
    }
}

/// 按当前界面语言返回中文原文或英文译文。
public func L(_ key: String) -> String {
    L10n.localize(key)
}

/// 带 printf 占位符的本地化文案；中文 key 与英文译文都使用 `%@` / `%d` 等占位符。
public func LF(_ key: String, _ args: CVarArg...) -> String {
    L10n.format(key, args)
}
