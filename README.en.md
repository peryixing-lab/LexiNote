# LexiNote (知萤) · Windows Edition

[简体中文](./README.md) · **English**

## Branch Selection

You are viewing the **Windows** branch; the application project resides at the repository root.

- [HarmonyOS: HarmonyOS Project](https://github.com/peryixing-lab/LexiNote/tree/HarmonyOS) · [README (EN)](https://github.com/peryixing-lab/LexiNote/blob/HarmonyOS/README.en.md)
- [Windows: Windows Project](https://github.com/peryixing-lab/LexiNote/tree/Windows) · [README (EN)](https://github.com/peryixing-lab/LexiNote/blob/Windows/README.en.md)
- [macOS: Native macOS Project](https://github.com/peryixing-lab/LexiNote/tree/macOS) · [README (EN)](https://github.com/peryixing-lab/LexiNote/blob/macOS/README.en.md)
- [Android: Android Phone Project](https://github.com/peryixing-lab/LexiNote/tree/Android) · [README (EN)](https://github.com/peryixing-lab/LexiNote/blob/Android/README.en.md)
- [main: Overview, Harness Plugin & Shared Docs](https://github.com/peryixing-lab/LexiNote/tree/main) · [README (EN)](https://github.com/peryixing-lab/LexiNote/blob/main/README.en.md)

Clone this platform branch:

```sh
git clone --branch Windows --single-branch https://github.com/peryixing-lab/LexiNote.git
cd LexiNote
```


The Windows desktop port of LexiNote (知萤): local-first Markdown notes, bidirectional links, knowledge graph, and mind maps.
Rebuilt after the HarmonyOS desktop workspace, **without requiring any HarmonyOS runtime**, using Electron + React + TypeScript, with native builds for **ARM64**, **x86_64 (x64)**, and **32-bit x86 (ia32)** Windows.

> Original project: [peryixing-lab/LexiNote](https://github.com/peryixing-lab/LexiNote) (GPL-3.0).
> Windows, macOS, and HarmonyOS editions are maintained and released together in this repository.

## Interface

![Workspace](docs/screenshots/workspace.png)

![Command Palette](docs/screenshots/command-palette.png)

![Workspace Open Mode](docs/screenshots/workspace-open.png)

More screenshots in [`docs/screenshots/`](docs/screenshots/): dark theme, right sidebar, graph, mind map, whiteboard, reading/source modes, and English UI.

The desktop workspace carries over the layout and design tokens of the original project:

- Left activity rail (Vaults, Quick Switcher, Command Palette, Reading Toggle, Knowledge Graph, Trash, Settings)
- Vault sidebar (search syntax, Daily Notes, Templates, All Notes / Favorites, folder tree, Visual Spaces, Workspace Switcher)
- Top tab bar (multi-tab, right-click close, drag reorder, new menu, right sidebar toggle, window controls)
- Editor (large title, Live Preview / Markdown Source / Reading View, Tools & More menus, Find & Replace, status bar)
- Right sidebar (Outline, Outgoing Links, Backlinks, Note Properties)
- Command Palette, Quick Switcher, Settings window, Knowledge Graph, Mind Map, Whiteboard, Document Manager, Trash, Template Gallery, Help

Theme color math, Markdown block parsing, bidirectional links, and mind-map layout are ported directly from the ArkTS source for consistent behavior.

### Material Replacement (Important)

HarmonyOS materials rely on HDS and system capabilities unavailable on Windows and are uniformly replaced with standard surfaces:

| HarmonyOS Material / Capability | Windows Implementation |
| --- | --- |
| HDS Immersive Light, Liquid Glass, system blur | Solid and semi-transparent standard surfaces; no backdrop blur or specular highlights |
| Immersive window / SafeArea | Standard frameless window with custom title bar and window controls |
| System share clipping, cross-device continuation | Local Markdown / clipboard import; fully offline and single-device |
| Home service widgets | Not provided |
| Offline speech recognition | Delegates to Windows system voice typing (`Win+H`) |
| ArkWeb plugin runtime | Experimental `iframe` plugin host with ZIP installation and per-capability permissions |

## Features

- **Writing**: Markdown headings, lists, task lists, blockquotes, callouts (`NOTE` / `TIP` / `WARNING`…), tables, code blocks with syntax highlighting, images, embeds, `$…$` inline math and `$$…$$` block math (offline KaTeX typesetting).
- **Organization**: Vaults, projects, folders, tags, favorites, pinned notes, full-text search (`tag:` / `type:` / `notebook:` / `[property]:` / `-exclude`).
- **Linking**: `[[Bidirectional Links]]` (supporting `#Heading` anchors), outgoing links and backlinks, unlinked mentions, knowledge graph.
- **Visualization**: Mind maps (right-branch tree / balanced map / org chart, drag, collapse, colors, convert to note, copy outline) and whiteboard cards.
- **Data**: Auto-save, full JSON backup and restore, workspace Markdown export, Markdown/JSON import, Trash recovery.
- **Plugins (Experimental)**: ZIP installation, per-capability permissions, isolated `iframe` host supporting native plugins and partial Obsidian API; compatibility tested against Harness 1.5.0.
- **Appearance**: Light / Dark / System; Iris Purple, Rose Pink, Warm Apricot, Forest Green, Sky Blue, Graphite Gray, and custom accent colors; Simplified Chinese / English UI; font size and zoom scaling.
- **Multi-Tab**: Drag-reorder tabs, context menu, middle-click close, split tab groups.
- **Workspaces & Windows**: Choosing another workspace from the Vault Switcher asks whether to **Open in Current Window** or **Open in New Window**, with an optional **Don't ask again** checkbox. That toggle is a **global preference** (not saved per workspace), while each workspace's preferred open mode can be configured individually under **Settings → Editor** (Always Ask / Current Window / New Window).
- **Fresh Install**: Includes zero sample notes, mind maps, whiteboards, or projects — first launch starts with a single empty vault whose empty state directly offers **New Note** and **New from Template**. Test and design screenshots inject demo data via `LEXI_DEMO_DATA=1` and never ship inside installers.

## Architecture

```text
src/
  main/          Electron main process: windows, single-instance lock, IPC, local JSON storage, multi-window merge, import/export, flush before quit
  preload/       contextBridge allowlisted API (no Node exposed to renderer)
  renderer/      React UI
    core/        Theme, Markdown engine, math syntax, search, i18n, initial state & demo fixtures
    store/       App state, persistence, command dispatch
    components/  Workspace, sidebar, editor, right panel, graph, mind map, whiteboard, dialogs
    styles.css   Design tokens and all UI styles
  shared/        Types shared between main and renderer processes
scripts/         Build, screenshot, smoke test, and Windows packaging scripts
tests/           Smoke test scripts (executed in live Electron windows)
```

Security hardening: `contextIsolation: true`, `nodeIntegration: false`, `sandbox: true`, CSP restricting script and resource origins, and external URLs delegated to the system browser.

Data path: `%APPDATA%\LexiNote\lexinote-data.json` (window geometry stored in `window-state.json` in the same folder). Writes use temporary files + atomic rename, and the main process asks the renderer to flush pending edits before exit.

## System Requirements

- Windows 10 1809+ / Windows 11; dedicated installers for `x64`, `ARM64`, and 32-bit `x86`.
- ~400 MB disk space (installed); 4 GB+ RAM recommended.
- Installers are unsigned and may trigger Windows SmartScreen on first launch; configure code signing for public distribution.

## Development

Requires Node.js 20+ (22 recommended) and npm.

```sh
npm ci
npm run build        # Main + renderer processes
npm start            # Build and launch Electron
npm run dev          # Optional: Vite dev server + Electron (launch Electron manually)
npm run typecheck
npm run smoke        # Functional smoke tests in live Electron window (--no-sandbox added automatically on macOS)
node scripts/flush.mjs  # Pre-quit flush regression: type and close window immediately, verify data file
```

Screenshots (for design verification):

```sh
npm run shots        # Generate UI screenshots into .dsh-shot (source for docs/screenshots)
# Or target specific states:
node scripts/screenshot.mjs workspace palette settings appearance dark mindmap graph library reading right
# Outputs .dsh-shot/*.png
```

Screenshots cover Chinese/English, light/dark, workspace, Command Palette, settings, graph, mind map, whiteboard, reading, and source modes.

## Build Windows Installers

### Building on Windows (Recommended)

```powershell
npm ci
npm run build
npx electron-builder --win --x64 --arm64 --ia32 --publish never
```

Outputs under `release/`:

- `LexiNote-Setup-2.0.1-x64.exe`: x86_64 installer (NSIS, customizable install path)
- `LexiNote-Setup-2.0.1-arm64.exe`: Windows on ARM installer
- `LexiNote-Setup-2.0.1-ia32.exe`: 32-bit x86 installer
- `LexiNote-2.0.1-windows-{x64,arm64,ia32}.zip`: Portable archive (extract and run `LexiNote.exe`)

> The ARM64 installer uses NSIS, whose installer stub is 32-bit and runs under emulation on Windows on ARM; the installed `LexiNote.exe` and Electron runtime in `resources` are native ARM64 binaries.

### Cross-Building on macOS / Linux

`electron-builder` can build Windows NSIS installers and ZIPs from macOS using isolated cache scripts:

```sh
npm run package:win            # x64 + arm64 + ia32
npm run package:win:x64
npm run package:win:arm64
npm run package:win:ia32
```

Scripts store Electron and electron-builder caches inside the repo (`.electron-cache/`, `.eb-cache/`, `.build-home/`) rather than the user's home directory; artifacts still land in `release/`.

Unsigned installers trigger Windows SmartScreen warnings. For production release, configure a Windows code-signing certificate (`CSC_LINK` / `CSC_KEY_PASSWORD`, or `win.certificateFile` in electron-builder).

## Keyboard Shortcuts

| Action | Shortcut |
| --- | --- |
| Command Palette | `Ctrl+P` |
| Quick Switcher | `Ctrl+O` |
| New Markdown Note | `Ctrl+N` |
| New Quick Note | `Ctrl+Shift+N` |
| Save | `Ctrl+S` |
| Toggle Edit / Reading | `Ctrl+E` |
| Find / Replace | `Ctrl+F` / `Ctrl+H` |
| Bold / Italic | `Ctrl+B` / `Ctrl+I` |
| Close Tab | `Ctrl+W` |
| Previous / Next Tab | `Ctrl+Shift+Tab` / `Ctrl+Tab` |
| Show / Hide Sidebar | `Ctrl+\` |
| Zoom | `Ctrl+=` / `Ctrl+-` / `Ctrl+0` |
| Settings | `Ctrl+,` |
| Help | `F1` |

## Ported Scope & Known Differences

Porting prioritizes desktop workspace and core writing workflows:

- **Ported**: Workspace layout, themes, Markdown and math, bidirectional links, search, graph, mind map, whiteboard, Command Palette, settings, Trash, templates, import/export, backup/restore, Chinese/English UI.
- **Not Ported**: Plugin marketplace, home service widgets, share clipping, cross-device continuation, live external folder sync, direct PDF export (currently exports printable HTML, saveable as PDF from a browser), spellcheck, and multi-cursor editing.
- **Multi-Window**: Supports multiple windows on the same local vault; window titles include the active workspace name for taskbar identification. Saves merge and broadcast updates by note/mind-map/whiteboard timestamp in the main process. Concurrent edits to the same note across two windows follow last-writer-wins; avoid editing the same note in two windows simultaneously.
- Out of 174 commands in the upstream project, the desktop edition retains 70 writing/organization commands; unavailable commands display a clear notice rather than failing silently.

## Experimental Plugin Verification

Download the Harness 1.5.0 ZIP from [Release](https://github.com/peryixing-lab/LexiNote/releases/tag/v2.0.1) or build it from `plugins/harness/` on the `main` branch. Place the ZIP at `tests/fixtures/harness-lexinote-harness.zip` and run `npm run test:plugins` (or point `LEXINOTE_HARNESS_ZIP` to its absolute path). Tests use local fixtures only and make no live model API calls.

## Testing

- `npm run smoke`: Runs smoke tests inside a live Electron window covering note switching, block editing, auto-save, new note creation, search, Command Palette, right sidebar, and graph rendering.
- `node scripts/flush.mjs`: Types input and closes the window immediately to verify pre-quit disk flushing.
- `npm run empty`: Launches with a clean data directory to confirm zero bundled notes, mind maps, whiteboards, or projects — leaving only a single empty vault.
- Smoke tests also cover: workspace open prompts, opening in current window, opening in new window, global "Don't ask again", per-workspace open preferences, and launching multi-window instances for requested workspaces.
- `npm run typecheck`: Strict TypeScript checks across both renderer and main processes.
- Cross-builds, Electron renderer smoke tests, and pre-quit flush tests were executed on macOS; installers passed PE architecture, icon, version metadata, and `asar` packaging checks. Re-running `npm run smoke` or manual verification on native Windows hardware (especially 32-bit `ia32`) is recommended.
- Design verification screenshots live in `docs/screenshots/` (regenerable via `npm run shots`).

## 2.0.1 Verification Record

- Strict TypeScript check and production build passed.
- Electron smoke tests, plugin compatibility, pre-quit flush, and fresh-install checks passed on macOS using isolated data directories.
- NSIS installers and portable ZIPs for `x64`, `ARM64`, and `ia32` rebuilt cleanly as `2.0.1`.
- Verified PE binary types across all three architectures, version numbers inside `app.asar`, and verified no test directories, logs, or user data were packaged.
- Native Windows installation and device-specific behavior still require verification on target Windows machines, especially 32-bit `ia32`.

## License

Inherits the upstream **GNU General Public License v3.0**; see [LICENSE](LICENSE). UI icons and branding assets originate from the upstream LexiNote repository; third-party dependency notices are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Contributing

Before opening a PR for this platform, read the [Branch Contributing Guide & PR Guidelines](CONTRIBUTING.md) and set the base branch to `Windows`. For other platforms and shared plugin standards, see the [Main PR Guidelines](https://github.com/peryixing-lab/LexiNote/blob/main/docs/PR_GUIDELINES.md).
