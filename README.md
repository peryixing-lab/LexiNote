# 知萤 LexiNote · macOS
**简体中文** · [English](./README.en.md)

## 分支选择

当前为 **macOS** 分支，应用项目位于仓库根目录。

- [HarmonyOS：鸿蒙工程](https://github.com/peryixing-lab/LexiNote/tree/HarmonyOS)
- [macOS：macOS 原生工程](https://github.com/peryixing-lab/LexiNote/tree/macOS)
- [main：项目概览、Harness 插件和共享文档](https://github.com/peryixing-lab/LexiNote/tree/main)

克隆当前平台：

```sh
git clone --branch macOS --single-branch https://github.com/peryixing-lab/LexiNote.git
cd LexiNote
```


把「知萤 LexiNote」的 HarmonyOS 桌面工作区，重做为 **Apple 芯片原生 macOS 应用**。界面使用 SwiftUI + AppKit 文本引擎重写，功能落在本地 Markdown 文件上；HarmonyOS 的沉浸光感 / HDS 材质改为纯色分层，并在 macOS 26+ 使用 Apple **Liquid Glass**。

![知萤 LexiNote 原生窗口](docs/screenshots/00-native-window.png)

> 窗口控制使用 macOS 原生红绿灯（关闭 / 最小化 / 全屏，位于系统标准的左上角），「知萤 LexiNote」标识紧挨红绿灯并处于同一水平线。上图为真实窗口捕获；窗口未激活时红绿灯会呈系统灰色，激活后恢复彩色。下图为浅色与深色工作区。

| 浅色 | 深色 |
| --- | --- |
| ![浅色工作区](docs/screenshots/01-workspace-light.png) | ![深色工作区](docs/screenshots/02-workspace-dark.png) |

## 功能

| 模块 | 已实现 |
| --- | --- |
| 桌面工作区 | 52pt 标题栏、56pt 图标栏、可拖动侧栏、标签页、右侧检查器、40pt 状态栏 |
| 弹窗 | 设置与回收站从窗口底部滑入、向下收起；支持关闭按钮、Esc 和点击遮罩关闭；关闭后回到原文档 |
| 写作 | 块级所见即所得（WYSIWYG）实时编辑、`/` 斜杠快捷插入面板、源码编辑、阅读视图；版本历史与差异对比、自动保存与 WAL 崩溃恢复 |
| Markdown | 标题、段落、列表、待办、引用、`[!NOTE]` 等标注、代码块与语言高亮、表格、图片、分隔线、内置离线 KaTeX/MathJax 公式、离线 Mermaid 图表（流程图/时序图/饼图/导图/状态图，含 PDF 矢量内嵌）、脚注 `[^id]` 与循环保护嵌入 `![[笔记#标题]]` |
| 知识连接 | `[[双向链接]]`、出链、反向链接、未创建链接、可点击大纲、笔记属性 |
| 检索 | CJK 二元分词 + BM25 倒排索引、`⇧⌘F` 跨笔记全局查找替换（支持正则与自动版本快照）、`NaturalLanguage` + TF-IDF 持久化语义检索（侧栏一键切换本机语义模式）、`tag:` / `type:` / `notebook:` / `path:` 语法 |
| 命令 | 58 条可执行命令的 ⌘K 命令面板；格式、视图、外观与文件操作菜单 |
| 可视化 | 力导向关系图谱（支持 1/2 跳 Ego 子图、笔记本筛选与 SVG 导出）、可编辑思维导图（SVG 导出）、可拖动卡片白板（Obsidian JSON Canvas 1.0 `.canvas` 双向导入导出与 SVG 导出） |
| 组织 | 知识库 / 笔记本 / 标签 / 收藏 / 置顶 / 回收站 / 模板 / 每日笔记 / `⇧⌘B` 工作区属性表格（Database Table + RFC-4180 CSV 导出） |
| 外观 | 原始主题 + 鸢尾紫、玫瑰粉、暖杏橙、森林绿、晴空蓝、石墨灰；自定义背景与正文色；浅色 / 深色 / 跟随系统 |
| 系统 | 多窗口工作区、原生菜单与快捷键、原生红绿灯、Liquid Glass（macOS 26+）、在 Finder 中显示、外部文件夹 `FSEvents` 实时监听、Markdown/ZIP/矢量 PDF 导出与 JSON 备份 |
| 数据与同步 | 标准 Markdown + YAML Frontmatter，支持绑定外部文件夹；内置跨端 **WebDAV 三方同步 + PBKDF2 / AES-256-GCM 端到端加密（E2EE）**（与鸿蒙版逐字节互通），同步冲突直入可视化冲突解决面板 |
| 插件（实验性） | ZIP 安装、逐项权限、WKWebView 隔离运行时、53 项完整 RPC（含 `ai.chatStream`、`ai.cancel`、思考强度、多模态识图与 `vault.semanticSearch`）、AES-256-GCM + Keychain 加密密钥存储、运行时诊断体检卡片与 Obsidian 兼容子集 |

### 界面速览

| 命令面板 | 关系图谱 |
| --- | --- |
| ![命令面板](docs/screenshots/05-command-palette.png) | ![关系图谱](docs/screenshots/07-graph.png) |

| 思维导图 | 设置弹窗 |
| --- | --- |
| ![思维导图](docs/screenshots/08-mind-map.png) | ![设置弹窗](docs/screenshots/16-settings-sheet.png) |

| 回收站弹窗 | 全新安装（空工作区） |
| --- | --- |
| ![回收站弹窗](docs/screenshots/10-trash.png) | ![空工作区](docs/screenshots/15-empty.png) |

更多状态见 [docs/screenshots](docs/screenshots)：检查器、阅读视图、快速切换、白板、深色命令面板、外观设置、欢迎引导。

### Liquid Glass 与材质

- 工作区标题栏使用不透明的浅紫色分层；原配色调下编辑区域为白色，插件面板使用与鸿蒙运行时一致的中性淡紫色。
- macOS 26+：命令面板与 Toast 使用 SwiftUI `GlassEffect` / Liquid Glass；可在「设置 → 外观 → 材质与动效」关闭。
- 较低版本：同一位置回退到 `NSVisualEffectView` / 系统材质。
- HarmonyOS 的沉浸光感、HDS 模糊与渐变全部替换为 **纯色分层 + 0.5pt 发丝线**，与桌面截图中的浅紫体系一致。

## 构建与运行

要求：**Apple Silicon Mac**、macOS 14+、Xcode 27（Swift 6.4 工具链；命令行工具也可）。Liquid Glass 需要 macOS 26+，否则自动回退。

### 直接构建 .app（推荐）

```sh
./scripts/build.sh
open build/LexiNote.app
```

产物：`build/LexiNote.app`（arm64，ad-hoc 签名）。

### 用 Xcode

```sh
open LexiNote.xcodeproj
```

选择 `LexiNote` scheme 与 `My Mac` 运行。工程使用 Xcode 的 synchronized folder，`Sources/LexiNoteMac/` 下新增的 Swift 文件会自动纳入编译。

命令行：

```sh
./scripts/build-xcode.sh
open build/xcode-derived/Build/Products/Release/LexiNote.app
```

### 创建 DMG

```sh
./scripts/package-dmg.sh
```

产物为 `build/LexiNote-2.1.0-arm64.dmg`。当前仅支持 Apple Silicon；ad-hoc 签名，未做 Apple 公证。

## 快捷键

| 动作 | 快捷键 | 动作 | 快捷键 |
| --- | --- | --- | --- |
| 命令面板 | ⌘K | 快速切换文档 | ⌘P |
| 新建笔记 | ⌘N | 新建快速笔记 | ⇧⌘N |
| 保存 | ⌘S | 今日笔记 | ⌘D |
| 从模板新建 | ⇧⌘T | 阅读视图 | ⌘E |
| 查找 | ⌘F | 全局查找替换 | ⇧⌘F |
| 侧边栏 | ⌃⌘S | 检查器 | ⌥⌘S |
| 关系图谱 | ⌘G | 工作区属性表格 | ⇧⌘B |
| 关闭标签 | ⌘W | 在 Finder 中显示 | ⇧⌘R |
| 导出 Markdown | ⇧⌘E | 导入 Markdown | ⌘O |
| 加粗 / 倾斜 | ⌘B / ⌘I | 高亮 | ⇧⌘H |
| 设置 | ⌘, | 上一个 / 下一个标签 | ⌃⇧[ / ⌃⇧] |

主窗口没有打开的标签时点击「关闭标签」，会关闭窗口；红绿灯始终走 macOS 原生行为。

## 数据位置

默认写入：

```text
~/Library/Application Support/LexiNote/
  我的工作区/          # 全新安装时为空
    （新建笔记后才会出现 Markdown 文件）
  library.json         # 工作区元数据
  session.json         # 标签页与会话
```

- **全新安装不预置任何笔记、导图或白板**；首次启动只有 1 个空工作区「我的工作区」。截图中的内容来自内存演示数据，仅用于生成文档，不会写入你的知识库。
- 每篇笔记开头是稳定主键、标题、笔记本、类型、标签、属性与时间戳的 Frontmatter。
- 修改标题会同步重命名文件；修改笔记本会移动到对应文件夹。
- 回收站通过 Frontmatter 的 `trashed` 时间标记，永久删除才移除文件。
- 需要便携目录时，可用环境变量覆盖：

```sh
LEXINOTE_STORE="$HOME/Documents/LexiNote" ./build/LexiNote.app/Contents/MacOS/LexiNote
```

> 如果你把应用放在受 macOS 沙盒或权限限制的位置，写入失败会显示「保存失败 · 点击重试」，数据仍保留在内存中，可先导出备份。

## 验证

```sh
# 1. 落盘、重新载入、Frontmatter、搜索、反链、图谱、回收站、导图
./scripts/selftest.sh
# SELFTEST PASS

# 2. 重新生成 docs/screenshots（真实 NSHostingView + 原生窗口）
./scripts/snapshot.sh
```

自检会使用 `build/selftest-vault`，不会接触你的真实知识库。

自检包含 Harness 2.0.0 与 Obsidian 兼容插件。运行前从 [v2.1.0 Release](https://github.com/peryixing-lab/LexiNote/releases/tag/v2.1.0) 下载 Harness ZIP，或使用 main 分支的 `plugins/harness/` 自行构建，将 ZIP 放入本工程的 `tests/fixtures/harness-lexinote-harness.zip`。也可通过 `LEXINOTE_HARNESS_ZIP` 指定测试包的绝对路径。

## 项目结构

```text
Sources/LexiNoteMac/
  App/           入口、菜单、自检、截图
  Core/          主题引擎、数据模型、Markdown 解析、存储、命令、设置
  UI/            工作区装配、编辑器 NSTextView、预览、检查器、面板、图谱、
                 思维导图、白板、设置
  Resources/     AppIcon 资源目录（Xcode）
HarmonyOS 分支/entry/  鸿蒙源码（移植依据，见分支入口）
docs/specs/      从原工程提取的工作区、主题设置、核心功能规格
docs/screenshots/  最终界面截图
scripts/         构建、运行、自检、截图
```

### 代码要点

- `Core/Theme.swift`：按原 `LexiTheme.ets` 的 `mix / luminance / contrast / readable / fitText` 逐项移植，保留原始亮/暗色 22 个关键色值与 6 个预设强调色。
- `Core/Markdown.swift`：块级/行内 Markdown 解析、标注、公式块、代码围栏、表格、双链与大纲；`LatexRenderer` 将常见 LaTeX 转成可读 Unicode，避免引入 WebView。
- `UI/EditorBridge.swift`：`NSTextView` 编辑引擎，保留系统撤销、查找、拼写检查、行内 Markdown 着色与列表续写。
- `UI/RootView.swift`：标题栏 / 图标栏 / 侧栏 / 标签页 / 空状态；`UI/NoteWorkspace.swift`：编辑器三态与状态栏。
- `Core/AppModel.swift`：本地 Markdown 读写、会话恢复、搜索、反链、图谱、导图、白板、回收站与导入导出。

## 与 HarmonyOS 版的差异

这是一次**界面与核心写作体验**的原生移植，不是逐行复刻。保留桌面布局、视觉体系、快捷键语义与本地文件模型；以下能力暂未移植或采用替代实现：

| 项 | HarmonyOS 版 | macOS 版 |
| --- | --- | --- |
| 实时预览 | 块级所见即所得（WYSIWYG）内联编辑 | 块级所见即所得（WYSIWYG）内联编辑，支持源码切换 |
| 公式 | 内置 KaTeX 离线排版 | 内置 KaTeX + MathJax SVG 离线排版，复杂公式无损渲染 |
| 语音 | 离线语音识别与笔记朗读 | 「语音记录」打开速记面板，可配合 macOS 系统听写使用 |
| 插件 | 原生插件宿主 + Obsidian 兼容层（Asset Store 密钥加密 + AI 流式） | WKWebView 插件宿主（52 项 RPC 对齐 + AES-GCM/Keychain 密钥加密 + AI 流式） |
| 生态联动 | 词萤 / 集萤 / 分享剪藏 / 卡片 | 未移植 |
| 多窗口 | 文档窗口、分屏、标签组 | 多窗口工作区 + 标签页 + 并发冲突保护（单窗内分屏规划中） |
| 导出 | Markdown / JSON / 矢量 A4 PDF | Markdown / ZIP / JSON 备份 / 矢量 A4 PDF（含离线公式） |
| 外部目录 | 持久化文件夹授权 | 支持绑定外部文件夹 + `FSEvents` 实时增量监听与冲突保护 |
| 语言 | 中 / 英 | 简体中文 |
| 材质 | HDS 沉浸光感 | 纯色分层 + Liquid Glass（macOS 26+）+ 系统材质回退 |

更细的映射与取舍见 [macOS 移植说明](docs/macOS-port-notes.md)。

## 许可证与致谢

- 知萤 macOS 版的原创内容采用 [MITNC-1.0](LICENSE)。[第三方组件](THIRD_PARTY_NOTICES.md) 沿用各自的许可。
- **知萤 LexiNote**（HarmonyOS / ArkTS / ArkUI）的源码位于 [HarmonyOS 分支](https://github.com/peryixing-lab/LexiNote/tree/HarmonyOS)，macOS 版沿用其界面与设计体系，请遵循仓库的许可与署名要求。
- 应用图标来自原工程 `docs/design/`；截图中的笔记内容为移植演示数据，仅用于文档，不随应用安装。
- 感谢项目与社区贡献者。macOS 和 HarmonyOS 版在本仓库统一维护和发布。

## 参与贡献

提交本系统的 PR 前，请阅读 [本分支贡献指南与 PR 规范](CONTRIBUTING.md)，并将 base 选择为 `macOS`。其他系统及共享插件规范见 [统一入口](https://github.com/peryixing-lab/LexiNote/blob/main/docs/PR_GUIDELINES.md)。
