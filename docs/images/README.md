# Public screenshot assets

These screenshots show the real Foldr AppKit interface with a staged demo workspace.

| File | Contents |
| --- | --- |
| `cream-list.png` | Cream theme, list view, full path bar, and image inspector |
| `ayu-photos.png` | Ayu Mirage theme, grouped HIF/JPG + RAF illustrations, and inspector |
| `everforest-terminal.png` | Everforest theme, image tiles, and an interactive terminal drawer |
| `cream-workspace.png` | Cream theme with two tabs, side-by-side panes, and a resized terminal |
| `themes.png` / `themes-full.png` | Inline preview and full-size version of all twelve themes in a labelled 3-by-4 comparison of real windows, using the same list view and inspector at 18% CRT intensity |
| `icon.png` | Foldr's folded F application icon, drawn by the app |

All landscape illustrations and sample documents are generated locally by `scripts/make-demo.swift`. No personal photographs, stock images, or downloaded assets are used. RAF files in the demo are minimal embedded-preview fixtures, not real camera exposures. The demo sidebar hides the machine's home-folder name and mounted network shares.

Regenerate from the repository root with `bash scripts/capture-readme.sh`, then review every image before publishing. Earlier local review screenshots are kept in the ignored `build/` directory and are not documentation assets.

Use `bash scripts/capture-readme.sh --themes-only` to refresh just the theme comparison. `scripts/compose-theme-overview.swift` arranges the twelve captures and adds labels; it does not redraw the app interface. Its theme manifest should match `AppTheme` in `Sources/Foldr/Appearance.swift`. Individual captures remain in ignored `build/theme-comparison/`.
