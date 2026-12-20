# Using Foldr

[Back to the README](../README.md)

## Default file browser

Install **Foldr.app** in **Applications**, then choose **Foldr → Default File Browser… → Use Foldr** from the menu bar. Quit and reopen apps such as Raycast afterward. Log out and back in when convenient to finish applying the folder-browser setting.

Foldr registers as a folder viewer and saves the folder association and file-viewer preferences used by compatible **Show in Finder**, **Reveal in Finder**, and **Open in Finder** actions. It does not change which apps open individual documents, photos, or other file types. A quick check after logging back in is `open ~/Downloads` in Terminal.

Incoming folder requests reuse an existing pane at that location or open a new tab. A reveal request opens the enclosing folder and selects the requested items; it clears the pane’s filter, shows hidden items when needed, and switches Photos to List so RAW companions can be selected. Files explicitly sent to Foldr are revealed rather than executed. Requests wait for an open rename or confirmation sheet to finish. Network metadata checks run off the main thread.

This does not replace the desktop or the system’s Open and Save dialogs. Some apps explicitly launch Finder and ignore the default file browser. Restarting those apps will not change that behavior. The same limitations apply to other third-party browsers; see the [ForkLift documentation](https://binarynights.com/manual) and [Path Finder guidance](https://support.cocoatech.com/hc/en-us/articles/43506008623508-Make-Path-Finder-Your-Default-File-Browser).

To undo the change, choose **Foldr → Default File Browser… → Use Finder**, then log out and back in. Switch back before uninstalling Foldr.

## Places

Pin your frequently used folders in the sidebar. Click **+** beside **Places** to choose one or several folders, or choose **Go → Add Current Folder to Places**. In List, Tiles, or Photos, you can also select folders, right-click, and choose **Add to Places**. Duplicate shortcuts are ignored.

Right-click any Place and choose **Remove from Places** to remove its shortcut. This works for the default Home, Desktop, Documents, Downloads, Pictures, and Macintosh HD entries too. The folder and its contents stay untouched, and removing the shortcut leaves your current view open.

To personalize a shortcut, right-click it and choose **Change Icon**. Pick from Folder, Home, Documents, Photos, Camera, Music, Video, Work, Archive, Code, Downloads, Desktop, Drive, Network, Favorite, or Art. Each option has a preview; the current choice is checked. **Default** restores the original icon. Your choice is saved across launches and adapts to the active theme. It changes the shortcut inside Foldr, leaving the folder's icon in other apps unchanged.

Places are shared across all tabs and panes and remembered after quitting, even if you remove every entry. Long lists scroll within the sidebar. Mounted network folders can be pinned just like local ones; their shortcuts remain when the server is offline. Connect or mount the share before opening it again. Shortcuts refer to saved paths; if you move or rename a folder, remove its old shortcut and add the new location.

## Appearance

Click **Theme** in the toolbar, or press **⌘,**. Cream is the default, with warm parchment backgrounds and brown ink. Available themes are Cream, Vintage Macintosh, Windows 95, Windows XP (Luna), Mac OS X (Aqua), Mac OS X (Brushed Metal), Gruvbox Light, Gruvbox Dark, Everforest, Ayu Mirage, Catppuccin Mocha, and Catppuccin Latte.

Windows XP adds a blue Luna title bar, warm controls, a pale blue sidebar, and yellow folders. Aqua adds pale pinstriped chrome, rounded glossy buttons, and blue folders. Brushed Metal adds silver gradients and a cached brushed texture. These themes use proportional interface text; file paths and the terminal remain monospaced.

The **CRT intensity** slider runs from Off to 100%, adjusting scanlines, a phosphor grille, and edge shading. The default is 35%. Edge shading is limited to 3% opacity even at full strength, with softer scanlines and grille lines to keep the overall brightness close to CRT Off. It is a static composited layer: no animation loop, flicker, screen capture, or per-frame processing. At zero it is hidden entirely. The overlay never receives mouse events. Terminal, Inspector, and Theme buttons stay pressed while their panel is open. Theme and CRT settings survive restarts; switching themes preserves the current folder, filter, and selection.

## Tabs and panes

**⌘T** opens a tab in the active pane’s directory. **⌃L** splits the current tab into side-by-side panes, starting the new pane in the same directory and view. The **+** and **Split pane** buttons do the same. Click inside a pane to activate it; the accent line marks it when the tab has more than one pane. The toolbar, filter field, sidebar, and inspector follow that pane.

Each pane has independent navigation history, selection, filtering, view mode, and terminal session. Switching tabs preserves their views and does not reload the folder. Folder watchers still pick up filesystem changes. Drag the divider between panes to resize their widths. Extra panes remain at least 320 points wide and can be reached by scrolling horizontally.

Use **⌘1–⌘9** to select tabs by their current position from left to right, or **⇧⌘[ / ⇧⌘]** to cycle through all tabs. A number without an open tab does nothing. These shortcuts also work from the path field and terminal, and appear under **Window → Go to Tab**. **⌥⌘1 / ⌥⌘2 / ⌥⌘3** select List, Tiles, and Photos. **⌘W** closes the current tab; **⌃⇧W** closes the current pane. The × buttons offer the same actions. Closing the last tab closes the window; **⇧⌘W** closes the entire window. Closing a pane or tab ends its terminal sessions and asks before interrupting a foreground command. A file operation must finish before its pane can close. Tabs and panes are not restored after quitting.

## Moving files with drag and drop

Copy/paste, **Move Copied Items Here**, and internal drag-and-drop show a progress panel with an activity indicator, current filename, destination, and completed count. Progress counts the selected files/folders, rather than bytes; the activity indicator keeps running while a single large item finishes. Completed files appear in open destination views during the transfer, and moved files disappear from source views. You can continue browsing while the transfer runs. Fast arrivals are grouped into small updates so the interface stays responsive.

Select files or folders and drag them onto a folder row or tile to move them inside it. This works within a single pane and between panes or tabs; **⌃L** opens another pane. **⌘-click** adds individual items to the selection; **⇧-click** selects a range. The destination folder highlights, and a banner names the folder that will receive the items.

To move between open tabs, keep the mouse button held and press **⌘1–⌘9**, or cycle with **⇧⌘[ / ⇧⌘]**. The original files stay attached while you switch. Drop onto a folder or into empty space in the destination tab. Mouse Back/Forward and folder hover navigation continue working there. Switching tabs cancels pending folder-opening hovers in the old tab; files move only when dropped.

Drop onto a folder to move items inside without opening it; the parent view stays open and selects the destination folder afterward. Drop on empty space in another pane to move into the directory shown in its path bar. Dropping onto a regular file also uses the pane’s directory. A folder cannot be moved into itself or one of its descendants. List, Tiles, Photos, and empty folders all support drops. In Photos view, only the displayed HIF/JPG file moves; its RAW companions stay behind. Use List or Tiles to select both files when you want to move the pair.

To move a selection several folders deep, keep holding the drag and pause over a folder row or tile for about **0.85 seconds**. The banner says **Hold to open**, and the folder opens while you keep holding all the dragged items. Move onto the next folder and pause again to continue descending. After each opening, a fresh pointer movement starts the next hover, so a stationary cursor does not send you through several folders accidentally. Moving away, navigating Back, or ending the drag cancels the pending opening. Files only move when you release them at the final destination; dropping before the pause still moves directly into the highlighted folder.

To move an image or other item into its parent folder, start dragging and press your mouse’s **Back** button while keeping the left button held. **Forward** retraces the folders you backed out of. The same navigation works with Logitech Options+ gestures and **⌘[ / ⌘]** shortcuts. Navigation follows the pane you are dragging over.

You can also hold the drag over **Back**, **Up**, or **Forward** in the toolbar for about two-thirds of a second. Each hover advances one folder; move off the button and back onto it to advance again. Moving away before the delay cancels the hover. Releasing over a navigation button cancels the drop without moving files. Drop into the file area or onto a folder once you reach the destination.

Moves run in the background and both panes refresh afterward, including a source pane in a hidden tab. Same-folder drops are ignored. Existing names are never overwritten: a collision stops the move. If an error occurs after some files have moved, Foldr tries to return those files and reports their remaining locations if recovery is blocked. Drops into Foldr’s terminal or sidebar, and incoming drags from other apps, are not supported.

You can drag one or several files **out of Foldr into Chrome or other apps**. Drop onto a file-upload area, attachment target, or another place that accepts files. External drops use copy semantics, leaving the originals in their current folders. List, Tiles, and Photos all support this; Photos sends only the displayed image, so choose List or Tiles to include its RAW companion. Folders can also be dragged out when the receiving app supports them. The receiving app or website decides which file types and folders it accepts.

## Network servers

Already-mounted network shares appear in **Folders & Volumes**, grouped by server. Open or expand a share like any other folder. The list refreshes when volumes mount, unmount, or are renamed.

Click **Connect to server…** in the sidebar or press **⌘K**. Enter an address such as `smb://nas.local/share`, `nas.local/share`, or a Windows path such as `\\nas\share`. SMB, AFP, and NFS addresses are supported. You can also paste an explicit server URL or Windows network path into the path bar.

The connection sheet discovers nearby SMB/AFP servers while it is open. If a server does not advertise itself, enter its hostname or IP address directly. macOS handles authentication and, when needed, share selection. Foldr does not save passwords. Cancel stops a pending connection. After connecting, the mounted folder opens directly in Foldr.

macOS may request Local Network permission for discovery. If discovery is unavailable, you can still connect by address. Existing shares are shown without reconnecting. A slow server read does not prevent a new local-folder read from starting; Back can abandon a pending navigation.

<a id="browsing-photos-and-terminal"></a>

## Browsing and photos

In Photos and Tiles, click an item, scroll to another, then **Shift-click** to select every item between them in display order, including both endpoints. The first click stays the anchor while you adjust the range with further Shift-clicks. **⌘-click** toggles individual items; **⌘⇧-click** adds a range to the existing selection. Photos selects only displayed HIF/JPG representatives, leaving hidden RAW companions out.

Click **Tiles** above the file list, or press **⌥⌘2**, for an image grid. **⌥⌘1** returns to the list. All three views support multi-selection, the same file actions, and Space for Quick Look. The selected view is remembered. Only visible tiles request thumbnails; requests are canceled as tiles leave view. Leaving a folder also cancels its queued previews. Tiles use two background workers, with a separate worker for the inspector. Both share a 64 MiB memory cache and a 256 MiB local disk cache, so revisiting a server folder can reuse previews without reading the original photos again. First visits still depend on the server and network speed. Changed files get fresh previews automatically. The disposable disk cache lives in `~/Library/Caches/app.foldr.mac/Thumbnails-v2`; you can remove that folder while Foldr is closed to clear it.

Click **Photos** or press **⌥⌘3** for one rendered photo per filename. HIF is preferred over HEIF/HEIC, then JPG/JPEG. Matching uses the filename stem within the same folder, with case-insensitive extensions. RAW-only files and unrelated formats are hidden; folders remain navigable. Tiles show **+ RAF** when a companion exists. Arrow keys, Inspector, Quick Look, copy, rename, move, and Trash use only the displayed file. Right-click **Show RAW companion in List** to reveal the companion. Grouping uses cached directory metadata off the main thread and decodes only visible preview files.

**Remove all RAWs…** in Photos (also in the File menu) opens a copy-only dialog. The preview command lists matching files; the removal command permanently deletes regular `.raf` files, case-insensitively, recursively beneath the displayed folder—including hidden subfolders and unmatched RAWs. It keeps HIF/JPG files, skips symbolic links and linked subfolders, quotes the folder path, and stops if that folder cannot be entered. It does not use Trash. Foldr never runs either command: copy and run the preview in a terminal before choosing to run the removal command.

Drag the divider along the inspector’s left edge to enlarge image previews. Its width is remembered across launches and hide/show, and double-clicking the divider resets it. The file area retains a usable minimum width; shrinking then enlarging the window restores your preferred inspector size. Details scroll below the preview when space is tight. Larger previews load in the background after resizing settles, using bounded 768 / 1,536 / 2,560-pixel sizes in the shared cache.

HIF files are decoded as HEIF. RAF files use their bounded embedded JPEG preview where available, avoiding full RAW development. If ImageIO cannot decode a photo, Foldr tries macOS Quick Look thumbnailing. Camera-specific support still depends on the macOS codecs or installed preview extensions. Embedded preview dimensions are labeled explicitly.

The inspector also displays **text and code files, formatted Markdown, and PDFs**. Text previews are read-only, selectable, and scrollable. Markdown formats headings, emphasis, lists, and code without loading a web page or remote images. PDFs and other document formats use an embedded macOS Quick Look viewer; support for additional formats depends on macOS and installed preview extensions. Media previews do not autoplay.

Select a **folder** to see a scrollable contents preview with names and icons, folders first, and natural filename sorting. It follows the active pane’s **Show Hidden Files** setting and updates when items are added or removed. Double-click an item to reveal and select it in the main file view; single clicks in the preview do not change the main file selection. Empty folders and read errors have separate messages. Very large folders show a sample of up to **200 immediate children**, labeled **open folder for all**. The preview does not scan subfolders, follow child links, calculate recursive sizes, or decode image thumbnails. Opening the folder still displays its full listing.

Document previews use more of the inspector’s height, with file details below them. Text reads and Markdown parsing run in the background, independently of image thumbnails. Large text files show the beginning only—at most 256 KiB read and 64,000 characters displayed—with a notice to open the file for the rest. Changing selection cancels pending work, and hiding the inspector stops new requests and releases its Quick Look view. Binary or unreadable text files show an unavailable message; **Space** or **Open file** provides another way to inspect them.

Right-click in the file area and choose **New Folder…** to create a folder in the directory shown in that pane. This works over items and empty space in List, Tiles, and Photos, including empty folders. The toolbar button and **⇧⌘N** do the same.

Select files and press **⇧⌘G** to name a new folder and move the selection into it. Existing names are never overwritten. A partial failure attempts to return already-moved items; if recovery is blocked, Foldr reports their remaining paths without deleting them.

**Back** always goes up one directory, including when Foldr first opens or you jump to a folder using the sidebar or path bar. **Forward** goes down one level along the path you backed out of. Multiple Back clicks can be retraced with multiple Forward clicks. Opening a different folder clears that return path; refreshing keeps it. The mouse, toolbar arrows, and ⌘[ / ⌘] shortcuts all follow this rule. The Up button and ⌘↑ also climb one level and allow Forward to return.

For an MX Master 3S, Foldr accepts ordinary side-button events and the navigation swipe events sent by Logi Options+. If Options+ has a custom app-specific mapping for Foldr, assign Back/Forward or the shortcuts **⌘[ / ⌘]**.

## Terminal

Click the **terminal icon** beside Inspector, or press **Control + backtick**, to open a shell in the current folder. Drag the divider above the terminal to change its height, or double-click it to reset. The chosen height is remembered for future sessions. Hiding the drawer keeps its process, output, and height; switching tabs also keeps the shell alive.

With zsh (the macOS default), the terminal automatically follows its pane’s folder and runs `pwd` to confirm the current path, even while hidden. It also prints the path when the terminal first opens or you click **Sync folder**. Text you have started typing stays intact and runs only when you press Return. A running command, input-reading program, or multiline command finishes in its original folder; at the next prompt, the terminal follows and prints the latest folder you visited. Refreshing the file view or running ordinary terminal commands does not repeat the path. Automatic confirmation uses the shell's built-in `pwd` and runs only after a successful sync.

A manual `cd` stays in effect until you navigate in the browser again; **Sync folder** returns to the pane’s folder immediately when the shell is ready. Exiting the shell exposes **Restart**, which starts in the current folder. Your zsh startup files still load. Other configured shells retain the manual **cd here** button. Closing Foldr ends the session and asks before interrupting a foreground command.

## Keyboard

| Action | Shortcut |
| --- | --- |
| New tab / new pane | ⌘T / ⌃L |
| Close tab / pane / window | ⌘W / ⌃⇧W / ⇧⌘W |
| Previous / next tab | ⇧⌘[ / ⇧⌘] |
| Select tab 1–9 | ⌘1–⌘9 |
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
| List / image tiles / grouped Photos | ⌥⌘1 / ⌥⌘2 / ⌥⌘3 |
| Terminal drawer | Control + backtick |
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

When a copied item already exists at the destination, Foldr asks you to **Replace**, **Skip**, or **Cancel**. Check **Apply to all remaining conflicts in this copy** to use Replace or Skip for the rest of that batch; the next copy asks again. Skip leaves the existing item untouched and continues. Cancel stops the remaining copies and keeps anything already copied. Escape chooses Cancel; Return chooses Skip.

Replace copies the incoming item to a temporary location before replacing the existing one. Replacing a folder replaces its entire contents; it does not merge folders. Pasting an item into its own folder also prompts, but Replace leaves that same item unchanged. If a replacement cannot finish, Foldr attempts to restore the previous item and reports its recovery location if restoration is blocked. Image and text previews refresh after replacement, even when file size and modification date match.

Moves and renames refuse to overwrite existing files. Trash requires confirmation. Errors, including permission failures and partial batch failures, are shown in the window. File operations do not yet have undo or cancellation during an individual transfer; Cancel is available at copy-conflict prompts.
