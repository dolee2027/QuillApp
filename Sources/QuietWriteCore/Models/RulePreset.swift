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

/// 规则页可一键插入的预设文本。插入后就是普通自由文本，可继续改写或删除。
public struct RulePreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let summary: String
    public let text: String

    public init(id: String, title: String, summary: String, text: String) {
        self.id = id
        self.title = title
        self.summary = summary
        self.text = text
    }

    public static var all: [RulePreset] {
        [
            RulePreset(id: "general",
                       title: L("全局规则"),
                       summary: L("语言、结论与诚实边界"),
                       text: L("""
                       ## 通用
                       - 始终使用简体中文，直接回答，不寒暄。
                       - 先给结论，再展开理由；不确定就明确说不确定。
                       - 不编造资料、引文、数据或出处；没有依据时说明「资料里没有找到」。
                       """)),
            RulePreset(id: "citation",
                       title: L("引用规范"),
                       summary: L("不伪造书目，分清引文与转述"),
                       text: L("""
                       ## 引用
                       - 只引用真正读过的资料，不把二手转述冒充原文。
                       - 正文用编号引用；书目信息不全时先放到待补，不编造作者、出版社、年份、页码。
                       - 引文与自己的转述要分清，转述不写成引号里的原文。
                       """)),
            RulePreset(id: "nonfiction",
                       title: L("学术与非虚构写作"),
                       summary: L("论证、段落与语气"),
                       text: L("""
                       ## 写作
                       - 每段只推进一个意思，段首句承担论点。
                       - 例子服务于论点，不用空泛形容词堆砌。
                       - 少用「值得注意的是」「不难发现」这类套话。
                       - 保留作者的语气和判断，不把文章改成四平八稳的说明文。
                       """)),
            RulePreset(id: "copyedit",
                       title: L("编辑校对"),
                       summary: L("只改清楚，不改事实与语气"),
                       text: L("""
                       ## 校对
                       - 只改语法、标点和清晰度，不改变事实、立场与语气。
                       - 能删的虚词就删，能短的句子就短。
                       - 保持术语前后一致，不随意替换作者用词。
                       - 不改动直接引语和书目信息。
                       """)),
        ]
    }
}
