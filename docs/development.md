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

Directory reads and sorting run off the main actor. The grid and inspector share a 64 MiB memory cache and a 256 MiB local disk cache keyed by path, file identity, attribute-change time, size, modification time, requested resolution, and cache format version. Disk reads/writes and eviction stay off the main thread; thumbnails are stored atomically with hashed filenames in a private cache directory. Two utility workers serve tiles, and a separate user-initiated worker serves the inspector. Quick Look fallback remains within those worker limits, with cancellation and a timeout. Two separate local-cache readers allow cached previews to bypass slow in-flight server reads; inspector cache lookups have priority. Only visible grid items request thumbnails; requests are canceled when items leave view or navigation starts. ImageIO first tries embedded thumbnails for JPEG/RAW tiles. HIF/HEIF/AVIF tiles instead use generated primary-image thumbnails with orientation transforms, avoiding the rotated/clipped embedded thumbnails returned for some Fuji files. A rendering revision in the cache key invalidates older affected previews. The decoder skips unused full-size metadata for grid previews and rasterizes to a bounded bitmap before handing anything to AppKit. Folder watcher descriptor open/close operations also run off the main thread; generation checks reject late subscriptions. Unchanged refreshes retain the current grid and previews, and folder opening can supersede an in-flight refresh. The inspector requests a higher-resolution preview after resizing settles. Each pane has a directory reader and watcher; shared sidebar and inspector updates come only from the active pane. `BrowserWindowController` owns tabs and global controls, while `BrowserPaneController` owns a pane’s navigation, listing, selection, and terminal. Views stay mounted but hidden for inactive tabs; thumbnail requests pause when a grid has a hidden ancestor.

Pane dragging uses native AppKit table and collection drag writers with private, session-scoped pasteboard tokens. Each item also publishes its percent-encoded `public.file-url` for other apps, without reading file contents or generating promises. The source permits `.move` within Foldr and `.copy` outside it; external completion only clears drag state and never deletes source files. Internal drops still require the original pane and private tokens. The file-area ancestor handles drops and hit-tests cached table/collection layout to find folder targets, including within the source pane. Folder rows and tiles target that folder; empty space targets the pane directory. Highlights use the visible row or tile bounds, and successful folder drops select that folder without navigating into it. Hover checks use cached metadata; filesystem validation and batch moves run off the main thread. Completed moves are rolled back on failure without replacing existing files. The general clipboard is untouched.

The drag smoke suite reads exported items through AppKit’s standard `NSURL` pasteboard reader in List/Tiles/Photos, including multiple files, folders, Unicode, spaces, `#`, `%`, Photos representatives, and source preservation after cleanup. Run `.build/debug/Foldr --drag-drop-smoke-test --external-only --path /private/tmp` for these checks alone. Browser upload targets still need a manual drag check; no smoke test uploads files to a service.

A drag-scoped navigation controller retains the original source URLs while listings change. `NavigationApplication` includes side-button, swipe, and shortcut events in AppKit’s drag-tracking event mask; unrelated events excluded by the original mask are deferred until the drag ends. No global input monitor, polling, or Accessibility permission is required. Toolbar hover timers run in tracking mode, advance once per entry, and are canceled by mouse navigation or drag completion.

Numbered and cycling tab shortcuts are also consumed inside the drag-tracking loop. Switching tabs cancels old hover timers and drop feedback, and retargets drag navigation to the new tab’s active pane without ending the source session. Its tokens remain valid in the hidden tab. Drag smoke checks cover these shortcuts through `nextEvent`, cancellation, destination navigation, and multi-file moves with both listings refreshed in List/Tiles/Photos; `--native-drag` also injects a held mouse drag and tab shortcut through WindowServer. Add `--tabs-only` to `--drag-drop-smoke-test` to run just the cross-tab regressions.

Folder spring loading uses a single one-shot timer per hovered pane in common/tracking run-loop modes. Cached row/tile geometry supplies the target; movement beyond five points restarts the 0.85-second dwell. Fresh movement is required after navigation to prevent accidental cascades. Cancel, drop, pane changes, and navigation invalidate pending timers. The original drag tokens and URLs survive nested listing changes, including multi-selection.

The native terminal uses pinned SwiftTerm 1.21.0 and a local pseudo-terminal. It starts on demand and preserves its process while the drawer or tab is hidden. A native horizontal split view resizes the terminal without restarting the shell. Closing panes shuts down their shells and watchers. For zsh, `TerminalDirectorySync` uses a private temporary directory and FIFO with a `zle -F` handler and a prompt hook. It sends paths as data outside the PTY, preserves the line-editing buffer, and waits until the prompt before following navigation during a running command. Notifications are event-driven, without polling. Startup wrappers source the user’s zsh configuration and are removed when the session closes.

## Run checks

Transfers report preparation, per-item completion, errors, and move rollback from the filesystem worker. A lock-protected reporter coalesces bursts into at most one scheduled main-queue update per 100 ms. Completed-file metadata updates cached listings; sorting/grouping stays off the main thread, and native row/tile insertions and removals retain existing thumbnails and selections. Folder watchers defer rescans of affected directories until completion. Navigation applies current transfer changes and excludes the currently incomplete target. Final reconciliation covers metadata failures, rollback, other panes, and in-flight navigation. Counts refer to top-level selected items, not bytes or recursively counted children.

