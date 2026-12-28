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

/// 计划模式中单个步骤的类别，决定提示词与操作按钮。
public enum AIPlanStepKind: String, Codable, CaseIterable, Sendable {
    case analysis
    case draft
    case revise
    case verify

    public var title: String {
        switch self {
        case .analysis: return L("分析")
        case .draft: return L("起草")
        case .revise: return L("改写")
        case .verify: return L("查证")
        }
    }

    public var symbolName: String {
        switch self {
        case .analysis: return "lightbulb"
        case .draft: return "square.and.pencil"
        case .revise: return "text.badge.checkmark"
        case .verify: return "checkmark.seal"
        }
    }

    public static func parse(_ raw: String) -> AIPlanStepKind {
        switch raw.lowercased() {
        case "analysis", "analyse", "analyze", "分析": return .analysis
        case "draft", "write", "起草", "写作": return .draft
        case "revise", "edit", "rewrite", "改写", "润色": return .revise
        case "verify", "check", "source", "查证", "核实": return .verify
        default: return .draft
        }
    }
}

public struct AIPlanStepDraft: Equatable, Sendable {
    public var title: String
    public var detail: String
    public var kind: AIPlanStepKind

    public init(title: String, detail: String = "", kind: AIPlanStepKind = .draft) {
        self.title = title
        self.detail = detail
        self.kind = kind
    }
}

public struct AIPlanDraft: Equatable, Sendable {
    public var title: String
    public var intro: String
    public var steps: [AIPlanStepDraft]

    public init(title: String, intro: String = "", steps: [AIPlanStepDraft]) {
        self.title = title
        self.intro = intro
        self.steps = steps
    }

    /// 回填到输入框的纯文本摘要，便于作者继续调整计划。
    public var summaryText: String {
        var lines: [String] = [L("请调整下面的写作计划："), LF("标题：%@", title)]
        if !intro.isEmpty { lines.append(LF("思路：%@", intro)) }
        for (index, step) in steps.enumerated() {
            let detail = step.detail.isEmpty ? "" : "——" + step.detail
            lines.append("\(index + 1). [\(step.kind.title)] \(step.title)\(detail)")
        }
        return lines.joined(separator: "\n")
    }
}

public enum AIPlanParser {
    /// 容错解析模型返回的计划 JSON（允许 ``` 代码围栏与前后说明文字）。
    public static func parse(_ raw: String) -> AIPlanDraft? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        let json = String(text[start...end])
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let rawSteps = (obj["steps"] as? [[String: Any]]) ?? []
        var steps: [AIPlanStepDraft] = []
        for item in rawSteps {
            guard let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty else { continue }
            let detail = (item["detail"] as? String) ?? (item["description"] as? String) ?? ""
            let kind = AIPlanStepKind.parse((item["kind"] as? String) ?? (item["type"] as? String) ?? "draft")
            steps.append(AIPlanStepDraft(title: title, detail: detail.trimmingCharacters(in: .whitespacesAndNewlines), kind: kind))
        }
        guard !steps.isEmpty else { return nil }
        let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let intro = (obj["intro"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return AIPlanDraft(title: title?.isEmpty == false ? title! : L("写作计划"), intro: intro, steps: steps)
    }
}
