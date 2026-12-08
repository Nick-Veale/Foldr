# Using Foldr

[Back to the README](../README.md)

## Appearance

Click **Theme** in the toolbar, or press **⌘,**. Cream is the default, with warm parchment backgrounds and brown ink. Available themes are Cream, Vintage Macintosh, Windows 95, Gruvbox Light, Gruvbox Dark, Everforest, Ayu Mirage, Catppuccin Mocha, and Catppuccin Latte.

The **CRT intensity** slider runs from Off to 100%, adjusting scanlines, a phosphor grille, and edge shading. The default is 35%. It is a static composited layer: no animation loop, flicker, screen capture, or per-frame processing. At zero it is hidden entirely. The overlay never receives mouse events. Theme and CRT settings survive restarts; switching themes preserves the current folder, filter, and selection.

## Network servers

Already-mounted network shares appear in **Folders & Volumes**, grouped by server. Open or expand a share like any other folder. The list refreshes when volumes mount, unmount, or are renamed.

Click **Connect to server…** in the sidebar or press **⌘K**. Enter an address such as `smb://nas.local/share`, `nas.local/share`, or a Windows path such as `\\nas\share`. SMB, AFP, and NFS addresses are supported. You can also paste an explicit server URL or Windows network path into the path bar.

The connection sheet discovers nearby SMB/AFP servers while it is open. If a server does not advertise itself, enter its hostname or IP address directly. macOS handles authentication and, when needed, share selection. Foldr does not save passwords. Cancel stops a pending connection. After connecting, the mounted folder opens directly in Foldr.

macOS may request Local Network permission for discovery. If discovery is unavailable, you can still connect by address. Existing shares are shown without reconnecting. A slow server read does not prevent a new local-folder read from starting; Back can abandon a pending navigation.

## Browsing, photos, and terminal

Click **Tiles** above the file list, or press **⌘2**, for an image grid. **⌘1** returns to the list. All three views support multi-selection, the same file actions, and Space for Quick Look. The selected view is remembered. Only visible tiles request thumbnails; requests are canceled as tiles leave view. Grid and inspector share a 64 MiB cache and at most three ImageIO decoding workers.

Click **Photos** or press **⌘3** for one rendered photo per filename. HIF is preferred over HEIF/HEIC, then JPG/JPEG. Matching uses the filename stem within the same folder, with case-insensitive extensions. RAW-only files and unrelated formats are hidden; folders remain navigable. Tiles show **+ RAF** when a companion exists. Arrow keys, Inspector, Quick Look, copy, rename, move, and Trash use only the displayed file. Right-click **Show RAW companion in List** to reveal the companion. Grouping uses cached directory metadata off the main thread and decodes only visible preview files.

**Remove all RAWs…** in Photos (also in the File menu) opens a copy-only dialog. The preview command lists matching files; the removal command permanently deletes regular `.raf` files, case-insensitively, recursively beneath the displayed folder—including hidden subfolders and unmatched RAWs. It keeps HIF/JPG files, skips symbolic links and linked subfolders, quotes the folder path, and stops if that folder cannot be entered. It does not use Trash. Foldr never runs either command: copy and run the preview in a terminal before choosing to run the removal command.

Drag the divider along the inspector’s left edge to enlarge image previews. Its width is remembered across launches and hide/show, and double-clicking the divider resets it. The file area retains a usable minimum width; shrinking then enlarging the window restores your preferred inspector size. Details scroll below the preview when space is tight. Larger previews load in the background after resizing settles, using bounded 768 / 1,536 / 2,560-pixel sizes in the shared cache.

HIF files are decoded as HEIF. RAF files use their bounded embedded JPEG preview where available, avoiding full RAW development. If ImageIO cannot decode a photo, Foldr tries macOS Quick Look thumbnailing. Camera-specific support still depends on the macOS codecs or installed preview extensions. Embedded preview dimensions are labeled explicitly.

Select files and press **⇧⌘G** to name a new folder and move the selection into it. Existing names are never overwritten. A partial failure attempts to return already-moved items; if recovery is blocked, Foldr reports their remaining paths without deleting them.

Click the **terminal icon** beside Inspector, or press **⌃`**, to open a shell in the current folder. Hiding the drawer keeps its process and output. Browsing elsewhere does not inject commands into a running shell. **cd here** inserts a quoted command for the folder you're browsing; press Return to execute it. It refuses to insert while a foreground program is running. Exiting the shell allows **cd here** to start a fresh session. Closing Foldr ends the session and asks before interrupting a foreground command.

**Back** always goes up one directory, including when Foldr first opens or you jump to a folder using the sidebar or path bar. **Forward** goes down one level along the path you backed out of. Multiple Back clicks can be retraced with multiple Forward clicks. Opening a different folder clears that return path; refreshing keeps it. The mouse, toolbar arrows, and ⌘[ / ⌘] shortcuts all follow this rule. The Up button and ⌘↑ also climb one level and allow Forward to return.

For an MX Master 3S, Foldr accepts ordinary side-button events and the navigation swipe events sent by Logi Options+. If Options+ has a custom app-specific mapping for Foldr, assign Back/Forward or the shortcuts **⌘[ / ⌘]**.

## Keyboard

| Action | Shortcut |
| --- | --- |
| Edit full path | ⌘L |
| Back / forward | ⌘[ / ⌘] |
| Back / forward with mouse | Side buttons 4 / 5 (AppKit numbers 3 / 4) |
| Appearance and CRT | ⌘, |
| Connect to server | ⌘K |
| Parent folder | ⌘↑ |
| Open selection | ⌘↓, ⌘O, or double-click |
| Rename | Return |
| New folder | ⇧⌘N |
| New folder with selection | ⇧⌘G |
| List / image tiles / grouped Photos | ⌘1 / ⌘2 / ⌘3 |
| Terminal drawer | ⌃` |
| Copy / paste | ⌘C / ⌘V |
| Move copied files here | ⌥⌘V |
| Copy full path | ⇧⌘C |
| Select all | ⌘A |
| Quick Look | Space or ⌘Y |
| Filter current folder | ⌘F |
| Hidden files | ⇧⌘. |
| Refresh | ⌘R |
| Inspector | ⌥⌘I |
| Move to Trash | ⌘Delete |
| Cancel path/filter editing | Escape |


## File operations

Copies receive `copy`, `copy 2`, etc. suffixes when necessary. Moves and renames refuse to overwrite existing files. Trash requires confirmation. Errors, including permission failures and partial batch failures, are shown in the window. File operations do not yet have undo or cancellation.
