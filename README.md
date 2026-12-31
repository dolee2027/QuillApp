<h1 align="center">Quill</h1>

<p align="center">一页纸，一支笔，AI 在侧。<br>写作，本该如此简单。</p>

<p align="center">
  <a href="https://github.com/dolee2027/QuillApp/releases/latest"><img src="https://img.shields.io/github/v/release/dolee2027/QuillApp?label=release" alt="release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-blue" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-6-orange" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-green" alt="Apache 2.0"></a>
</p>

<p align="center">
  <a href="https://github.com/dolee2027/QuillApp/releases/latest"><strong>下载最新版</strong></a>
  &nbsp;·&nbsp; macOS 14+ &nbsp;·&nbsp; Universal（Apple Silicon + Intel）
</p>

---

Quill（羽毛笔）把写作区、资料区和 AI 放在同一个窗口里：卷 / 章 / 小节用 Binder 组织，读书笔记与收录的内容存进唯一的资料库，作者主动做相关查询时把最相关的资料句递到手边，引用带编号并可点击回原文核对，不编造出处。AI 副驾驶支持多模型与**标准 / 计划 / 仅回答**三种模式，改稿建议以 diff 呈现，采用与否由你决定。界面支持简体中文 / English，应用内自带「帮助工程」。

## 为什么选 Quill

- **本地优先**：无账号、无遥测，正文与资料全部保存在本机；API Key 只存 macOS 钥匙串。
- **一个工程一个文件**：`.qwproj` 工程包自包含正文、资料、图片、快照与索引，双击打开、整体拷贝即备份。
- **写得了长篇**：Binder 多卷连续编辑、文内引用锚点、20 份历史快照与独立回收站，改错了随时回滚。
- **真·专注**：无边框全屏、纸上写作，带焦点模式（行 / 句 / 段）与打字机模式。
- **AI 不越权**：改写全部以 diff 呈现，可撤销；「计划」模式逐步执行，随时叫停。
- **能带出去**：导出 Markdown / TXT / Word `.docx`（默认出版样式）/ PDF，或把正文投影到 Git 仓库、iCloud Drive 获得版本历史。

## 功能一览

- **写作**：标题 / 引用 / 常用列表、粗斜体、图片与表格、`⌘F` 查找替换；正文上方细标题栏可直接改名、后退 / 前进、切换上 / 下一篇并分屏。
- **资料区**：每个工程一个资料库（读书笔记 / 日常笔记 / 收录，可任意建子文件夹），与写作区同一套富文本编辑器。
- **专注模式**（`⌥⌘F`）：底部调节条提供缩放刻度尺、纸宽、焦点与打字机模式；`⌥⌘O` 呼出文档大纲浮层。
- **导出**：按当前文档、当前卷或整个项目导出，也能直接打印。
- **Markdown 投影**：正文单向镜像为 `.md`，自动增量更新，逐句 diff、多机同步。
- **AI 副驾驶**：OpenAI / Claude / DeepSeek / GLM / Kimi / Gemini / Ollama 等预设；技能、`@` 资料、文件与图片上下文、语音输入。
- **相关查询**：选中句子或段落，右键、拖选浮签或 `/相关查询`，在资料库里做原子级检索，命中句及上下句、0–100 相关性分数与四项因子构成。结果在 AI 栏，可「看原文 / 引用到正文 / 留作候选」；看原文临时高亮命中句，一键返回正文原位置。
- **引用中心**：侧栏「引用」页只有候选、已选用、待解决、规则四个文件夹；点开后在主区域按当前小节 / 所选章卷 / 全项目筛选管理。选中正文后右键「添加出处…」或 `/引用` 插入自动编号的 `[1]`（按阅读顺序派生、自动重排，正文与导出统一）；点击编号跳到资料命中句。引用仓随工程保存在 `引用/`。侧栏底部的「引用」开关可随时显示或隐藏引用栏。
- **生成参考文献**：菜单「引用 → 生成参考文献…」（`⌥⌘R`）、引用面板顶部或章节右键。支持 GB/T 7714 / APA / MLA / Chicago；缺项进待补区，可「用模型查证」或「联网核对」，作者确认后才保存来源作品；可插入文末、写入指定小节或资料笔记，再次生成会先确认是否覆盖。

