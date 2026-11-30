#!/bin/sh
# Builds dist/EbonCards-<version>.zip with a top-level "EbonCards" folder, so it unzips straight into
# Interface\AddOns\ (WoW only loads an addon whose folder is named like its .toc).
# Packs the .toc, every file the .toc lists, and the README. Version = the .toc's "## Version:" line.
# Used by .github/workflows/release.yml; runs anywhere with sh + zip.
set -eu
NAME=EbonCards
cd "$(dirname "$0")"

VER=$(sed -n 's/^## Version:[[:space:]]*//p' "$NAME.toc" | tr -d '\r[:space:]')
[ -n "$VER" ] || { echo "no '## Version:' line in $NAME.toc" >&2; exit 1; }

rm -rf build
mkdir -p "build/$NAME" dist
cp "$NAME.toc" README.md "build/$NAME/"
# the files the .toc loads: every line that isn't a "##" tag or blank (backslash paths allowed)
grep -v '^##' "$NAME.toc" | tr -d '\r' | sed 's#\\#/#g; /^[[:space:]]*$/d' | while IFS= read -r f; do
  [ -f "$f" ] || { echo "$NAME.toc lists $f, which does not exist" >&2; exit 1; }
  mkdir -p "build/$NAME/$(dirname "$f")"
  cp "$f" "build/$NAME/$f"
done

ZIP="dist/$NAME-$VER.zip"
rm -f "$ZIP"
(cd build && zip -qr "../$ZIP" "$NAME")
rm -rf build
echo "$ZIP"
