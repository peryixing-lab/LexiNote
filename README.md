<p align="center">
  <img src="./docs/banner.png" alt="LexiNote 知萤" width="100%" />
</p>

<h1 align="center">知萤 LexiNote</h1>

<p align="center">
  <strong>面向 HarmonyOS 与 macOS 的本地优先原生 Markdown 笔记与知识整理应用</strong>
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="./README.en.md">English</a>
</p>

<p align="center">
  <a href="https://appgallery.huawei.com/app/detail?id=com.lovexjy.lexinote&channelId=SHARE&source=appshare"><img src="https://img.shields.io/badge/AppGallery-%E5%8D%8E%E4%B8%BA%E5%BA%94%E7%94%A8%E5%B8%82%E5%9C%BA-CF0A2C?style=flat-square" alt="华为应用市场" /></a>
  <a href="https://github.com/peryixing-lab/LexiNote/releases/latest"><img src="https://img.shields.io/github/v/release/peryixing-lab/LexiNote?style=flat-square&label=macOS%20Release&color=6D28D9" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/Platform-HarmonyOS%20%C2%B7%20macOS%20Apple%20Silicon-111111?style=flat-square" alt="HarmonyOS and macOS" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MITNC--1.0-blue.svg?style=flat-square" alt="MITNC-1.0" /></a>
</p>

<p align="center">
  <a href="https://appgallery.huawei.com/app/detail?id=com.lovexjy.lexinote&channelId=SHARE&source=appshare"><strong>华为应用市场下载</strong></a> ·
  <a href="https://github.com/peryixing-lab/LexiNote/releases/latest"><strong>下载 macOS 版</strong></a> ·
  <a href="#平台分支与快速获取">平台分支</a> ·
  <a href="#安装与使用">安装与使用</a> ·
  <a href="#harness-智能体插件">Harness 插件</a> ·
  <a href="#项目结构与文档">项目结构</a> ·
  <a href="#许可协议与致谢">许可协议</a>
</p>

---

> 面向 **HarmonyOS** 与 **macOS** 的本地优先 Markdown 笔记与知识整理应用——不绑账号、不锁死云格式，双端各自使用平台原生技术栈构建。

在电脑和鸿蒙设备之间整理长期笔记时，常见问题往往不在「写不写得下」，而在这些体验割裂：

- Electron 或网页壳方案在 macOS / 鸿蒙设备上内存开销高，缺少真正的原生质感、快捷键和桌面适配；
- 一旦笔记和插件依赖闭源云库，迁移导出、查看目录结构或离线打开都受制于人；
- 希望在本地接入多模型 AI 辅助整理，又要求凭证按插件隔离保存、宿主契约透明可查，同时兼顾多平台工程独立演进。

**`知萤（LexiNote）`** 按**平台分支**独立维护多端原生工程（HarmonyOS 使用 ArkTS / ArkUI，macOS 使用 SwiftUI / AppKit），在 `main` 分支统一沉淀 Harness 智能体插件源码、架构 RFC 与跨端开发文档。

---

## 平台分支与快速获取

> 仓库按平台分支维护——**拉取或构建某一平台客户端时，请先切换到对应分支**，每个平台分支的根目录就是完整可编译工程。

