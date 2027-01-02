# 发布流程（Release Checklist）

记录 Quill 的版本与发布约定，避免下次发版时版本、标签或安装包不一致。

## 仓库与身份

- 仓库：`https://github.com/dolee2027/QuillApp`（**Owner 是 `dolee2027`，两个 e**）
- 默认分支：`main`；许可证：Apache-2.0
- 提交身份：仓库级 `Quill contributors <QuillApp@users.noreply.github.com>`，**不要用个人邮箱**
- HTTPS 推送凭据：GitHub classic PAT（需 `repo` + `workflow` 两个 scope）已存 macOS 钥匙串（osxkeychain），后续 push 不再提示输入；若过期，重新生成时务必勾 `workflow`，否则无法推送 `.github/workflows/ci.yml`

## 版本号约定

- 版本号集中在根目录 `VERSION`：第一行版本号，第二行构建号，例如 `0.1.2` / `3`。
- `scripts/build_app.sh` 读取 `VERSION` 写入 `Info.plist` 的 `CFBundleShortVersionString` 与 `CFBundleVersion`。
- 版本节奏由作者控制：未收到明确指示前，改动只在 `0.5.XX` 上递增版本号与构建号，不自动升到 `0.6.x`；作者提示升级到 `0.6.1` 时再升。
- Git 标签格式：`v<版本号>`，例如 `v0.1.2`；每次发布在 GitHub Releases 建对应 tag。
- 同步更新 `CHANGELOG.md`（新增版本条目）、`README.md`（测试数量、下载安装说明）与 `NOTICE` / `TRADEMARK.md`（若仓库地址变化）。

## 发版步骤

```bash
cd "$(git rev-parse --show-toplevel)"  # 在仓库根目录执行

# 1. 改 VERSION（版本 + 构建号）、CHANGELOG.md、README.md 后检查工作区
git status --short

# 2. 全量测试
swift test --disable-sandbox

# 3. Universal 构建打包（自动校验 Info.plist、发布卫生、arm64 + x86_64 架构）
./scripts/build_app.sh

# 4. 制作 Release 安装包并计算 SHA-256（V 换成新版本号）
ditto -c -k --keepParent build/Quill.app build/Quill-V-macOS-universal.zip
shasum -a 256 build/Quill-V-macOS-universal.zip

# 5. 提交并推送源码（安装包不进 git）
git add VERSION CHANGELOG.md README.md   # 再显式加上本次改动的源码/测试；不要用 git add -A，避免带入本地未忽略文件
git commit -m "发布 vV"
git push

# 6. 同步远程标签
git fetch --tags
```

第 7 步在网页完成：打开 `https://github.com/dolee2027/QuillApp/releases` → **Create a new release** → 填 `v<版本号>` 并创建 tag → Target 选 `main` → 填标题与说明（含 Universal 架构、首次打开右键「打开」提示、SHA-256 校验值）→ 把 zip 拖进 **Attach binaries** → **Release label** 选 `None`（新版 GitHub 没有「Set as the latest release」复选框，选 None 发布即自动是最新版）→ **Publish release**。

## 发布记录

| 版本 | 构建号 | Tag | 日期 | 安装包 | 备注 |
| --- | --- | --- | --- | --- | --- |
| 0.1.2 | 3 | `v0.1.2` | 2026-12-28 | `Quill-0.1.2-macOS-universal.zip` | 首个公开版本；Universal（x86_64 + arm64）；SHA-256 `fe9973754d9a0c44ed56046368a9b17a030afa07df153c4de4ade166e13131fd`；ad-hoc 签名、未公证 |
| 0.1.3 | 4 | `v0.1.3` | 2026-12-29 | `Quill-0.1.3-macOS-universal.zip` | 数据存储 v2、增量快照、AI 会话拆分、AI 技能菜单与 ⌘U 快捷键；Universal（x86_64 + arm64）；SHA-256 `704cd15b5e1a0d6ad33d67d49660e5a76700d79b6f07c28964fcc85943c15a75`；ad-hoc 签名、未公证 |
| 0.1.4 | 5 | `v0.1.4` | 2026-12-30 | `Quill-0.1.4-macOS-universal.zip` | 专注模式缩放刻度尺、焦点模式（行/句/段）、打字机模式、正文标题栏与分屏；打字机组字稳定性修复；README 精简改版；Universal（x86_64 + arm64）；SHA-256 `8f12fecc4bc0143e4c7deb5be54eba1b4a2676d9009482d49f5f8fe999c18578`；ad-hoc 签名、未公证 |
| 0.1.5 | 6 | `v0.1.5` | 2026-12-30 | `Quill-0.1.5-macOS-universal.zip` | 行距语义对齐单倍行高并自动迁移旧值、新增段间距调节、默认栏宽与行距微调、页边距与底栏标签优化；Universal（x86_64 + arm64）；SHA-256 `9a35445d57e6b7cfc5cf578dfd1747dfb9a9c10d79d92560135ab7bd71eb5a99`；ad-hoc 签名、未公证 |
| 0.5.12 | 28 | `v0.5.12` | 2027-01-01 | `Quill-0.5.12-macOS-universal.zip` | 引用中心 v3（候选 / 已选用 / 待解决 / 规则、来源作品与参考文献）、AI 联网（Exa + Tavily）、帮助工程 v9、选中文字拖动移动与虚化虚影、侧栏最近候选、参考文献原位更新与同来源编号合并；Universal（x86_64 + arm64）；SHA-256 `ea4fc9a207f36b78e79fdcc090a8238d8be22bfe3b7c2bc867ddba5bb9326497`；ad-hoc 签名、未公证 |
| 0.5.16 | 32 | `v0.5.16` | 2027-01-01 | `Quill-0.5.16-macOS-universal.zip` | 引用手边文献、顶部状态胶囊、AI 输入区默认不带上下文且上边缘可拖动调高、专注模式为刘海屏留出黑色承托带；涵盖 0.5.13–0.5.16（未单独发布）；Universal（x86_64 + arm64）；SHA-256 `43ff0f6756b08c5de872fcae700a3ad7435e236e78c76be5310983c5322169c0`；ad-hoc 签名、未公证 |
| 0.5.17 | 33 | `v0.5.17` | 2027-01-01 | `Quill-0.5.17-macOS-universal.zip` | 工程与项目层级显示（左上角「工程名/项目名」）、最近工程 / 最近项目二级子菜单、Finder 改名后工程名自适应；Universal（x86_64 + arm64）；SHA-256 `48fc6595151a1aa058598696272fca93ce3f2f0015bf7f9136a80eb802795834`；ad-hoc 签名、未公证 |

