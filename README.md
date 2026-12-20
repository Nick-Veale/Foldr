<p align="center">
  <img src="docs/images/icon.png" width="88" height="88" alt="Foldr folded F app icon">
</p>

<h1 align="center">Foldr</h1>

<p align="center">A fast, native macOS file browser with a built-in terminal and a retro Macintosh feel.</p>
<p align="center"><strong>macOS 13+</strong> · Swift + AppKit · Tabs &amp; panes · Twelve themes</p>

<p align="center">
  <a href="#built-in-terminal">Terminal</a> ·
  <a href="#tabs-and-panes">Tabs &amp; panes</a> ·
  <a href="#three-ways-to-browse">Photo browsing</a> ·
  <a href="#make-it-feel-like-your-mac">Themes</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="docs/usage.md">User guide</a>
</p>

![Foldr in Everforest: image tiles, an image inspector, and a built-in terminal running commands in the same folder.](docs/images/everforest-terminal.png)

*File browsing and a live terminal in one window. Every screenshot uses generated demo artwork and sample files—no personal photos.*

## Built-in terminal

Open a folder, press **Control + backtick**, and run a command right there: `git status`, `ls -lah`, or whatever the job needs. Navigate to another folder and the terminal follows. Each pane has its own interactive shell.

- **Follows your folders.** With zsh, the terminal changes directory as you browse and runs `pwd` to confirm the current path, even while the drawer is hidden. There is no need to copy paths or keep typing `cd`.
- **Keeps your input intact.** Anything you have started typing stays at the prompt. Following a folder never submits your unfinished command.
- **Lets running commands finish.** Programs and multiline commands keep their original directory. When the prompt returns, the terminal follows the latest folder you visited.
- **Keeps the session alive.** Hide the drawer or switch tabs and return to the same shell, output, and running work.
- **Makes room when you need it.** Drag the terminal’s top divider to change its height; double-click to reset. The chosen height is remembered.

Click the terminal icon beside Inspector to show or hide it. Your zsh startup configuration still loads. If you use `cd` yourself, **Sync folder** returns the shell to the folder shown in that pane. Other configured shells retain the manual **cd here** button.

