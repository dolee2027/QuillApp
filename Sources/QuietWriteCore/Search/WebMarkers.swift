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

/// 回答里的网络来源标记 `[W1]…[Wn]`：只允许引用本次真正提供过的来源编号。
public enum WebMarkers {
    private static let regex = try! NSRegularExpression(pattern: "\\[W([0-9]{1,2})\\]", options: [.caseInsensitive])

    /// 去掉超出 `sourceCount` 或小于 1 的编号，避免模型凭空写出不存在的来源。
    public static func sanitize(_ text: String, sourceCount: Int) -> String {
        guard !text.isEmpty else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var result = text
        for match in matches.reversed() {
            guard match.numberOfRanges >= 2 else { continue }
            let numberString = ns.substring(with: match.range(at: 1))
            let number = Int(numberString) ?? 0
            if number < 1 || number > sourceCount {
                if let range = Range(match.range, in: result) {
                    result.replaceSubrange(range, with: "")
                }
            }
        }
        // 清理删除后可能留下的双空格。
        return result.replacingOccurrences(of: "  ", with: " ")
    }

    /// 回答里实际引用到的来源序号（去重、有序）。
    public static func citedIndices(in text: String) -> [Int] {
        let ns = text as NSString
        var seen = Set<Int>()
        var ordered: [Int] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) where match.numberOfRanges >= 2 {
            guard let n = Int(ns.substring(with: match.range(at: 1))), n >= 1 else { continue }
            if seen.insert(n).inserted { ordered.append(n) }
        }
        return ordered
    }
}
