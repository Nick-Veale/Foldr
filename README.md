<p align="center">
  <img src="docs/images/icon.png" width="88" height="88" alt="Foldr app icon">
</p>

<h1 align="center">Foldr</h1>

<p align="center">A fast, native macOS file browser with a retro Macintosh feel.</p>
<p align="center"><strong>macOS 13+</strong> · Swift + AppKit · Nine themes · Adjustable CRT texture</p>

<p align="center">
  <a href="#get-started">Get started</a> ·
  <a href="#three-ways-to-browse">Screenshots</a> ·
  <a href="docs/usage.md">User guide</a> ·
  <a href="docs/development.md">Development</a>
</p>

![Foldr in Cream: a full path bar, folder tree, file list, and image inspector showing an original landscape illustration.](docs/images/cream-list.png)

*Cream theme, list view. Every screenshot uses generated demo artwork and sample files—no personal photos.*

## A familiar place for your files

Foldr puts the full folder path at the top and keeps everyday file operations close by. Browse a folder tree, preview images, connect to your home server, or open a terminal without leaving the window.

- **Everyday essentials.** New folders, rename, multi-select, copy/paste, move, and Trash. Press **⇧⌘G** to move a selection into a new named folder.
- **A proper path bar.** Type a path, paste a `file://` URL, or use `~`. Back climbs to the parent folder; Forward retraces the folders you backed out of. Mouse side buttons work too.
- **Room for previews.** Drag the inspector divider to enlarge images, or press Space for macOS Quick Look. HIF/HEIF and RAF embedded previews are supported.
- **Your files, wherever they live.** Browse mounted network shares and external drives, or connect to a server with **⌘K**.
- **A quieter kind of retro.** Pixel-style icons, subtle striped chrome, nine themes, and a CRT intensity slider that goes all the way to Off.

## Three ways to browse

| View | Best for | Shortcut |
| --- | --- | --- |
| **List** | Names, sizes, dates, and quick file operations | ⌘1 |
| **Tiles** | Scanning a folder visually with image thumbnails | ⌘2 |
| **Photos** | Browsing HIF/JPG images without stepping through their RAF companions | ⌘3 |

### One shot, one preview

Photos groups matching filenames and displays the HIF or JPG, with a **+ RAF** badge for its RAW companion. Arrow keys, previews, and file actions use the displayed photo. Right-click **Show RAW companion in List** when you want the original RAW.

![Photos view in Ayu Mirage, showing eight generated landscapes grouped with their RAF companions and a larger image preview.](docs/images/ayu-photos.png)

**Remove all RAWs…** opens a dialog with copyable preview and recursive cleanup commands. Foldr never runs them. The removal command permanently deletes RAF files in the current folder and its subfolders; it does not use Trash. [Read about photo browsing and cleanup →](docs/usage.md#browsing-photos-and-terminal)

### A terminal, right where you're working

Open the terminal drawer beside Inspector, or press **⌃`**. It starts an interactive shell in the current folder and keeps the session alive when hidden. **cd here** lets you follow the folder you're browsing when you're ready.

![Tiles view in Everforest with a native terminal drawer listing the generated demo workspace.](docs/images/everforest-terminal.png)

### Pick your palette

**Cream · Vintage Macintosh · Windows 95 · Gruvbox Light · Gruvbox Dark · Everforest · Ayu Mirage · Catppuccin Mocha · Catppuccin Latte**

Open **Theme** or press **⌘,**. The theme, CRT intensity, view mode, and inspector width are remembered across launches.

## Get started

**To build:** a Mac with a Swift 6 toolchain, supplied by Xcode 16 or newer or compatible Apple Command Line Tools. **To run the built app:** macOS 13 or newer.

If you need the Command Line Tools, run `xcode-select --install`. Then, from this repository:

```sh
bash scripts/build-app.sh
open build/Foldr.app
```

The first build downloads the pinned terminal dependency. Move **build/Foldr.app** into **Applications** to launch it from Raycast or Spotlight. The app is signed locally; this build is not notarized for distribution to other Macs.

For development:

```sh
swift run Foldr
```

To open a particular folder:

```sh
open build/Foldr.app --args --path ~/Downloads
```

## Keyboard essentials

| Action | Shortcut |
| --- | --- |
| Edit the full path | ⌘L |
| Back to parent / forward into previous folder | ⌘[ / ⌘] |
| Filter the current folder | ⌘F |
| Quick Look | Space |
| Copy / paste | ⌘C / ⌘V |
| Move copied files here | ⌥⌘V |
| New folder | ⇧⌘N |
| New folder with selection | ⇧⌘G |
| Rename | Return |
| Toggle Inspector | ⌥⌘I |
| Connect to server | ⌘K |
| Theme and CRT settings | ⌘, |

[Full keyboard reference and usage notes →](docs/usage.md#keyboard)

## Built to stay responsive

Foldr uses Swift and AppKit, with native table rows and collection views that reuse visible items. Directory reads, sorting, grouping, and bulk file operations run away from the interface thread. Thumbnails load only for visible tiles, with a shared 64 MiB cache and at most three decoding workers.

The folder tree reads branches as you expand them. The terminal starts only when opened. CRT texture is static: no animation loop or per-frame processing. There is no web runtime, analytics, or recursive disk index.

## Current scope

Foldr is a standalone file browser. It does not replace Finder's desktop or system file dialogs. It currently has one window; tabs, drag-and-drop, file-operation undo, and operation cancellation are not implemented yet. Camera preview support depends on macOS codecs and installed preview extensions.

## Development

```sh
bash scripts/test.sh
```

The test suite covers filesystem behavior, photo grouping, cleanup commands, and native UI flows using temporary fixtures. [Build details, test coverage, and screenshot generation →](docs/development.md)

The terminal is powered by [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm). The screenshots contain original illustrations generated by the [demo script](scripts/make-demo.swift).

## License

[MIT License](LICENSE) · Copyright (c) 2026 Nick Veale.

Third-party dependencies retain their own licenses. Foldr's and SwiftTerm's license texts are included in the built app.
