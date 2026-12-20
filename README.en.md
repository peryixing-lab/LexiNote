# LexiNote (知萤) · macOS

[简体中文](./README.md) · **English**

## Branch Selection

You are viewing the **macOS** branch; the application project resides at the repository root.

- [HarmonyOS: HarmonyOS Project](https://github.com/peryixing-lab/LexiNote/tree/HarmonyOS) · [README (EN)](https://github.com/peryixing-lab/LexiNote/blob/HarmonyOS/README.en.md)
- [macOS: Native macOS Project](https://github.com/peryixing-lab/LexiNote/tree/macOS) · [README (EN)](https://github.com/peryixing-lab/LexiNote/blob/macOS/README.en.md)
- [main: Overview, Harness Plugin & Shared Docs](https://github.com/peryixing-lab/LexiNote/tree/main) · [README (EN)](https://github.com/peryixing-lab/LexiNote/blob/main/README.en.md)

Clone this platform branch:

```sh
git clone --branch macOS --single-branch https://github.com/peryixing-lab/LexiNote.git
cd LexiNote
```


Rebuilds the HarmonyOS desktop workspace of LexiNote (知萤) as a **native Apple Silicon macOS application**. The UI is rewritten with SwiftUI + AppKit's native text engine (`NSTextView`), storing everything directly as local Markdown files. HarmonyOS Immersive Light / HDS materials are adapted to solid layered surfaces, using Apple **Liquid Glass** on macOS 26+.

![LexiNote Native Window](docs/screenshots/00-native-window.png)

> Window controls use native macOS traffic lights (Close / Minimize / Full Screen at the standard top-left corner), with the "知萤 LexiNote" title aligned horizontally beside them. The screenshot above is an actual window capture (traffic lights render system gray when inactive and restore color when focused). Light and dark workspaces are shown below.

| Light | Dark |
| --- | --- |
| ![Light Workspace](docs/screenshots/01-workspace-light.png) | ![Dark Workspace](docs/screenshots/02-workspace-dark.png) |

## Features

| Module | Implemented Capabilities |
| --- | --- |
| Desktop Workspace | 52pt title bar, 56pt icon rail, resizable sidebar, tabs, right inspector, 40pt status bar |
| Sheets & Modals | Settings and Trash slide up from the window bottom and dismiss downward; supports Close button, `Esc`, and backdrop click to dismiss, returning cleanly to the active document |
| Writing | Source editor, live rendered preview, reading view; title / tags / character count and auto-save |
| Markdown | Headings, paragraphs, lists, tasks, blockquotes, callouts (`[!NOTE]`, etc.), fenced code blocks with syntax highlighting, tables, images, dividers, `$…$` / `$$…$$` math |
| Knowledge Linking | `[[Bidirectional Links]]`, outgoing links, backlinks, unlinked mentions, clickable outline, note properties |
| Search | Instant sidebar filtering, `tag:` / `type:` / `notebook:` / `path:` operators, quick switcher, and note creation |
| Commands | `⌘K` Command Palette with 56 executable commands; Format, View, Appearance, and File menus |
| Visualization | Force-directed knowledge graph, editable mind maps, draggable card whiteboard |
| Organization | Vaults / notebooks / tags / favorites / pinned notes / Trash / templates / daily notes |
| Appearance | Original theme plus Iris Purple, Rose Pink, Warm Apricot, Forest Green, Sky Blue, Graphite Gray; custom canvas and text colors; Light / Dark / System |
| System | Native menus & shortcuts, native traffic lights, Liquid Glass (macOS 26+), system material fallback, Reveal in Finder, Markdown import & JSON backup |
| Data Format | Standard Markdown + YAML Frontmatter, editable anytime in any external editor |
| Plugins (Experimental) | ZIP installation, per-capability permissions, isolated `WKWebView` runtime, native plugins & Obsidian compatibility subset |

### Interface Gallery

| Command Palette | Knowledge Graph |
| --- | --- |
| ![Command Palette](docs/screenshots/05-command-palette.png) | ![Knowledge Graph](docs/screenshots/07-graph.png) |

| Mind Map | Settings Sheet |
| --- | --- |
| ![Mind Map](docs/screenshots/08-mind-map.png) | ![Settings Sheet](docs/screenshots/16-settings-sheet.png) |

| Trash Sheet | Fresh Install (Empty Workspace) |
| --- | --- |
| ![Trash Sheet](docs/screenshots/10-trash.png) | ![Empty Workspace](docs/screenshots/15-empty.png) |

See [docs/screenshots](docs/screenshots) for more captures: Inspector, Reading View, Quick Switcher, Whiteboard, Dark Command Palette, Appearance Settings, and Onboarding.

### Liquid Glass & Materials

- The workspace title bar uses an opaque soft-lavender surface layer; under the default palette, the editor canvas is crisp white and the plugin panel uses a neutral pale violet matching the HarmonyOS runtime.
- macOS 26+: Command Palette and toasts use SwiftUI `GlassEffect` / Liquid Glass (toggleable under **Settings → Appearance → Materials & Motion**).
- Earlier macOS versions: Automatically fall back to `NSVisualEffectView` / system materials in the same locations.
- HarmonyOS Immersive Light, HDS blurs, and gradients are uniformly replaced with **solid layered fills + 0.5pt hairlines**, matching the soft-violet palette shown in the desktop screenshots.

## Build and Run

Requirements: **Apple Silicon Mac**, macOS 14+, Xcode 27 (Swift 6.4 toolchain; Command Line Tools also work). Liquid Glass requires macOS 26+, otherwise falls back automatically.

### Direct `.app` Build (Recommended)

```sh
./scripts/build.sh
open build/LexiNote.app
```

Output: `build/LexiNote.app` (`arm64`, ad-hoc signed).

### Using Xcode

```sh
open LexiNote.xcodeproj
```

Select the `LexiNote` scheme and `My Mac` target to run. The project uses Xcode synchronized folders, so new Swift files added under `Sources/LexiNoteMac/` are compiled automatically.

Command-line Xcode build:

```sh
./scripts/build-xcode.sh
open build/xcode-derived/Build/Products/Release/LexiNote.app
```

### Build DMG Installer

```sh
./scripts/package-dmg.sh
```

Produces `build/LexiNote-2.0.2-arm64.dmg`. Currently supports Apple Silicon only; ad-hoc signed without Apple notarization.

## Keyboard Shortcuts

| Action | Shortcut | Action | Shortcut |
| --- | --- | --- | --- |
| Command Palette | ⌘K | Quick Switcher | ⌘P |
| New Note | ⌘N | New Quick Note | ⇧⌘N |
| Save | ⌘S | Daily Note | ⌘D |
| New from Template | ⇧⌘T | Reading View | ⌘E |
| Find | ⌘F | Close Tab | ⌘W |
| Toggle Sidebar | ⌃⌘S | Toggle Inspector | ⌥⌘S |
| Knowledge Graph | ⌘G | Reveal in Finder | ⇧⌘R |
| Export Markdown | ⇧⌘E | Import Markdown | ⌘O |
| Bold / Italic | ⌘B / ⌘I | Highlight | ⇧⌘H |
| Settings | ⌘, | Previous / Next Tab | ⌃⇧[ / ⌃⇧] |

Clicking **Close Tab** when no tabs are open in the main window closes the window; traffic light buttons always follow native macOS behavior.

## Data Location

Default storage directory:

```text
~/Library/Application Support/LexiNote/
  我的工作区/          # Empty on fresh install ("My Workspace")
    (Markdown files appear once you create notes)
  library.json         # Vault metadata
  session.json         # Open tabs and session state
```

- **Fresh installs bundle zero sample notes, mind maps, or whiteboards**; first launch starts with a single empty workspace (`我的工作区`). Content shown in screenshots comes from in-memory demo fixtures used solely to generate docs and is never written to your vault.
- Every note begins with Frontmatter storing a stable primary ID, title, notebook, type, tags, properties, and timestamps.
- Renaming a note title renames its file; changing its notebook moves it to the matching folder.
- Trash marks notes via the `trashed` timestamp in Frontmatter; files are only deleted on permanent removal.
- For portable storage, override the directory with an environment variable:

```sh
LEXINOTE_STORE="$HOME/Documents/LexiNote" ./build/LexiNote.app/Contents/MacOS/LexiNote
```

> If the app is placed in a sandbox- or permission-restricted folder, write errors display "Save Failed · Click to Retry" while preserving your data in memory so you can export a backup.

## Verification

```sh
# 1. Persistence, reload, Frontmatter, search, backlinks, graph, Trash, mind map
./scripts/selftest.sh
# SELFTEST PASS

# 2. Regenerate docs/screenshots (live NSHostingView + native window)
./scripts/snapshot.sh
```

The self-test runs against `build/selftest-vault` and never touches your real vault.

Self-tests cover Harness 1.5.0 and Obsidian-compatible plugins. Before running, download the Harness ZIP from [Release](https://github.com/peryixing-lab/LexiNote/releases/tag/v2.0.1) or build it from `plugins/harness/` on the `main` branch, then place it at `tests/fixtures/harness-lexinote-harness.zip` (or set `LEXINOTE_HARNESS_ZIP` to its absolute path).

## Project Structure

```text
Sources/LexiNoteMac/
  App/           App entry, menus, self-tests, screenshot runner
  Core/          Theme engine, data models, Markdown parser, storage, commands, settings
  UI/            Workspace shell, NSTextView editor, preview, inspector, panels, graph,
                 mind map, whiteboard, settings
  Resources/     AppIcon assets (Xcode)
HarmonyOS branch/entry/  HarmonyOS source (porting reference; see branch entry)
docs/specs/      Workspace, theme, and core specs extracted from the upstream project
docs/screenshots/  Final UI captures
scripts/         Build, run, self-test, and screenshot scripts
```

### Code Highlights

- `Core/Theme.swift`: Line-by-line port of `LexiTheme.ets` (`mix / luminance / contrast / readable / fitText`), preserving all 22 key light/dark colors and 6 accent presets.
- `Core/Markdown.swift`: Block/inline Markdown parsing, callouts, math blocks, fenced code, tables, wikilinks, and outline; `LatexRenderer` maps common LaTeX into readable Unicode without embedding a WebView.
- `UI/EditorBridge.swift`: `NSTextView` editing engine preserving system undo, find, spellcheck, inline Markdown styling, and list continuation.
- `UI/RootView.swift`: Title bar / icon rail / sidebar / tabs / empty state; `UI/NoteWorkspace.swift`: tri-mode editor and status bar.
- `Core/AppModel.swift`: Local Markdown I/O, session restoration, search, backlinks, graph, mind map, whiteboard, Trash, and import/export.

## Differences from the HarmonyOS Edition

This is a native port of the **UI and core writing experience**, not a 1:1 line-by-line clone. Desktop layout, visual system, shortcut semantics, and local file model are preserved; the following items are not yet ported or use platform-native alternatives:

| Area | HarmonyOS Edition | macOS Edition |
| --- | --- | --- |
| Live Preview | Click block for inline editing | Full-page rendered preview; hover paragraph and click Edit to jump to the matching source line, with full editing in source mode |
| Math | Built-in offline KaTeX typesetting | Native Unicode/serif approximate rendering covering Greek symbols, fractions, roots, sub/superscripts, matrices; complex math keeps raw source |
| Voice | Offline speech recognition | "Voice Note" opens quick capture panel compatible with macOS system Dictation |
| Plugins | Native plugin host + Obsidian compat layer | Experimental `WKWebView` plugin host with ZIP install and per-capability permissions; compatibility subject to testing |
| Ecosystem Sync | LexiGlow / LumiKit / share clip / widgets | Not ported |
| Multi-Window | Document windows, split view, tab groups | Single main window + tabs; Settings and Trash presented as modal sheets |
| Export | Markdown / JSON / PDF | Markdown / JSON backups; PDF not ported |
| Language | Chinese / English | Simplified Chinese |
| Materials | HDS Immersive Light | Solid layered fills + Liquid Glass (macOS 26+) + system material fallback |

For finer mapping and trade-offs, see [macOS Port Notes](docs/macOS-port-notes.md).

## License and Acknowledgments

- Original work on the macOS branch is licensed under [MITNC-1.0](LICENSE). [Third-party components](THIRD_PARTY_NOTICES.md) retain their own licenses.
- The source for **LexiNote (知萤)** (HarmonyOS / ArkTS / ArkUI) lives on the [HarmonyOS branch](https://github.com/peryixing-lab/LexiNote/tree/HarmonyOS); the macOS edition builds upon its UI and design system in accordance with repository licensing and attribution terms.
- App icons originate from `docs/design/` in the upstream project; note content shown in screenshots is demo data used purely for documentation and is not bundled with the app.
- Thanks to all project and community contributors. Both macOS and HarmonyOS editions are maintained and released together in this repository.

## Contributing

Before opening a PR for this platform, read the [Branch Contributing Guide & PR Guidelines](CONTRIBUTING.md) and set the base branch to `macOS`. For other platforms and shared plugin standards, see the [Main PR Guidelines](https://github.com/peryixing-lab/LexiNote/blob/main/docs/PR_GUIDELINES.md).
