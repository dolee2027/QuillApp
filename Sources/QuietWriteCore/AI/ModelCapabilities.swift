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

/// 视觉能力启发式：用于决定是否允许在当前模型下附加图片，不做硬保证。
public enum ModelCapabilities {
    public static func supportsVision(kind: ChatProviderKind, model: String) -> Bool {
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if m.isEmpty { return false }
        // 明确的视觉模型标记优先（避免被下面的纯文本前缀误伤，如 qwen3-vl / gpt-4o / glm-4v）。
        if m.contains("vl") || m.contains("vision") || m.contains("llava") || m.contains("gemma3")
            || m.contains("minicpm-v") || m.contains("moondream") || m.contains("llama3.2-vision") {
            return true
        }
        if m.hasPrefix("gpt-4o") || m.hasPrefix("gpt-4.1") || m.hasPrefix("gpt-4-turbo") || m.hasPrefix("gpt-5")
            || m.contains("claude") || m.contains("gemini") || m.hasPrefix("glm-4v")
            || m.contains("doubao-seed") || m.contains("doubao-1-5-vision") {
            return true
        }
        // 典型的纯文本模型。
        let textOnlyMarkers = [
            "deepseek-chat", "deepseek-reasoner", "deepseek-r1", "deepseek-v3",
            "qwen-plus", "qwen-turbo", "qwen-max", "qwen3", "qwen2.5", "qwen2",
            "glm-4-flash", "glm-4-plus", "glm-4.6", "glm-4-air",
            "moonshot-v1", "kimi-k2",
            "llama3.2", "llama3.1", "llama3", "mistral", "gemma2", "phi3", "bge", "embed",
            "gpt-3.5", "o1-mini", "o3-mini", "o1", "o3",
        ]
        if textOnlyMarkers.contains(where: { m.hasPrefix($0) || m.contains("/" + $0) || m.contains(":" + $0) }) {
            return false
        }
        if m.contains("qwen3") || m.contains("qwen-plus") || m.contains("qwen-turbo") || m.contains("qwen-max") {
            return false
        }
        // 无法判断时允许尝试，由服务端报错或用户切换模型。
        return true
    }
}