[More about terminal behavior →](docs/usage.md#terminal)

## Tabs and panes

Press **⌘T** to open a new tab in the current folder. Press **⌃L** to add a side-by-side pane inside that tab, starting in the same directory and view.

Each pane keeps its own path, selection, filter, view mode, navigation history, and terminal session. Click a pane to direct the toolbar, sidebar, and inspector to it. Drag the divider between panes to adjust their widths; extra panes scroll horizontally when the window gets crowded.

**Drag files onto folders to move them.** Select one or several items in List, Tiles, or Photos, then drop them onto a folder in the same pane or another pane. The folder highlights as you hover. Dropping on empty space in another pane moves them into the folder shown in its path bar. The affected panes refresh automatically. Existing files are never replaced; in Photos view, only the displayed HIF/JPG moves, leaving RAW companions in place.

**Keep dragging through nested folders.** Pause over a folder for just under a second to open it, then move onto the next folder and pause again. The whole selection stays attached until you drop it at the destination.

**Move files between tabs.** Keep holding the mouse button and press **⌘1–⌘9** to switch tabs, or **⇧⌘[ / ⇧⌘]** to cycle through them. Drop onto a folder or into the destination tab’s file area. The original selection stays attached as you switch tabs and navigate.

**Drag into other apps.** Drop files from List, Tiles, or Photos into Chrome upload areas, mail attachments, or other apps that accept files. External drops copy or open the files, leaving the originals in place. Photos view sends the displayed HIF/JPG; use List or Tiles to include RAW companions.

Need to move something up a folder? Keep dragging and press your mouse’s **Back** button, or pause over the toolbar’s **Back/Up** button. **Forward** works too. Navigation keeps hold of the original files; drop them when you reach the destination.

![Cream theme with two tabs, side-by-side file panes, and a resizable terminal drawer.](docs/images/cream-workspace.png)

Switching tabs preserves the views without reloading their folders. **⌘1–⌘9** selects tabs by their position from left to right; a number without an open tab does nothing. **⇧⌘[ / ⇧⌘]** switches tabs, **⌘W** closes the current tab, and **⌃⇧W** closes the current pane. Tabs and panes are kept for the current session; they are not restored after quitting.

## A familiar place for your files

Foldr puts the full folder path at the top and keeps everyday file operations close by.

- **Everyday essentials.** Create folders, rename, multi-select, copy/paste, move, and send files to Trash. Right-click in the file area and choose **New Folder…**, including in empty folders. Press **⇧⌘G** to name a new folder and move the selection into it, in the same directory.
- **Visible transfer progress.** Copy/paste and drag-and-drop transfers show the current file, destination, completed count, and progress bar. Files appear in the destination as they finish, with existing thumbnails kept in place.
- **Your choice when names clash.** Copies ask whether to **Replace**, **Skip**, or **Cancel**, with a checkbox to apply your choice to all remaining conflicts in that copy. Cancel keeps files already copied.
- **A proper path bar.** Type a path, paste a `file://` URL, or use `~`. Back climbs one level up the folder tree; Forward retraces the folders you backed out of. Mouse side buttons work too, including navigation gestures from Logi Options+.
- **Find what you need.** Filter the current folder, sort the list by name, kind, size, or date, and toggle hidden files. Folder listings refresh as items are added, removed, or renamed.
- **Room for previews.** Inspect images, text and code files, formatted Markdown, PDFs, and other documents supported by macOS Quick Look. Text is selectable and scrollable; large files show a bounded excerpt to keep browsing responsive. Drag the inspector’s left divider for more room, or press Space for a separate Quick Look window. HIF/HEIF and RAF embedded previews remain supported.
- **Peek inside folders.** Select a folder to see its contents in the inspector, with folders first and names sorted naturally. Double-click a preview item to reveal it in the main file view. Large previews show up to 200 items to keep browsing responsive.
- **Your files, wherever they live.** Browse external drives and mounted network shares, or press **⌘K** to connect to an SMB, AFP, or NFS server. Mounted shares appear in the sidebar; nearby SMB/AFP servers can be discovered in the connection dialog.
- **Your own Places.** Click **+** beside Places to pin folders, choose **Go → Add Current Folder to Places**, or right-click selected folders and choose **Add to Places**. Right-click any Place to choose from 16 retro icons or remove its shortcut, including the defaults. Your folders and icon choices are remembered across launches.

![Foldr in Cream: a full path bar, folder tree, file list, and resizable image inspector showing an original landscape illustration.](docs/images/cream-list.png)

## Three ways to browse

| View | Best for | Shortcut |
| --- | --- | --- |
| **List** | Names, sizes, dates, and quick file operations | ⌥⌘1 |
| **Tiles** | Scanning a folder visually with image thumbnails | ⌥⌘2 |
| **Photos** | Browsing HIF/JPG images without stepping through their RAF companions | ⌥⌘3 |

### One shot, one preview

Photos groups files with the same filename stem and displays the HIF or JPG, with a **+ RAF** badge for its RAW companion. HIF/HEIF/HEIC takes preference over JPG/JPEG when both exist. Arrow keys, previews, and file actions use the displayed photo; the RAW stays separate. Right-click **Show RAW companion in List** when you want to work with it.

![Photos view in Ayu Mirage, showing eight generated landscapes grouped with their RAF companions and a larger image preview.](docs/images/ayu-photos.png)

**Remove all RAWs…** opens a dialog with commands to preview and recursively remove RAF files from the current folder and its subfolders. Foldr provides the commands to copy; it never executes them. The removal command permanently deletes matching RAF files, keeping HIF/JPG files. It does not use Trash.

[Photo grouping, preview support, and cleanup details →](docs/usage.md#browsing-and-photos)

## Make it feel like your Mac

Cream is the default: warm backgrounds, pixel-style icons, and subtle striped chrome. Choose from twelve themes:

**Cream · Vintage Macintosh · Windows 95 · Windows XP (Luna) · Mac OS X (Aqua) · Mac OS X (Brushed Metal) · Gruvbox Light · Gruvbox Dark · Everforest · Ayu Mirage · Catppuccin Mocha · Catppuccin Latte**

[![All twelve Foldr themes, shown side by side with the same file list and image inspector. Each window is labelled with its theme name.](docs/images/themes.png)](docs/images/themes-full.png)

*The same demo workspace in every theme, with CRT intensity at 18%. Click the image to view it full size.*

Open **Theme** or press **⌘,** to change the palette and adjust **CRT intensity**, from Off to visible scanlines with very light edge shading. The XP and early Mac OS X themes also change the title bars, buttons, interface fonts, and folder colours. Terminal, Inspector, and Theme buttons stay pressed while their panel is open.

Theme, CRT intensity, view mode, inspector width, and terminal height are remembered across launches.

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
open -a build/Foldr.app ~/Downloads
```

### Use Foldr as your default file browser

From the installed app, choose **Foldr → Default File Browser… → Use Foldr**. Folder-opening requests and supported **Show in Finder** actions will open Foldr. Quit and reopen other apps, including Raycast, for reveal actions. Log out and back in to finish applying the folder-browser setting.

External requests reuse a pane already showing the folder or open a new tab, preserving your other tabs and terminals. Revealed files are selected, including hidden files and RAW companions normally hidden in Photos view.

The desktop, system Open/Save dialogs, and apps that explicitly request Finder retain their macOS behavior. Return to the same menu and choose **Use Finder** to switch back before uninstalling Foldr. [More details](docs/usage.md#default-file-browser).

## Keyboard essentials

⌘ = Command · ⌃ = Control · ⇧ = Shift · ⌥ = Option

| Action | Shortcut |
| --- | --- |
| Show / hide terminal | Control + backtick |
| New tab / new pane | ⌘T / ⌃L |
| Close tab / pane / window | ⌘W / ⌃⇧W / ⇧⌘W |
| Previous / next tab | ⇧⌘[ / ⇧⌘] |
| Select tab 1–9 | ⌘1–⌘9 |
| List / Tiles / Photos | ⌥⌘1 / ⌥⌘2 / ⌥⌘3 |
| Edit the full path | ⌘L |
| Back to parent / forward into previous folder | ⌘[ / ⌘] |
| Filter the current folder | ⌘F |
| Quick Look | Space |
| Copy / paste | ⌘C / ⌘V |
| Move copied files here | ⌥⌘V |
| Copy full path | ⇧⌘C |
| New folder | ⇧⌘N |
| New folder with selection | ⇧⌘G |
| Rename | Return |
| Show / hide Inspector | ⌥⌘I |
| Show / hide hidden files | ⇧⌘. |
| Connect to server | ⌘K |
| Theme and CRT settings | ⌘, |

[Full keyboard reference and usage notes →](docs/usage.md#keyboard)

## Built to stay responsive

Foldr uses Swift and AppKit, with native table rows and collection views that reuse visible items. Directory reads, sorting, grouping, and bulk file operations run away from the interface thread. Thumbnails load only for visible tiles. Leaving a folder cancels its queued previews immediately, and network-folder monitoring runs in the background. Two tile workers and a separate inspector worker keep preview work bounded, including Quick Look fallback. JPEG/RAW embedded previews are used where available. HIF/HEIF previews are generated at the required size to preserve camera orientation; larger inspector previews load after resizing settles. A shared 64 MiB memory cache and a 256 MiB local disk cache make repeat visits faster, including after relaunching Foldr.

The folder tree reads branches as you expand them. Shells start only when you open a terminal, and folder following is driven by shell events. Tabs retain their views when you switch. CRT texture is static, with no animation loop or per-frame processing. There is no web runtime, analytics, or recursive disk index.

## Current scope

Foldr is a standalone file browser. It does not replace Finder's desktop or system file dialogs. It currently has one window with tabs and panes. Internal drags move items within or between panes and tabs; outgoing drags send files to other apps. Incoming drags from other apps, tab restoration across launches, file-operation undo, and cancellation during an individual file transfer are not implemented yet. A copy can be cancelled when a name-conflict dialog appears. Camera preview support depends on macOS codecs and installed preview extensions. Automatic terminal folder following currently supports zsh; other shells use manual synchronization.

## Development

```sh
bash scripts/test.sh
```

The test suite covers filesystem behavior, photo grouping, cleanup commands, previews, tabs and panes, drag-and-drop moves and recovery, external folder/reveal requests, terminal resizing, and automatic folder following—including unfinished input and running commands—using temporary fixtures. [Build details, test coverage, and screenshot generation →](docs/development.md)

The terminal is powered by [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm). The screenshots contain original illustrations generated by the [demo script](scripts/make-demo.swift).

## License

[MIT License](LICENSE) · Copyright (c) 2026 Nick Veale.

Third-party dependencies retain their own licenses. Foldr's and SwiftTerm's license texts are included in the built app.