| 分支 | 目标平台与设备 | 技术栈与根目录特征 | 直达链接 |
| :--- | :--- | :--- | :--- |
| **`HarmonyOS`** | HarmonyOS 手机、平板与二合一设备 | ArkTS / ArkUI，含 `AppScope/`、`entry/` 与 Hvigor 配置 | [查看 HarmonyOS 分支](https://github.com/peryixing-lab/LexiNote/tree/HarmonyOS) |
| **`macOS`** | macOS Apple Silicon 原生客户端 | SwiftUI / AppKit，含 `LexiNote.xcodeproj`、`Sources/` 与构建脚本 | [查看 macOS 分支](https://github.com/peryixing-lab/LexiNote/tree/macOS) |
| **`main`**（当前） | 仓库总览、文档与 Harness 插件 | 项目说明、Harness 插件源码、RFC 与许可文件 | 当前分支 |

仅克隆单平台代码（以鸿蒙版为例；克隆 macOS 版时将 `HarmonyOS` 替换为 `macOS`，分支名区分大小写）：

```sh
git clone --branch HarmonyOS --single-branch https://github.com/peryixing-lab/LexiNote.git
cd LexiNote
```

如果本地已完整克隆仓库，也可直接拉取并切换分支：

```sh
git fetch origin
git switch HarmonyOS   # 或 git switch macOS
```

各平台具体构建与签名步骤见对应分支的 README。已有版本标签（如 `v2.0.1`）完整保留了发布时的多平台目录结构快照。

---

## 安装与使用

鸿蒙端可直接通过华为应用市场安装，macOS 安装包与插件归档统一通过 **GitHub Releases** 分发（不提交进源码分支）：

| 平台 / 产物 | 版本 / 渠道 | 要求与签名说明 | 下载入口 |
| :--- | :--- | :--- | :--- |
| **HarmonyOS 正式版** | 华为应用市场 | HarmonyOS NEXT 原生应用，推荐直接从应用市场安装与更新 | [前往华为应用市场 ↗](https://appgallery.huawei.com/app/detail?id=com.lovexjy.lexinote&channelId=SHARE&source=appshare) |
| **macOS (ARM64 DMG)** | `v2.1.0` | Apple Silicon，要求 macOS 14+；Ad-hoc 本地签名，未做 Apple 公证 | [LexiNote 2.1.0](https://github.com/peryixing-lab/LexiNote/releases/tag/v2.1.0) |
| **HarmonyOS (HAP)** | `v2.1.0` | Release 模式**未签名** HAP，侧载安装前需使用个人签名工具签名 | [LexiNote 2.1.0](https://github.com/peryixing-lab/LexiNote/releases/tag/v2.1.0) |
| **文件校验** | 各 Release | 每个版本均随附 `SHA256SUMS.txt` 用于核对安装包完整性 | 见对应 Release 页面 |

> 各平台在系统能力集成与界面细节上存在差异，使用前请结合对应平台说明阅读。

---

## Harness 智能体插件

- **下载与安装**：获取 [Harness 插件 ZIP](https://github.com/peryixing-lab/LexiNote/releases/download/v2.1.0/harness-lexinote-harness.zip)，在应用「设置 → 插件」中从本地导入并按需逐项授权。
- **源码与版本状态**：`main` 分支中插件源码位于 [plugins/harness](plugins/harness)（当前版本 **`2.0.0`**，已同步发布至 `v2.1.0` Release，支持流式输出、真中止、思考强度、多模态识图、知识库自定义技能、`/` 斜杠面板、语义检索与选区行内改写）。
- **核心能力与数据隔离**：插件提供多模型配置、会话与历史记录管理；API Key 由支持此能力的宿主按插件隔离保存，插件本身无法读回密钥。宿主对 API Key 提供加密隔离存储（HarmonyOS 优先使用 Asset Store Kit 硬件安全存储，macOS 使用 AES-256-GCM 密文落盘 + Keychain 主密钥）；插件宿主仍处于实验阶段——**请仅安装来源可信或经过代码审查的插件**。
- **文档与宿主运行时**：插件构建与测试说明见 [Harness 说明](plugins/harness/README.md)；插件 SDK、契约与宿主运行时源码位于 [HarmonyOS 分支的 packages/](https://github.com/peryixing-lab/LexiNote/tree/HarmonyOS/packages)。
- **技术借鉴**：Harness 架构借鉴了 [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) 与 [dsh-token-usage](https://github.com/LaoYueHanNi/dsh-token-usage) 项目。

---

## 项目结构与文档

> 注：文档中所写的工程源码路径均以对应平台分支（`HarmonyOS` / `macOS`）为准。

| 文档 / 目录 | 说明 |
| :--- | :--- |
| [v2.1.0 发布说明](docs/RELEASE_NOTES_2.1.0.md) | 2.1.0 完整更新内容与双端对齐概览 |
| [v2.1.0 应用商店更新说明](docs/APP_STORE_UPDATE_2.1.0.md) | 华为应用市场精简版 / 完整版更新文案 |
| [分支布局与协作方式](docs/BRANCHES.md) | 多平台分支结构说明与日常开发切换规范 |
| [各平台 PR 规范与模板](docs/PR_GUIDELINES.md) | 跨平台分支提交 PR 的检查项与模板要求 |
| [HarmonyOS 平台说明](docs/HarmonyOS.md) | 鸿蒙端功能范围、目录约束与构建说明 |
| [macOS 平台说明](docs/macOS.md) | macOS 原生端说明与平台适配边界 |
| [原生插件制作规范](docs/native-plugin-authoring.md) | 原生插件开发约定与结构要求 |
| [插件 API 参考](docs/plugin-api-reference.md) · [插件安全说明](docs/plugin-security.md) | 宿主开放能力接口与权限隔离安全边界 |
| [Obsidian 兼容范围](docs/obsidian-compatibility.md) | 语法与知识库特性兼容清单 |
| [贡献指南](CONTRIBUTING.md) · [架构提案与实施文档](rfcs/README.md) | 参与贡献流程与重大变更 RFC 记录 |
| [plugins/harness](plugins/harness) | 知萤 Harness 智能体插件源码（`2.0.0`） |

---

## 许可协议与致谢

- 默认分支的 Harness 插件及其他自有内容采用 [MITNC-1.0](LICENSE)。[联合编写的文档、RFC 和 .gitignore](THIRD_PARTY_NOTICES.md#license-scope) 保留 [GPL-3.0](LICENSES/GPL-3.0.txt)。应用源码以 HarmonyOS 和 macOS 分支各自的许可为准。
- 该许可不向 Anthropic 及第 2 条列明的其他主体授予权利。再分发时须保留版权声明、许可声明和第 2 条。
- 特别感谢 [ZhangJing-gugugaga](https://github.com/ZhangJing-gugugaga) 对插件兼容性的贡献，以及所有项目和社区贡献者。
