#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
REPO_ROOT="$PWD"
THEMES_ONLY=false
if [ "$#" -eq 1 ] && [ "${1:-}" = '--themes-only' ]; then
    THEMES_ONLY=true
elif [ "$#" -ne 0 ]; then
    printf 'Usage: bash scripts/capture-readme.sh [--themes-only]\n' >&2
    exit 1
fi
DEMO_ROOT='/tmp/Foldr-Demo'
# mkdir is atomic: never replace or remove an existing folder belonging to someone else.
if ! mkdir "$DEMO_ROOT"; then
    printf 'The demo folder already exists: %s. Choose another DEMO_ROOT or move it aside.\n' "$DEMO_ROOT" >&2
    exit 1
fi
trap 'rm -rf "$DEMO_ROOT"' EXIT
mkdir -p "$REPO_ROOT/build" "$REPO_ROOT/docs/images"
bash scripts/build-app.sh
swiftc -module-cache-path "$REPO_ROOT/.build/clang-module-cache" scripts/make-demo.swift -o "$REPO_ROOT/build/make-demo"
"$REPO_ROOT/build/make-demo" "$DEMO_ROOT"
APP="$REPO_ROOT/build/Foldr.app/Contents/MacOS/Foldr"
COMMON=(--demo-root "$DEMO_ROOT" --crt 0.18 --inspector-width 300)
if [ "$THEMES_ONLY" = false ]; then
    "$APP" "${COMMON[@]}" --path "$DEMO_ROOT/Studio" --list --theme cream --screenshot "$REPO_ROOT/docs/images/cream-list.png"
    "$APP" "${COMMON[@]}" --path "$DEMO_ROOT/Studio/Field Studies" --photos --theme ayuMirage --screenshot "$REPO_ROOT/docs/images/ayu-photos.png"
    "$APP" "${COMMON[@]}" --path "$DEMO_ROOT/Studio/Exports" --tiles --terminal --terminal-height 240 --theme everforest --screenshot "$REPO_ROOT/docs/images/everforest-terminal.png"
    "$APP" "${COMMON[@]}" --path "$DEMO_ROOT/Studio/Exports" --tiles --split --extra-tab --terminal --terminal-height 260 --theme cream --screenshot "$REPO_ROOT/docs/images/cream-workspace.png"
    # The application icon is drawn by Foldr itself; it contains no user content.
    cp "$REPO_ROOT/build/icon.png" "$REPO_ROOT/docs/images/icon.png"
    for shot in cream-list ayu-photos everforest-terminal cream-workspace; do
        test -s "$REPO_ROOT/docs/images/$shot.png"
    done
fi
# Keep the individual captures in ignored build output. Publish one labelled
# comparison made from the same demo folder and layout for all twelve themes.
THEME_CAPTURES="$REPO_ROOT/build/theme-comparison"
mkdir -p "$THEME_CAPTURES"
swiftc -module-cache-path "$REPO_ROOT/.build/clang-module-cache" scripts/compose-theme-overview.swift -o "$REPO_ROOT/build/compose-theme-overview"
while IFS= read -r theme; do
    "$APP" "${COMMON[@]}" --path "$DEMO_ROOT/Studio" --list --theme "$theme" --screenshot "$THEME_CAPTURES/$theme.png"
done < <("$REPO_ROOT/build/compose-theme-overview" --list)
"$REPO_ROOT/build/compose-theme-overview" "$THEME_CAPTURES" "$REPO_ROOT/docs/images/themes.png"
printf 'README screenshots are in %s/docs/images\n' "$REPO_ROOT"
