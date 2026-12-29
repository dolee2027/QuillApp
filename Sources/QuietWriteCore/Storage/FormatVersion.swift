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

/// Quill 数据格式版本。
///
/// `work.json`（工程包）、`project.json`（写作项目）与正文 `*.qwdoc.json` 都记录 `schemaVersion`。
/// 工程包格式已基本稳定，但仍按 `schemaVersion` 显式演进，因此约定：
/// - 写入方总是写入当前版本；
/// - 打开方遇到**比自身更新**的版本时拒绝读写，避免旧版 Quill 把新格式写坏；
/// - 遇到更旧的版本时走迁移路径升级（旧版文库见 `LibraryMigrator`）。
public enum FormatVersion {
    /// 当前应用写出的格式版本。
    public static let current = 2

    /// 当前应用仍能直接读取的最低版本；更早的需先迁移。
    public static let minimumSupported = 1

    /// 校验读到的格式版本。高于当前版本说明文件来自更新的 Quill；低于最低版本说明需要先迁移。
    public static func validate(_ version: Int, kind: String) throws {
        if version > current {
            throw FormatVersionError.tooNew(kind: kind, found: version, supported: current)
        }
        if version < minimumSupported {
            throw FormatVersionError.tooOld(kind: kind, found: version, minimumSupported: minimumSupported)
        }
    }
}

/// 格式版本不兼容的错误。用于阻止「旧版写坏新版」与「新版误读旧版」。
public enum FormatVersionError: LocalizedError, Equatable {
    case tooNew(kind: String, found: Int, supported: Int)
    case tooOld(kind: String, found: Int, minimumSupported: Int)

    public var errorDescription: String? {
        switch self {
        case .tooNew(let kind, let found, let supported):
            return LF("这个%@由更新版本的 Quill 创建（格式版本 %d，本版支持到 %d），请升级 Quill 后再打开，以免破坏数据。",
                      kind, found, supported)
        case .tooOld(let kind, let found, let minimumSupported):
            return LF("这个%@的格式版本过旧（%d，本版最低支持 %d），请用最新版本打开并按提示升级。",
                      kind, found, minimumSupported)
        }
    }
}
