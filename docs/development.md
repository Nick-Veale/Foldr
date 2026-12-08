# Developing Foldr

[Back to the README](../README.md)

## Build and run

Use a Swift 6 toolchain on macOS. The package targets macOS 13 and newer and uses Swift 5 language mode. The first build fetches the pinned SwiftTerm dependency.

```sh
swift run Foldr
```

To create a locally signed application bundle:

```sh
bash scripts/build-app.sh
open build/Foldr.app
```

The packaging script includes Foldr's license and SwiftTerm's resources and license, generates the application icon, and verifies the signature. It builds a fresh bundle before replacing the previous local build. This is a local development build, not a notarized release.

## Project layout

| Location | Responsibility |
| --- | --- |
| `Sources/FoldrCore/` | Filesystem operations, sorting, navigation, photo grouping, RAF preview extraction, and cleanup-command generation |
| `Sources/Foldr/` | AppKit interface, themes, thumbnails, network connections, terminal, and native smoke checks |
| `Tests/FoldrCoreTests/` | Swift Testing suites using temporary fixtures |
| `Resources/` | App bundle metadata |
| `scripts/` | Build, test, and documentation capture tools |
| `docs/images/` | Reviewed screenshots intended for the public README |

Directory reads and sorting run off the main actor. The grid and inspector share a bounded thumbnail cache and three decode workers. Only visible grid items request thumbnails; requests are canceled when items leave view. The inspector requests a higher-resolution preview after resizing settles. Each pane has a directory reader and watcher; shared sidebar and inspector updates come only from the active pane. `BrowserWindowController` owns tabs and global controls, while `BrowserPaneController` owns a pane’s navigation, listing, selection, and terminal. Views stay mounted but hidden for inactive tabs; thumbnail requests pause when a grid has a hidden ancestor.

Pane dragging uses native AppKit table and collection drag writers with private, session-scoped pasteboard tokens. The file-area ancestor handles drops, so folder rows and empty space target the same pane directory. Hover checks use cached metadata; filesystem validation and batch moves run off the main thread. Completed moves are rolled back on failure without replacing existing files. The general clipboard is untouched.

The native terminal uses pinned SwiftTerm 1.21.0 and a local pseudo-terminal. It starts on demand and preserves its process while the drawer or tab is hidden. A native horizontal split view resizes the terminal without restarting the shell. Closing panes shuts down their shells and watchers. For zsh, `TerminalDirectorySync` uses a private temporary directory and FIFO with a `zle -F` handler and a prompt hook. It sends paths as data outside the PTY, preserves the line-editing buffer, and waits until the prompt before following navigation during a running command. Notifications are event-driven, without polling. Startup wrappers source the user’s zsh configuration and are removed when the session closes.

## Run checks

```sh
bash scripts/test.sh
```

For the core suites without opening a native window:

```sh
bash scripts/test.sh --core-only
```

The script configures Swift Testing for Command Line Tools installations that need an explicit framework search path.

Core coverage includes name validation, hidden files, natural sorting, rename/copy/move collisions, symlink handling, grouping rollback, batch-move preflight and rollback, parent/descendant navigation, network-address parsing, malformed RAF headers, photo grouping, and recursive cleanup-command behavior. Cleanup commands are executed only against disposable test fixtures; the tests check that rendered images and files outside the target tree survive.

The UI smoke checks open a real AppKit window. They exercise path navigation, side-button events, filtering, selection, clipboard copy/paste, themes, CRT hit testing, inspector resizing, generated HIF/RAF previews, a 1,003-photo grid, the Photos view, a real terminal session, tab/pane shortcuts, independent pane state, focused action routing, retained shell sessions, tab cleanup, pressed toolbar states, terminal divider resizing, and pane drag-and-drop (List/Tiles/Photos, multiple selections, cancellation, empty destinations, rejection, and listing refresh). The user's clipboard is restored after the checks. Physical mouse configuration and individual camera models still need manual verification.

For focused drag-and-drop checks after building:

```bash
.build/debug/Foldr --drag-drop-smoke-test
```

An additional opt-in check sends real mouse gestures through WindowServer using temporary fixtures. It requires Accessibility permission for the test runner, briefly moves the pointer, and restores it afterward:

```bash
.build/debug/Foldr --drag-drop-smoke-test --native-drag
```

To additionally verify an existing mounted share without modifying its files:

```sh
.build/debug/Foldr --smoke-test --network-path /Volumes/your-share
```

## Refresh the README screenshots

```sh
bash scripts/capture-readme.sh
```

This builds the app and captures four real AppKit windows. macOS may ask for screen-recording permission. The capture windows briefly float above other windows to keep their size consistent with desktop tiling tools.

The workflow:

1. Creates a new `/tmp/Foldr-Demo` folder. It refuses to replace an existing folder at that path.
2. Generates original landscape illustrations, sample documents, HIF/JPG files, and minimal RAF preview fixtures. It does not read personal images or download stock photos.
3. Uses a documentation-only sidebar rooted in that fixture, without the user's home-folder name or mounted shares.
4. Starts a clean terminal session for the terminal screenshot and runs only a fixed folder listing in the demo workspace.
5. Saves the captures into `docs/images/` and removes its temporary fixture.

`--demo-root` requires `--screenshot` and an explicit `--path` inside the demo folder. It affects the capture session only. Normal app launches keep the usual sidebar and network-volume behavior.

Always review the resulting screenshots before publishing. Keep personal review captures in the ignored `build/` directory. The public assets and their provenance are described in [images/README.md](images/README.md).

## Scope

File operations report errors and refuse overwrites, but do not yet offer cancellation, undo, or per-byte progress. The filesystem watcher observes the visible directory rather than every nested file. Network volumes can take longer to read, while new navigation can abandon a pending request.