## 快速上手

1. 首次启动直接输入项目名「开始写作」，或点「载入示例项目，先体验一下」。
2. `⌥⌘1 / 2 / 3` 设标题、`⌥⌘0` 回正文、`⌥⌘F` 进专注模式。
3. 在「设置 → AI 写作模型」选好模型并粘贴 API Key（或用本机 Ollama），即可启用 AI 副驾驶。

更多功能（图片 / 表格编辑、分屏、投影、技能、回收站与快照恢复等）建议直接在应用内探索：菜单、右键菜单与悬停提示都有说明，应用内也自带「帮助工程」。

## 安装说明

下载后双击解压，把 `Quill.app` 拖进「应用程序」文件夹。当前版本是 **ad-hoc 签名、尚未经过 Apple 公证**，macOS 会提示无法验证开发者——请**右键点击 `Quill.app` → 打开**（或在「系统设置 → 隐私与安全性」里点「仍要打开」）。若系统提示「Quill 已损坏，无法打开」，在终端执行：

```bash
xattr -dr com.apple.quarantine /Applications/Quill.app
```

## 配置 AI

- **本机 Ollama（推荐，无需 API Key）**：安装并启动 [Ollama](https://ollama.com)，在设置里把本地模型「设为聊天」；嵌入模型在「嵌入与检索」里下载 `bge-m3` 并「设为嵌入」，点「重建索引」。
- **OpenAI 兼容 / Anthropic**：设置 →「AI 写作模型」选择预设，粘贴 Base URL、模型名与 API Key，点「测试连接」验证；可保存多套配置随时切换。

## 快捷键

| 操作 | 快捷键 |
| --- | --- |
| 专注模式 进入 / 退出 | `⌥⌘F`（专注态也可按 `Esc`） |
| 呼出 / 收起文档大纲 | `⌥⌘O` 或鼠标贴近左边缘 |
| 标题 1 / 2 / 3 · 正文 | `⌥⌘1 / 2 / 3` · `⌥⌘0` |
| 引用块 | `⌥⌘Q` |
| 粗体 / 斜体 | `⌘B` / `⌘I` |
| 查找与替换 | `⌘F`（Esc 关闭） |
| 把选区加入 AI 对话框 | `⌘U` |
| 相关查询 | `⌥⌘G` |
| 添加出处 | `⌥⌘C` |
| 插入待补出处 | `⌥⌘P` |
| 生成参考文献 | `⌥⌘R` |
| 语音输入 开始 / 停止 | `⌥⌘M` |
| 新建项目 / 小节 / 读书笔记 | `⌘N` / `⇧⌘N` / `⌥⌘N` |
| 插入图片 | `⌥⌘I`（也可直接粘贴剪贴板图片） |
| 导入 Markdown / TXT · 历史快照 | `⇧⌘I` · `⇧⌘H` |
| AI 协作栏 | `⌥⌘J` |
| 显示 / 隐藏侧栏 | `⌥⌘B` |
| 设置 | `⌘,` |

## 数据放在哪

默认文库在 `~/Documents/静写文库/`（可在设置 → 文库位置更改）。每个 `.qwproj` 工程包自包含全部数据，整体拷贝即完成备份与迁移；损坏文件会自动另存 `.bak` 并提示，不会覆盖原文件。

## 已知限制

- 当前仅支持 macOS 14+（Universal 二进制）；Windows 版本计划复用同一套文件格式。
- 导入目前仅支持 Markdown / TXT；表格暂不支持合并单元格与列宽调整；暂无脚注 / 尾注面板。
- 发行物为 **ad-hoc 签名**（未做 Developer ID 公证），首次打开需右键「打开」；后续会提供公证版本。

## 构建（开发者）

要求 macOS 14+ 与 Swift 6 命令行工具（无需 Xcode）：

```bash
./scripts/build_app.sh
swift build --disable-sandbox && swift test --disable-sandbox
```

## 许可

[Apache License 2.0](LICENSE)（版权见 [NOTICE](NOTICE)）；Quill 名称与图标的使用约定见 [TRADEMARK.md](TRADEMARK.md)。欢迎在 [Issues](https://github.com/dolee2027/QuillApp/issues) 反馈问题。
