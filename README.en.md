# LexiNote (知萤)

[简体中文](./README.md) · **English**

LexiNote is a local-first Markdown note-taking and knowledge organization app offering HarmonyOS and macOS editions. Both platforms share the same product direction around writing, knowledge linking, and visual organization; see each platform guide for exact capabilities and system integrations.

## Branch Selection

You are viewing the **HarmonyOS** branch; the application project resides at the repository root.

- [HarmonyOS: HarmonyOS Project](https://github.com/peryixing-lab/LexiNote/tree/HarmonyOS) · [README (EN)](https://github.com/peryixing-lab/LexiNote/blob/HarmonyOS/README.en.md)
- [macOS: Native macOS Project](https://github.com/peryixing-lab/LexiNote/tree/macOS) · [README (EN)](https://github.com/peryixing-lab/LexiNote/blob/macOS/README.en.md)
- [main: Overview, Harness Plugin & Shared Docs](https://github.com/peryixing-lab/LexiNote/tree/main) · [README (EN)](https://github.com/peryixing-lab/LexiNote/blob/main/README.en.md)

Clone this platform branch:

```sh
git clone --branch HarmonyOS --single-branch https://github.com/peryixing-lab/LexiNote.git
cd LexiNote
```


## Download

[LexiNote 2.0.1 Release](https://github.com/peryixing-lab/LexiNote/releases/tag/v2.0.1) provides an unsigned Release-mode HAP that must be signed before installation.

## What's New in 2.0.2

- Live preview upgraded to block-level WYSIWYG editing, supporting visual editing and source switching for paragraphs, headings, lists, blockquotes, tables, formulas, images, and horizontal rules.
- Security boundaries and data integrity hardening: unified ZIP structure, path, and symlink validation for plugins and workspaces; blocked YAML Frontmatter from overwriting note primary keys; enforced safety allowlists for backup imports; and strengthened plugin capability trimming, scope isolation, and permission resets on reinstall.
- Completed plugin SDK types along with fail-fast runtime sync rejections, platform flags, and WebView sandbox hardening.

## What's New in 2.0.1

- Added native macOS edition source code and installer packages; both platforms are now aligned on version `2.0.1`.
- Added theme picker and custom color palettes on HarmonyOS, refined Settings, Command Palette, and Workspace UI, and completed English names for built-in commands.
- Added import/export for settings and plugin configurations, and improved workspace preferences and local storage operations.
- Updated **Harness Agent 1.5.0**: multi-model configuration, sessions, and history management; API keys are stored isolated by the host and cannot be read back by the plugin.

See [2.0.1 Release](https://github.com/peryixing-lab/LexiNote/releases/tag/v2.0.1) for full release notes and installers.

## HarmonyOS Features

- **Writing & Capture**: Quick capture, Markdown editing and preview, LaTeX math, code blocks, daily notes, and templates.
- **Knowledge Organization**: Vaults, workspaces, folders, tags, and search, supporting bidirectional links, backlinks, and a relationship graph.
- **Visual Thinking**: Mind maps and a foundational whiteboard supporting note references and data export.
- **Data Management**: Markdown import/export, JSON backup and restore, and Trash recovery.
- **System Integration**: Home-screen service widgets for quick capture, voice entry, and today's tasks; system share clipping and cross-device continuation of single-note editing state.
- **LexiGlow & LumiKit Sync**: Receive vocabulary cards, excerpts, mistake notebooks, OCR transcripts, data reports, item registries, and form summaries into dedicated workspaces; jump from the editor into LexiGlow study sessions or invoke LumiKit OCR, and navigate back to source apps via in-note links. Requires LexiGlow and LumiKit 1.3.0+.
- **Local Assistance**: Offline Chinese speech recognition and local organization when supported by device offline capabilities; exact features depend on the device and its offline services.
- **Assistant (Plugin)**: Install the **Harness** plugin and bind a model in the right sidebar to chat with, search, and organize notes; model requests are proxied by the host, and the plugin itself has no network access.

Notes and indexes are stored locally on-device with no account required. Cross-device continuation transfers only single-note editing state rather than full-vault cloud sync. Regular backup exports are recommended; please review system file authorization requirements before using external folders.

Save operations across multiple windows, home widgets, and the editor are coordinated automatically; on content conflicts, drafts are preserved with an option to save a copy.

In **Workspaces & Projects**, you can choose **Save to Local** for existing in-app workspaces or projects. After picking a destination folder, notes are written as `.md` files and mind maps as `.mindmap.json` files under `思维导图/`, with subsequent edits saved directly to that directory. Existing workspace ownership, project memberships, and note links remain intact; the mind map menu supports copying paths and revealing files in the file manager.

Storage permission is not requested on first launch. After creating your first note, the app prompts you to pick a local save directory; if canceled or denied, notes remain safely inside the app sandbox with the storage location clearly displayed. You can still migrate existing notes to an external folder anytime from **Workspaces & Projects**.

Math formulas use built-in offline KaTeX rendering, supporting inline `$…$`, `\(...\)` and block `$$…$$`, `\[…\]` expressions including fractions, roots, summations, integrals, matrices, piecewise functions, and multi-line derivations. See [KaTeX Supported Functions](https://katex.org/docs/supported.html); invalid or unsupported formulas preserve raw LaTeX text, and tapping any formula lets you edit its source.

## Plugins (Experimental)

LexiNote 2.0.2 introduces an **experimental** plugin architecture built on a shared core providing both LexiNote's native plugin API and an Obsidian API compatibility layer.

- Entry point: **Settings → Plugins**. Download plugins manually and import via **Install ZIP from Local…**; the app does not bundle Harness installers or dedicated install links.
- Newly installed plugins receive **zero permissions by default** and must be enabled and authorized item by item; disabling a plugin immediately releases its events, commands, and runtime resources.
- Plugins access only the currently authorized vault via controlled RPC and have no access to physical paths, Node.js/Electron modules, or direct networking. Model inference (`ai.inference`) is proxied via HTTP by the host; sidebar views (`ui.views`) render inside the plugin's own ArkWeb page.
- Tested subset: `Plugin` / `Notice` / `Vault` / `TFile` / `Events` / `Commands` / `Metadata`. Unimplemented capabilities return an explicit `E_UNSUPPORTED_API` instead of silently faking success.
- Security boundaries have not yet undergone dedicated auditing; **only install plugins you wrote yourself or have audited**. Plugins marked `isDesktopOnly` are rejected.

**Harness Agent 1.5.0**: [Download the latest plugin ZIP](https://github.com/peryixing-lab/LexiNote/releases/download/v2.0.1/harness-lexinote-harness.zip), then install it locally via **Settings → Plugins**. Inspired by [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) and [dsh-token-usage](https://github.com/LaoYueHanNi/dsh-token-usage), multi-provider API keys are written only to the host and isolated per plugin (inside the app sandbox, without additional encryption); the plugin cannot read keys back and no longer stores them in plugin data, and uninstalling the plugin clears those keys.

To build native plugins, read the [LexiNote Native Plugin Authoring Guide](docs/native-plugin-authoring.md) covering bundle structure, manifests, SDK APIs, error codes, templates, and acceptance checklists. For Obsidian compatibility coverage, see [Compatibility Notes](docs/obsidian-compatibility.md).

## Development Environment

- DevEco Studio and HarmonyOS SDK **26.0.0** (project target and compatible SDK version).
- A HarmonyOS-compatible phone, tablet, or 2-in-1 device, or matching emulator.
- OHPM bundled with DevEco Studio for dependencies; Node.js and TypeScript for regression scripts.

## Build and Run

1. Clone the repository and copy the public build configuration:

   ```sh
   git clone --branch HarmonyOS --single-branch https://github.com/peryixing-lab/LexiNote.git
   cd LexiNote
   cp build-profile.example.json5 build-profile.json5
   ```

2. Open the project in DevEco Studio, install or sync OHPM dependencies, and verify HarmonyOS SDK 26.0.0 is installed.
3. Configure local signing in **File → Project Structure → Signing Configs**, then pick a device or emulator to run. Unsigned builds succeed without signing configs, though device installation requires a valid signature.

`build-profile.json5`, `local.properties`, certificates, and keys are ignored. Do not commit local signing info to the repository. `build-profile.example.json5` contains no signing info; update the template alongside any shared build option changes.

Developers with DevEco CLI installed can also run `devecocli build` or `devecocli run` in the project root. On macOS, `scripts/build.sh` uses the default DevEco Studio location; override via `DEVECO_APP_PATH`.

## Regression Checks

Core regression scripts transpile and run non-UI ArkTS code using mocked file systems and databases and do not replace physical device or emulator tests. On macOS at the default DevEco Studio location:

```sh
/Applications/DevEco-Studio.app/Contents/tools/node/bin/node scripts/tests/core-regression.cjs
/Applications/DevEco-Studio.app/Contents/tools/node/bin/node scripts/tests/markdown-110-regression.cjs
/Applications/DevEco-Studio.app/Contents/tools/node/bin/node scripts/tests/math-parser-regression.cjs
/Applications/DevEco-Studio.app/Contents/tools/node/bin/node scripts/tests/math-renderer-regression.cjs
```

Most scripts accept `LEXI_TYPESCRIPT` to override the TypeScript module path; some still reference the default installation path above. Additional regression scripts are in `scripts/tests/`.

## Project Structure

```text
AppScope/                    HarmonyOS app metadata and icons
entry/src/main/ets/          ArkUI pages, components, and core logic
entry/src/main/resources/    Application resources
entry/src/test/              Unit tests
entry/src/ohosTest/          Device tests
entry/src/main/ets/plugin/   Plugin host (model / adapters / core / runtime / ui)
packages/                    Plugin JS runtime, SDK, Obsidian compatibility layer (host side)
docs/                        Public plugin authoring specs and ecosystem docs
scripts/tests/               Node.js regression scripts (including plugin-*.cjs)
build-profile.example.json5  Build config template without local signing
```

## Contributing

Report bugs or suggest features using the [Issue Templates](https://github.com/peryixing-lab/LexiNote/issues/new/choose), or submit a Pull Request. Before submitting, read the [Contributing Guide & PR Guidelines](CONTRIBUTING.md) and include your scope of changes, test environment, and verification results; attach screenshots or recordings for UI changes. Never commit personal notes, full device logs, signing materials, or sensitive information.

Thanks to [ZhangJing-gugugaga](https://github.com/ZhangJing-gugugaga) for contributing to LexiNote's plugin compatibility.

## License

Original work on the HarmonyOS branch is licensed under [MITNC-1.0](LICENSE). The [24 files with external contributions](THIRD_PARTY_NOTICES.md#license-scope) remain under GPL-3.0. Third-party components retain their own licenses.