Run `.build/debug/Foldr --transfer-progress-smoke-test --path /private/tmp` for paused copies, a 512-file batch, live List/Tiles/Photos updates, retained tiles/selection, grouped RAWs, navigation during transfer, incomplete-target exclusion, and rollback after a simulated collision. Core tests cover progress ordering, copy naming, partial failures, preflight rejection, rollback changes, and hidden-file filtering using disposable fixtures.

Clipboard copies resolve conflicts on a filesystem worker through a queued native sheet. Only that worker waits for the response; the main thread and Swift cooperative executor stay available. Replace/Skip rules belong to one batch, and Cancel preserves completed copies. Replacements stage the full incoming item in a private sibling directory, validate the existing item's identity/metadata, retain the previous item during installation, and restore it on failure. Recovery failures preserve the backup and report its path. Folder replacement does not merge contents. Move preflight and rollback behavior is unchanged.

File entries refresh URL metadata when read individually, while directory listings retain prefetched values. Thumbnail and text cache keys include file identity and attribute-change time, preventing stale previews after same-size/date replacements without reading file contents during listing.

Run `.build/debug/Foldr --copy-conflicts-smoke-test --path /private/tmp` for the actual dialog buttons, batch rules, cancellation, queued simultaneous conflicts, folder replacements, and image/text preview invalidation. Core tests also cover symlinks, file/folder type changes, concurrent destination changes, failed staging, failed commit/restore, and temporary-file cleanup errors.

Run `.build/debug/Foldr --photo-selection-smoke-test --path /private/tmp` to check Shift-click ranges using native window events and generated photo/RAW pairs. It covers offscreen anchors, forward/reverse/shrinking ranges, Command-click and Command-Shift-click, keyboard selection, folder changes, virtualized tiles, and selection propagation to file actions in Photos and Tiles. Range selection uses listing indexes without loading offscreen images; table-selection echoes preserve the original click anchor.

Document previews use a separate two-worker queue and an 8 MiB / 24-entry memory cache keyed by path, file identity, attribute-change time, size, and modification time. `TextPreview` reads regular files only, using nonblocking open plus `fstat` to reject pipes/devices, with a 256 KiB read cap and 64,000-character display cap. It supports UTF-8, UTF-16 BOMs, and Windows-1252 text. Markdown parses on the worker and displays as native attributed text; no web view or remote resources are involved. PDF and other document previews use asynchronous `QLPreviewView` loading with autoplay disabled. A 100 ms selection delay avoids starting previews for files passed over during keyboard navigation; cancellation and generation checks discard stale text results. Hiding or shutting down the inspector closes its Quick Look view.

Run `.build/debug/Foldr --document-preview-smoke-test --path /private/tmp` to check text, formatted Markdown, PDF viewer integration, resizing, themes, hide/show, binary fallback, truncation, multiselection, and slow-result cancellation using generated fixtures. Core tests cover encodings, bounded reads, pipes, binary files, and cancellation. PDF rendering itself is provided by macOS Quick Look.

Folder previews use a separate two-worker queue and a shallow directory enumerator that stops after 200 entries plus one truncation sentinel. Only basic directory/package/link metadata is prefetched; no file sizes or thumbnail requests are needed. The bounded sample sorts folders first and uses natural filename ordering, with the active pane’s hidden-file setting. It is not a globally sorted prefix of a larger directory. A cancellable `DirectoryWatcher` watches only the currently previewed folder, and hide/show reloads fresh contents. Preview rows do not become the main file selection; double-click routes through the active pane’s existing reveal flow. Run `.build/debug/Foldr --folder-preview-smoke-test --path /private/tmp` for folder previews plus document/inspector regression checks, including live updates, truncation, hidden entries, reveal navigation, errors, and stale-read cancellation.

After a successful terminal folder sync, the zsh hook runs `builtin pwd -L`. The hook invalidates the ZLE display before output and redraws the prompt with the edit buffer intact. It reports the logical working directory once per accepted sync request, without spawning a process or listing files; ordinary prompts do not repeat it. Focused coverage is available with `.build/debug/Foldr --terminal-follow-smoke-test --path /private/tmp`, including deferred path reports, unfinished input, failed syncs, empty folders, and refresh behavior.

```sh
bash scripts/test.sh
```

For the core suites without opening a native window:

```sh
bash scripts/test.sh --core-only
```

The script configures Swift Testing for Command Line Tools installations that need an explicit framework search path.

For Places alone, run `.build/debug/Foldr --places-smoke-test --path /private/tmp` after building. Core tests cover persistence, removal of defaults, empty lists, duplicate paths, offline folders, malformed preferences, and preservation of folder contents. Native checks cover the Go and file context menus, shortcut navigation/removal, scrolling at minimum window size, theme changes, and documentation privacy. Smoke tests use an in-memory Places store, leaving the user's shortcuts untouched. Documentation captures always use staged defaults. Places store ordered paths without resolving bookmarks or fetching folder metadata, so disconnected servers do not block sidebar updates.