| 0.5.18 | 34 | `v0.5.18` | 2027-01-02 | `Quill-0.5.18-macOS-universal.zip` | 资料库来源三路并列（最近工程 / 磁盘工程包 / Markdown 文件夹）、合并导入并可挂载到「外脑」文件夹、Markdown 文件夹目录与图片导入、重命名写作项目、资料文件夹行内改名；Universal（x86_64 + arm64）；SHA-256 `9226fd6c9d9737c3b59f02451c357f8b71f2ccd1c0efd7b73946d682fac92132`；ad-hoc 签名、未公证 |
| 0.5.19 | 35 | `v0.5.19` | 2027-01-02 | `Quill-0.5.19-macOS-universal.zip` | Word 版 pandoc AST 解析与编号层级还原、「编辑 → 文本整理」菜单与导入时整理、撤销批次、AI 逐段深度整理、资料栏排序、资料侧 Scrivenings 合并显示与项目/资料统一轻分隔线；Universal（x86_64 + arm64）；SHA-256 `481783e8cb8a91c029eab4bf073189407ff9d6dd0ededf5c3c1f89f1d738bc24`；ad-hoc 签名、未公证 |
| 0.5.20 | 36 | `v0.5.20` | 2027-01-02 | `Quill-0.5.20-macOS-universal.zip` | 新增子夜、绢本、星空、青鸟四套主题与专注模式专属纸面/桌面细绒质感；「显示 → 主题」菜单带系统勾选；绢本纸纹减淡；AI 输入区 `@` / `/` 弹层浮于输入卡片上方；Universal（x86_64 + arm64）；SHA-256 `0c9382af01ba62c2c0e7e68915573d1e82eaaf1a3c53be848aa0a55d0c3ba5ac`；ad-hoc 签名、未公证 |
| 0.5.21 | 37 | `v0.5.21` | 2027-01-02 | `Quill-0.5.21-macOS-universal.zip` | 资料文件夹拖放移动（拖到文件夹移入、拖到空白区移到根目录、右键「移到文件夹」）；修复资料栏文件夹与资料高亮并存的多选观感；Universal（x86_64 + arm64）；SHA-256 `602541144cabd467fe521dc5cc7c8ab8eae92045d1f49f49d5666be2dcc4d13e`；ad-hoc 签名、未公证 |
| 0.5.22 | 38 | `v0.5.22` | 2027-01-02 | `Quill-0.5.22-macOS-universal.zip` | 行内命名点击输入框外即提交（项目侧栏、资料文件夹、项目名、正文标题）；移除打字时的当前行背景色与「当前行高亮」设置；Universal（x86_64 + arm64）；SHA-256 `c0bd27a8fd51c229a79f85b13a8998474b86cd45222c7711c4c2665ac1dcca5b`；ad-hoc 签名、未公证 |

> 当前 `main` 的 `VERSION` 为 `0.5.22`（build 38），已发布 tag `v0.5.22`、GitHub Release 与 `Quill-0.5.22-macOS-universal.zip`；旧版 Release 已清理，仅保留最新版；后续版本请更新 `VERSION` 与 `CHANGELOG.md` 后按上述流程发布新 tag。

## 注意事项

- 仓库只提交源码，**不提交** `.app`、zip、`.build/`、`build/`、`settings.json`、`.env`、`*.key`、用户文库；`scripts/build_app.sh` 会自动做发布卫生检查。
- 当前二进制为 ad-hoc 签名、未经 Apple 公证，用户首次打开需右键「打开」或执行 `xattr -dr com.apple.quarantine /Applications/Quill.app`；将来若有 Apple Developer ID，可补 `codesign` + `notarytool` 公证。
- 不要把整条命令粘贴到 git 的用户名/密码提示框，否则 macOS 钥匙串会存入一条错误账号的凭据，导致后续推送一直读到旧 token；如发生，用 `security delete-internet-password -s github.com -a "<错误账号>"` 清理。
- 本机工具：Apple Git 2.39.5 + Homebrew 已安装；`gh` CLI 未安装（如需命令行创建 Release，可 `brew install gh` 并 `gh auth login`）。
