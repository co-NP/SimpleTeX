# SimpleTeX

A minimal, native macOS LaTeX editor by **Shahid Hussain**.

> **Vibe coded with [Claude Code](https://claude.com/claude-code).** The app was written by Claude through
> conversation: I described what I wanted, tried each build, and asked for changes; Claude wrote the code,
> tests, icon and GitHub workflows.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-dark.png">
    <img src="docs/screenshot-light.png" width="900"
         alt="SimpleTeX editing a LaTeX project: project files and section outline in the sidebar, highlighted source in tabs, build status and word count in the status bar">
  </picture>
</p>

Built with SwiftUI and an AppKit text view. Requires macOS 15+ and a TeX installation (MacTeX or TeX Live via
Homebrew); Skim is used for PDF viewing. Building from source needs Xcode 26 or later.

**Download:** the latest build is on the [Releases](https://github.com/co-NP/SimpleTeX/releases/latest) page.
It's ad-hoc signed, not notarized, so the first time right-click the app and choose **Open**.

## Build

Open `SimpleTeX.xcodeproj` and run. The first time, Xcode asks you to trust the SwiftTerm build plugin. Click **Trust & Enable**.

From the command line:

```sh
xcodebuild -project SimpleTeX.xcodeproj -scheme SimpleTeX -skipPackagePluginValidation build
xcodebuild -project SimpleTeX.xcodeproj -scheme SimpleTeX -skipPackagePluginValidation test
```

Before distributing, change `PRODUCT_BUNDLE_IDENTIFIER` (currently `com.example.SimpleTeX`) and set a signing team.

## Layout

```
SimpleTeX/
  App/        entry point, menus, window layout, app delegate (inverse search, quit/close guards)
  Workspace/  project state, documents, file watching, crash-recovery backups, outline, main-file detection
  Index/      project symbols (macros, labels, citations) and commands defined by loaded packages
  Editor/     text view (multi-cursor), highlighting + checks, completion, find/replace, gutter
  Build/      TeX discovery, latexmk runner, log parser, Skim forward search
  Sidebar/    file tree, outline, project search, quick open
  Panels/     bottom panel: issues, log, terminal (SwiftTerm)
  Theme/      JSON color themes, settings
SimpleTeXTests/  parsers, completion, package scanning (uses your TeX install), live editor behaviour
```

Folders are synced with Xcode: new files under `SimpleTeX/` are picked up automatically.

## Shortcuts

The full list, including Vim mode, is in **Help ▸ Keyboard Shortcuts** (⌃⌘/), which can also print it.

| Action | Keys |
|---|---|
| Open folder or files / New file / Open quickly | ⌘O / ⌥⌘N / ⌘P |
| Go to symbol / Go to line | ⇧⌘O / ⌘L |
| Jump to definition | ⌃⌘J or ⌘-click |
| Show completions | ⌥⎋ (also opens automatically) |
| Find / Find & replace / Find in project | ⌘F / ⌥⌘F / ⇧⌘F |
| Select next occurrence / all occurrences | ⌘D / ⇧⌘L |
| Add or remove a cursor / column selection | ⌥-click / ⌥-drag |
| Toggle comment / Indent / Outdent | ⌘/ / ⌘] or Tab / ⌘[ or ⇧Tab |
| Rename symbol (label, cite key, macro, environment) | ⌃⌘E or right-click |
| Vim mode on/off | ⌃⌘V |
| Build / Clean build / Stop | ⌘B / ⇧⌘B / ⌘. |
| Forward search in Skim | ⇧⌘J |
| Toggle bottom panel | ⌃` |
| Issues / Log / Terminal | ⌃⌘1 / ⌃⌘2 / ⌃⌘3 |
| Close tab | ⇧⌘W |

## Inverse search (Skim → SimpleTeX)

Settings → Skim → **Use SimpleTeX for Skim Inverse Search**, then ⇧⌘-click in the PDF.
This sets Skim's Sync preset to the command `open "simpletex://open%urlfile?line=%line"`.

## Per-file overrides

```latex
%!TEX root = ../main.tex
%!TEX program = xelatex
```

Build ▸ Build on Save and Build ▸ Allow Shell Escape are remembered per project.

## Unknown-command checks

Commands are checked against TeX primitives, everything defined by the document class and the
loaded packages (found with `kpsewhich`), and macros defined in the project. If a package defines
something in a way the scanner misses, right-click the command → **Ignore Command**.

## Single files

Open a lone `.tex` file with ⌘O, Finder's Open With, or by dropping it on the window or Dock icon. It
opens without scanning its folder (only files next to it are indexed, so `\input`, macros and a `.bib`
alongside still work). **Open Folder as Project** in the sidebar switches to the full project view.
Files inside an open project open as tabs in that project's window.

## Editing extras

- **Math preview:** rest the mouse on `$…$`, `\[…\]` or an `align`/`equation` environment to see it typeset
  (pdflatex, with the project's math packages and your one-line macro definitions).
- **Drag and drop:** dropping an image inserts `\includegraphics`, a `.tex` file `\input`, a `.bib` file
  `\addbibresource`. Files from outside the project can be copied into `figures/`.
- **Vim:** normal/insert/visual/visual-line, counts, `d c y > <` with motions
  (`h j k l w b e W B E 0 ^ $ gg G f F t T ; , % { }`) and text objects (`iw aw i{ a{ i( i[ i$ a$`),
  `x X D C s S r J ~ p P u ⌃R o O I A`, search with `/ n N * #`, and `:w :q :wq :x :wa` or `:<line>`.

## Settings

View menu: ⌘+ / ⌘- / ⌘0 change the editor font, ⌥⌘+ / ⌥⌘- / ⌥⌘0 the interface text
(sidebar, panels, status bar, popups); Appearance (Follow System / Light / Dark / Match Editor Theme)
and Editor Theme can be switched there too.


Appearance (theme, separate light/dark themes for Automatic, font family, size, line spacing),
Editor (wrap off / at window / at a column, page guide, line numbers, current line, tabs vs spaces),
Typing (completion, bracket pairing, auto `\end`, math preview, spelling, command checks, Vim),
Build & Sync (default engine, Skim inverse search).

## Custom themes

Built in: System, System Accent (macOS colors, follow accent and light/dark), Default Light/Dark, Paper,
Solarized, GitHub, Gruvbox (light and dark each), One Dark, Dracula, Nord, Monokai, Tomorrow Night.
Colors in theme files can be hex or `system:<name>` (e.g. `system:controlAccentColor`).


Settings → Open Themes Folder. Copy `Example.json.sample` to `MyTheme.json`, edit the colors, then click Reload Themes.

## App icon

`Design/make_icon.swift` renders `Design/AppIcon-1024.png` (TeX wordmark set in Latin Modern, from TeX Live).
Regenerate the sizes in `SimpleTeX/Assets.xcassets/AppIcon.appiconset` with `sips -z`.

## Screenshots

`Design/make_screenshots.sh` regenerates `docs/screenshot-*.png` from the real app window (debug build,
sample project in `Design/screenshot-project`). Your preferences are restored afterwards.

## License

MIT © 2026 Shahid Hussain — see [LICENSE](LICENSE).
