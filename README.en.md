<p align="center">
  <img src="./docs/banner.png" alt="LexiNote" width="100%" />
</p>

<h1 align="center">LexiNote (知萤)</h1>

<p align="center">
  <strong>Local-First Native Markdown Note-Taking & Knowledge Organization App for HarmonyOS and macOS</strong>
</p>

<p align="center">
  <a href="./README.md">简体中文</a> · <strong>English</strong>
</p>

<p align="center">
  <a href="https://appgallery.huawei.com/app/detail?id=com.lovexjy.lexinote&channelId=SHARE&source=appshare"><img src="https://img.shields.io/badge/AppGallery-Huawei%20AppGallery-CF0A2C?style=flat-square" alt="Huawei AppGallery" /></a>
  <a href="https://github.com/peryixing-lab/LexiNote/releases/latest"><img src="https://img.shields.io/github/v/release/peryixing-lab/LexiNote?style=flat-square&label=macOS%20Release&color=6D28D9" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/Platform-HarmonyOS%20%C2%B7%20macOS%20Apple%20Silicon-111111?style=flat-square" alt="HarmonyOS and macOS" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MITNC--1.0-blue.svg?style=flat-square" alt="MITNC-1.0" /></a>
</p>

<p align="center">
  <a href="https://appgallery.huawei.com/app/detail?id=com.lovexjy.lexinote&channelId=SHARE&source=appshare"><strong>Download on AppGallery</strong></a> ·
  <a href="https://github.com/peryixing-lab/LexiNote/releases/latest"><strong>Download macOS Edition</strong></a> ·
  <a href="#platform-branches-and-quick-clone">Platform Branches</a> ·
  <a href="#installation-and-usage">Installation & Usage</a> ·
  <a href="#harness-agent-plugin">Harness Plugin</a> ·
  <a href="#project-structure-and-documentation">Project Structure</a> ·
  <a href="#license-and-acknowledgments">License</a>
</p>

---

> A local-first Markdown note-taking and knowledge organization app for **HarmonyOS** and **macOS** — no account lock-in, no proprietary cloud format, and each platform is built with its own native technology stack.

When organizing long-term notes across computers and HarmonyOS devices, the friction rarely comes from writing itself, but from fragmented tooling:

- Electron or web-wrapped apps consume excessive memory on macOS and HarmonyOS while lacking true native polish, system shortcuts, and desktop integration;
- When notes and plugins depend on closed cloud vaults, exporting, inspecting directory layouts, or opening files offline becomes restricted;
- Integrating multi-model AI locally requires per-plugin credential isolation, transparent host contracts, and independent evolution across native platform codebases.

**`LexiNote (知萤)`** maintains separate native platform engineering on **dedicated branches** (ArkTS / ArkUI for HarmonyOS; SwiftUI / AppKit for macOS), while consolidating the Harness AI agent plugin source code, architecture RFCs, and cross-platform docs on `main`.

---

## Platform Branches and Quick Clone

> This repository is organized by platform branch — **switch to the corresponding branch when cloning or building a specific client**. The root of each platform branch is a self-contained, buildable project.

