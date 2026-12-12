# LexiNote (知萤)

[简体中文](./README.md) · **English**

LexiNote is a local-first note-taking app for HarmonyOS built with ArkTS and ArkUI. It brings Markdown writing, knowledge linking, and visual organization together in a single workspace across phones, tablets, and 2-in-1 devices.

## Features

- **Writing & Capture**: Quick notes, Markdown editing and preview, code blocks, daily notes, and templates.
- **Knowledge Organization**: Vaults, workspaces, folders, tags, and search, with bidirectional links, backlinks, and a relationship graph.
- **Visual Thinking**: Mind maps and a foundational whiteboard supporting note references and data export.
- **Data Management**: Markdown import/export, JSON backup and restore, and Trash recovery.
- **System Integration**: Home-screen service widgets for quick capture, voice entry, and today's tasks; system share clipping and cross-device continuation of single-note editing state.
- **LexiGlow & LumiKit Sync**: Receive vocabulary cards, excerpts, mistake notebooks, OCR transcripts, data reports, item registries, and form summaries into dedicated workspaces; jump from the editor into LexiGlow study sessions or invoke LumiKit OCR, and navigate back to source apps via in-note links. Requires LexiGlow and LumiKit 1.3.0+.
- **Local Assistance**: Offline Chinese speech recognition and local organization when supported by device offline capabilities.
- **Built-In Agent**: Inspired by [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness), allowing custom model API configuration to assist with organizing and managing notes. Requests using online models are sent to the configured model endpoint.

Notes and indexes are stored locally on-device with no account required. Cross-device continuation transfers only single-note editing state rather than full-vault cloud sync. Regular backup exports are recommended; please review system file authorization prompts before opening external folders.

Concurrent saves across multiple windows, home widgets, and the editor are coordinated automatically; on content conflicts, drafts are preserved with an option to save a copy.

## Development Environment

- DevEco Studio with HarmonyOS SDK **26.0.0** (the project's target and compatible SDK version).
- A HarmonyOS phone, tablet, or 2-in-1 device, or a matching emulator.
- OHPM bundled with DevEco Studio for installing dependencies; Node.js and TypeScript for running regression scripts.

## Build and Run

1. Clone the repository and copy the public build template:

   ```sh
   git clone https://github.com/peryixing-lab/LexiNote.git
   cd LexiNote
   cp build-profile.example.json5 build-profile.json5
   ```

2. Open the project in DevEco Studio, install or sync OHPM dependencies, and verify HarmonyOS SDK 26.0.0 is installed.
3. Configure local signing under **File → Project Structure → Signing Configs**, then select a device or emulator to run. Unsigned packages can be built without signing config, but installing on hardware requires valid signatures.

`build-profile.json5`, `local.properties`, certificates, and keys are gitignored. Never commit local signing materials to the repository. `build-profile.example.json5` contains no signing data; keep it updated when changing shared build options.

Developers with DevEco CLI installed can also run `devecocli build` or `devecocli run` from the project directory. On macOS, `scripts/build.sh` uses the default DevEco Studio location; override it via `DEVECO_APP_PATH`.

## Regression Checks

Core regression scripts transpile and run non-UI ArkTS logic using mocked file systems and databases and do not replace physical device or emulator testing. On macOS with the default DevEco Studio installation:

```sh
/Applications/DevEco-Studio.app/Contents/tools/node/bin/node scripts/tests/core-regression.cjs
/Applications/DevEco-Studio.app/Contents/tools/node/bin/node scripts/tests/markdown-110-regression.cjs
```

Most scripts support overriding the TypeScript module path via `LEXI_TYPESCRIPT`; some currently still assume the default path above. See `scripts/tests/` for additional regression scripts.

## Project Structure

```text
AppScope/                    App metadata and icons
entry/src/main/ets/          ArkUI pages, components, and core logic
entry/src/main/resources/    App resources
entry/src/test/              Unit tests
entry/src/ohosTest/          Device tests
scripts/tests/               Node.js regression scripts
build-profile.example.json5  Build configuration template without local signing
```

## Contributing

Issues and Pull Requests are welcome. Please specify your test environment and verification method before submitting, and attach screenshots for UI changes. Do not commit personal notes, device logs, signing materials, or other sensitive data.

## License

Licensed under [GNU General Public License v3.0](LICENSE).
