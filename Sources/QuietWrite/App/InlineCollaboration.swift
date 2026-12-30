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
import CoreGraphics
import QuietWriteCore

/// 原位协作条的阶段。
enum InlinePhase: Equatable {
    case command
    case results
    case running
    case discussion
    case preview
    case verification
    case error
}

/// 「找积累」没有结果时的三种状态，用来区分是没检索、没建索引，还是确实没找到。
enum InlineEmptyReason: Equatable {
    case notSearched
    case noIndex
    case noResults
}

/// 原位协作条里按下的键。纯值事件，便于在状态机里测试。
enum InlineEvent: Equatable {
    case digit(Int)
    case up
    case down
    case submit
    case leaveToSection
    case viewOriginal
    case escape
}

/// 状态机吐出的副作用，由 AppModel 执行。
enum InlineEffect: Equatable {
    case none
    case run(QuickDelegate)
    case cancelRun
    case close
    case acceptSuggestion
    case insertResultCitation(Int)
    case saveResultCandidate(Int)
    case openResult(Int)
    case insertVerificationCitation(Int)
    case openVerificationSource(Int)
}

/// 一次原位协作会话的全部状态。锚点与目标在呼出时捕获，之后正文若变化由副作用层校验。
struct InlineSession: Equatable {
    var target: AICapturedTarget
    var anchor: CGPoint
    var phase: InlinePhase = .command
    var input: String = ""
    var highlightedAction: QuickDelegate = .findAccumulation
    var action: QuickDelegate? = nil
    var results: [RetrievedSnippet] = []
    var emptyReason: InlineEmptyReason? = nil
    var highlightedResult: Int = 0
    var streamText: String = ""
    var suggestion: Suggestion? = nil
    var verificationSources: [SentSource] = []
    var highlightedSource: Int = 0
    var errorText: String? = nil
    var notice: String? = nil
    /// 每次回到命令输入阶段递增，视图据此把焦点交还给输入框。
    var focusSerial: Int = 0

    init(target: AICapturedTarget, anchor: CGPoint) {
        self.target = target
        self.anchor = anchor
    }

    var selectedAction: QuickDelegate { action ?? highlightedAction }

    /// 浮层大致高度，用于决定贴选区上方还是下方。
    var estimatedHeight: CGFloat {
        switch phase {
        case .command: return 108
        case .running: return 116
        case .results:
            if results.isEmpty { return 126 }
            return min(310, 92 + CGFloat(results.count) * 70)
        case .discussion: return 214
        case .preview: return 236
        case .verification:
            if verificationSources.isEmpty { return 200 }
            return min(320, 150 + CGFloat(verificationSources.count) * 52)
        case .error: return 116
        }
    }

    mutating func handle(_ event: InlineEvent) -> InlineEffect {
        switch phase {
        case .command:
            return handleCommand(event)
        case .running:
            switch event {
            case .escape:
                phase = .command
                streamText = ""
                notice = nil
                focusSerial += 1
                return .cancelRun
            default:
                return .none
            }
        case .results:
            return handleResults(event)
        case .discussion:
            switch event {
            case .escape:
                returnToCommand()
                return .none
            case .submit, .leaveToSection:
                return .close
            default:
                return .none
            }
        case .preview:
            switch event {
            case .escape:
                suggestion = nil
                returnToCommand()
                return .none
            case .submit:
                return .acceptSuggestion
            default:
                return .none
            }
        case .verification:
            return handleVerification(event)
        case .error:
            switch event {
            case .escape:
                errorText = nil
                returnToCommand()
                return .none
            case .submit:
                if let action {
                    errorText = nil
                    notice = nil
                    streamText = ""
                    phase = .running
                    return .run(action)
                }
                returnToCommand()
                return .none
            default:
                return .none
            }
        }
    }

    private mutating func handleCommand(_ event: InlineEvent) -> InlineEffect {
        switch event {
        case .digit(let d):
            guard let delegate = QuickDelegate.forDigit(d) else { return .none }
            highlightedAction = delegate
            return start(delegate)
        case .up:
            highlightedAction = neighbor(highlightedAction, step: -1)
            return .none
        case .down:
            highlightedAction = neighbor(highlightedAction, step: 1)
            return .none
        case .submit:
            return start(highlightedAction)
        case .escape:
            return .close
        case .leaveToSection, .viewOriginal:
            return .none
        }
    }

    private mutating func handleResults(_ event: InlineEvent) -> InlineEffect {
        switch event {
        case .up:
            guard !results.isEmpty else { return .none }
            highlightedResult = (highlightedResult - 1 + results.count) % results.count
            notice = nil
            return .none
        case .down:
            guard !results.isEmpty else { return .none }
            highlightedResult = (highlightedResult + 1) % results.count
            notice = nil
            return .none
        case .submit:
            guard results.indices.contains(highlightedResult) else { return .none }
            return .insertResultCitation(highlightedResult)
        case .leaveToSection:
            guard results.indices.contains(highlightedResult) else { return .none }
            return .saveResultCandidate(highlightedResult)
        case .viewOriginal:
            guard results.indices.contains(highlightedResult) else { return .none }
            return .openResult(highlightedResult)
        case .escape:
            returnToCommand()
            return .none
        case .digit:
            return .none
        }
    }

    private mutating func handleVerification(_ event: InlineEvent) -> InlineEffect {
        switch event {
        case .up:
            guard !verificationSources.isEmpty else { return .none }
            highlightedSource = (highlightedSource - 1 + verificationSources.count) % verificationSources.count
            return .none
        case .down:
            guard !verificationSources.isEmpty else { return .none }
            highlightedSource = (highlightedSource + 1) % verificationSources.count
            return .none
        case .submit:
            guard verificationSources.indices.contains(highlightedSource) else { return .none }
            return .insertVerificationCitation(highlightedSource)
        case .viewOriginal:
            guard verificationSources.indices.contains(highlightedSource) else { return .none }
            return .openVerificationSource(highlightedSource)
        case .escape:
            returnToCommand()
            return .none
        case .leaveToSection, .digit:
            return .none
        }
    }

    private mutating func start(_ delegate: QuickDelegate) -> InlineEffect {
        action = delegate
        highlightedAction = delegate
        notice = nil
        errorText = nil
        streamText = ""
        suggestion = nil
        results = []
        emptyReason = nil
        highlightedResult = 0
        verificationSources = []
        highlightedSource = 0
        phase = .running
        return .run(delegate)
    }

    private mutating func returnToCommand() {
        phase = .command
        notice = nil
        results = []
        emptyReason = nil
        streamText = ""
        verificationSources = []
        highlightedSource = 0
        focusSerial += 1
    }

    private func neighbor(_ current: QuickDelegate, step: Int) -> QuickDelegate {
        let all = QuickDelegate.allCases
        guard let index = all.firstIndex(of: current) else { return .findAccumulation }
        let next = (index + step + all.count) % all.count
        return all[next]
    }
}