| Branch | Target Platform & Devices | Tech Stack & Root Layout | Direct Link |
| :--- | :--- | :--- | :--- |
| **`HarmonyOS`** | HarmonyOS phones, tablets, and 2-in-1 devices | ArkTS / ArkUI with `AppScope/`, `entry/`, and Hvigor config | [View HarmonyOS Branch](https://github.com/peryixing-lab/LexiNote/tree/HarmonyOS) · [README (EN)](https://github.com/peryixing-lab/LexiNote/blob/HarmonyOS/README.en.md) |
| **`macOS`** | Native macOS Apple Silicon client | SwiftUI / AppKit with `LexiNote.xcodeproj`, `Sources/`, and build scripts | [View macOS Branch](https://github.com/peryixing-lab/LexiNote/tree/macOS) · [README (EN)](https://github.com/peryixing-lab/LexiNote/blob/macOS/README.en.md) |
| **`main`** (Current) | Repository overview, docs, and Harness plugin | Project overview, Harness plugin source, RFCs, and license files | Current branch |

Clone a single platform codebase (for example HarmonyOS; replace `HarmonyOS` with `macOS` for the Mac edition — branch names are case-sensitive):

```sh
git clone --branch HarmonyOS --single-branch https://github.com/peryixing-lab/LexiNote.git
cd LexiNote
```

If you already have a full clone locally, fetch and switch directly:

```sh
git fetch origin
git switch HarmonyOS   # or git switch macOS
```

See the `README.en.md` / `README.md` on each target branch for platform-specific build and signing instructions. Existing release tags (such as `v2.0.1`) preserve the full multi-platform directory snapshot at release time.

---

## Installation and Usage

The HarmonyOS edition can be installed directly via Huawei AppGallery, while macOS installers and plugin archives are distributed through **GitHub Releases** (never committed into source branches):

| Platform / Artifact | Version / Channel | Requirements & Signing Notes | Download |
| :--- | :--- | :--- | :--- |
| **HarmonyOS Official** | Huawei AppGallery | Native HarmonyOS NEXT app; recommended for automatic installation and updates | [Open on AppGallery ↗](https://appgallery.huawei.com/app/detail?id=com.lovexjy.lexinote&channelId=SHARE&source=appshare) |
| **macOS (ARM64 DMG)** | `v2.1.0` | Apple Silicon, macOS 14+; ad-hoc local signature, not Apple-notarized | [LexiNote 2.1.0](https://github.com/peryixing-lab/LexiNote/releases/tag/v2.1.0) |
| **HarmonyOS (HAP)** | `v2.1.0` | Release-mode **unsigned** HAP; sign with your own developer certificate before sideloading | [LexiNote 2.1.0](https://github.com/peryixing-lab/LexiNote/releases/tag/v2.1.0) |
| **Checksums** | Every Release | Each release includes `SHA256SUMS.txt` to verify package integrity | See each Release page |

> Platform capabilities and UI details vary across operating systems; please read the corresponding platform guide before use.

---

## Harness Agent Plugin

- **Download & Install**: Download the [Harness Plugin ZIP](https://github.com/peryixing-lab/LexiNote/releases/download/v2.1.0/harness-lexinote-harness.zip), then import it locally in **Settings → Plugins** and grant permissions per item as needed.
- **Source & Version Status**: On `main`, the plugin source lives at [plugins/harness](plugins/harness) (currently version **`2.0.0`**, published in the `v2.1.0` Release with streaming, true cancel, reasoning effort, vision input, custom vault skills, `/` slash palette, semantic search, and inline selection rewrites).
- **Capabilities & Data Isolation**: The plugin provides multi-model configuration, conversation sessions, and history management. On supporting hosts, API keys are isolated per plugin by the host so the plugin itself cannot read them back. API keys are encrypted at rest by supporting hosts (Asset Store Kit hardware-backed vault on HarmonyOS; AES-256-GCM + Keychain master key on macOS), and the plugin host remains experimental — **only install plugins from trusted sources or after reviewing their source code**.
- **Docs & Host Runtime**: See [Harness Documentation](plugins/harness/README.md) for plugin build and test instructions; the plugin SDK, contracts, and host runtime source reside in [packages/ on the HarmonyOS branch](https://github.com/peryixing-lab/LexiNote/tree/HarmonyOS/packages).
- **Inspirations**: The Harness architecture draws inspiration from [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) and [dsh-token-usage](https://github.com/LaoYueHanNi/dsh-token-usage).

---

## Project Structure and Documentation

> Note: Source paths referenced in documentation correspond to their respective platform branches (`HarmonyOS` / `macOS`).

| Document / Directory | Description |
| :--- | :--- |
| [v2.1.0 Release Notes](docs/RELEASE_NOTES_2.1.0.md) | Complete 2.1.0 changelog across HarmonyOS, macOS, and Harness 2.0 |
| [v2.1.0 App Store Update Copy](docs/APP_STORE_UPDATE_2.1.0.md) | Concise and full store listing update notes (ZH) |
| [Branch Layout & Workflow](docs/BRANCHES.md) | Multi-platform branch structure and daily switching workflow |
| [Platform PR Guidelines & Templates](docs/PR_GUIDELINES.md) | Checklist and PR templates for platform-specific branches |
| [HarmonyOS Platform Guide](docs/HarmonyOS.md) | HarmonyOS feature scope, directory constraints, and build guide |
| [macOS Platform Guide](docs/macOS.md) | Native macOS notes and platform adaptation boundaries |
| [Native Plugin Authoring Spec](docs/native-plugin-authoring.md) | Native plugin development conventions and manifest layout |
| [Plugin API Reference](docs/plugin-api-reference.md) · [Plugin Security](docs/plugin-security.md) | Host capabilities and permission-isolation security boundaries |
| [Obsidian Compatibility](docs/obsidian-compatibility.md) | Supported Markdown syntax and vault feature matrix |
| [Contributing Guide](CONTRIBUTING.md) · [Architecture RFCs](rfcs/README.md) | Contribution workflow and major architectural RFC records |
| [plugins/harness](plugins/harness) | LexiNote Harness agent plugin source (`2.0.0`) |

---

## License and Acknowledgments

- Original work on `main`, including Harness, is licensed under [MITNC-1.0](LICENSE). [Collaborative documents, RFCs and .gitignore](THIRD_PARTY_NOTICES.md#license-scope) retain [GPL-3.0](LICENSES/GPL-3.0.txt). The HarmonyOS and macOS branches carry their own application licenses.
- The license excludes Anthropic and the other parties defined in Section 2. Redistributors must retain the copyright and permission notices and Section 2.
- Special thanks to [ZhangJing-gugugaga](https://github.com/ZhangJing-gugugaga) for contributions to plugin compatibility, as well as all project and community contributors.