Places icon checks also cover saved choices, compatibility with existing shortcuts, invalid icon preferences, checkmarks, Default reset, and theme changes without navigation or scrolling. Add `--places-icons-preview /private/tmp/foldr-place-icons.png` to the focused smoke command to render the actual menu images in light and dark themes for visual review. Icon overrides are stored separately from the folder list; removing a shortcut clears its override.

For external folder/reveal routing alone, run `.build/debug/Foldr --file-browser-smoke-test --path /private/tmp` after building. This checks launch-time queuing, the open delegate, reveal-event payloads, multi-file selection, RAW/hidden-file visibility, pane reuse, and requests received during a sheet. It never changes the default browser. macOS Launch Services delivery must also be checked using a registered `.app` bundle outside a temporary directory: open a folder with `open -a /path/to/Foldr.app /path/to/folder`, repeat while the app is running, and exercise `NSWorkspace.activateFileViewerSelecting` from another process. A process-local `NSFileViewer` argument override can test reveal delivery without changing global preferences.

Core coverage includes name validation, hidden files, natural sorting, rename/copy/move collisions, symlink handling, grouping rollback, batch-move preflight and rollback, parent/descendant navigation, network-address parsing, malformed RAF headers, photo grouping, and recursive cleanup-command behavior. Cleanup commands are executed only against disposable test fixtures; the tests check that rendered images and files outside the target tree survive.

The UI smoke checks open a real AppKit window. They exercise path navigation, side-button events, filtering, selection, clipboard copy/paste, themes, CRT hit testing, inspector resizing, generated HIF/RAF previews, a 1,003-photo grid, the Photos view, a real terminal session, tab/pane shortcuts, independent pane state, focused action routing, retained shell sessions, tab cleanup, pressed toolbar states, terminal divider resizing, and pane drag-and-drop (List/Tiles/Photos, multiple selections, cancellation, empty destinations, folder hit testing, same-pane folder moves, hover retargeting, collision recovery, rejection, listing refresh, tracking-loop navigation, hover timing/cancellation, original-source preservation, parent-folder drops, and multi-file spring loading through three folder levels). The user's clipboard is restored after the checks. Physical mouse configuration and individual camera models still need manual verification.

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

This builds the app and captures four feature screenshots plus twelve real AppKit windows for the combined theme comparison. macOS may ask for screen-recording permission. The capture windows briefly float above other windows to keep their size consistent with desktop tiling tools. To refresh only the comparison, run `bash scripts/capture-readme.sh --themes-only`.

The workflow:

1. Creates a new `/tmp/Foldr-Demo` folder. It refuses to replace an existing folder at that path.
2. Generates original landscape illustrations, sample documents, HIF/JPG files, and minimal RAF preview fixtures. It does not read personal images or download stock photos.
3. Uses a documentation-only sidebar rooted in that fixture, without the user's home-folder name or mounted shares.
4. Starts a clean terminal session for the terminal screenshot and runs only a fixed folder listing in the demo workspace.
5. Saves the captures into `docs/images/` and removes its temporary fixture.

`--demo-root` requires `--screenshot` and an explicit `--path` inside the demo folder. It affects the capture session only. Normal app launches keep the usual sidebar and network-volume behavior.

Always review the resulting screenshots before publishing. Keep personal review captures in the ignored `build/` directory. The public assets and their provenance are described in [images/README.md](images/README.md).

## Scope

Copies prompt before replacing existing items; moves and renames refuse overwrites. A copy can be cancelled at a conflict prompt, preserving completed items. Cancellation during an individual transfer, undo, and per-byte progress are not implemented. The filesystem watcher observes the visible directory rather than every nested file. Network volumes can take longer to read, while new navigation can abandon a pending request.

### Read-only server performance probe

After building, run `.build/debug/Foldr --preview-performance-test --path "/path/to/photo/folder" --performance-child "Child folder"`. It opens a fixed-size Photos view, enters the named child while thumbnails load, and logs navigation latency, main-thread heartbeat gaps, and preview/cache timings for a fixed sample of 12 images (also retained when macOS occludes the window). It does not change source files, capture screenshots, or save preferences. It does populate the disposable thumbnail cache. Run again to measure disk-cache reuse across launches; distinguish warm-cache results from first-visit/network timings. Native smoke checks also cover slow worker cancellation, inspector priority, cache invalidation/corruption/eviction, and a delayed watcher open.

Run `.build/debug/Foldr --thumbnail-smoke-test` for the preview and refresh-navigation regressions without requiring keyboard focus. The full UI suite needs an unlocked desktop.

Orientation checks generate asymmetric JPEG/HIF fixtures for all eight EXIF orientations, checking colour corners in tile/inspector sizes and after disk-cache reload. To also check an affected camera file read-only, add `--orientation-file "/path/to/photo.HIF"` to `--thumbnail-smoke-test`. This compares pixels with an orientation-transformed primary-image thumbnail, writes only disposable temporary previews, and logs no photos.
