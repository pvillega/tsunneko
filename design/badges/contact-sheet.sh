#!/usr/bin/env bash
# Puts every badge in badges.json side by side, on a light and a dark page, at the sizes the
# app shows (128, 64 and 32 px), plus the locked state of the visible badges. Tiered badges
# show their first and top tier. Builds any badge missing from out/ first, so it works on a
# fresh checkout; pass --rebuild to rebuild them all. Hidden achievements show nothing until
# earned, so they appear only unlocked, never as a locked placeholder. This is the review step:
# a new badge that drifts from the set stands out next to the others.
# Usage: contact-sheet.sh [--rebuild] [out.png]   Default: out/contact-sheet.png
source "$(dirname "$0")/lib.sh"
rebuild=0
if [ "${1:-}" = --rebuild ]; then rebuild=1; shift; fi
dest=${1:-out/contact-sheet.png}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cols=13

files=()
locked=()
for id in $(jq -r '.badges[].id' badges.json); do
  if [ $rebuild = 1 ] || [ ! -e "out/$id.png" ]; then ./make-badge.sh "$id"; fi
  b=$(badge "$id")
  files+=("out/$id.png")
  tiers=$(tier_count "$b")
  if [ "$tiers" -gt 1 ]; then files+=("out/$id-t$tiers.png"); fi
  if [ "$(echo "$b" | jq -r '.hidden // false')" != true ]; then locked+=("out/$id-locked.png"); fi
done

grid() { # grid <bg> <size> <out> <files...>: rows of $cols coins
  local bg=$1 size=$2 out=$3
  shift 3
  magick montage "$@" -resize ${size}x${size} -tile ${cols}x -geometry +$((size / 4))+$((size / 6)) \
    -background "$bg" "$out"
}
for bg in '#F1F1F5' '#1C1C1E'; do
  n=${bg:1}
  grid $bg 128 "$tmp/$n-128.png" "${files[@]}"
  grid $bg 64 "$tmp/$n-64.png" "${files[@]}"
  grid $bg 32 "$tmp/$n-32.png" "${files[@]}"
  grid $bg 128 "$tmp/$n-locked.png" "${locked[@]}"
  magick "$tmp/$n-128.png" "$tmp/$n-64.png" "$tmp/$n-32.png" "$tmp/$n-locked.png" \
    -background $bg -gravity west -append "$tmp/$n.png"
done
magick "$tmp/F1F1F5.png" "$tmp/1C1C1E.png" -gravity west -append "$dest"
echo "wrote $dest"
