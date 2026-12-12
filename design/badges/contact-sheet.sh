#!/usr/bin/env bash
# Puts every badge in badges.json side by side, on a light and a dark page, at the sizes the
# app shows (128, 64 and 32 px), plus its locked state. Tiered badges show their first and
# top tier. Builds any badge missing from out/ first, so it works on a fresh checkout; pass
# --rebuild to rebuild them all. Hidden achievements show nothing until earned, so they have
# no placeholder here. This is the review step: a new badge that drifts from the set stands
# out next to the others.
# Usage: contact-sheet.sh [--rebuild] [out.png]   Default: out/contact-sheet.png
source "$(dirname "$0")/lib.sh"
rebuild=0
if [ "${1:-}" = --rebuild ]; then rebuild=1; shift; fi
dest=${1:-out/contact-sheet.png}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

files=()
locked=()
for id in $(jq -r '.badges[].id' badges.json); do
  if [ $rebuild = 1 ] || [ ! -e "out/$id-locked.png" ]; then ./make-badge.sh "$id"; fi
  files+=("out/$id.png")
  tiers=$(tier_count "$(badge "$id")")
  if [ "$tiers" -gt 1 ]; then files+=("out/$id-t$tiers.png"); fi
  locked+=("out/$id-locked.png")
done

row() { # row <bg> <size> <out> <files...>
  local bg=$1 size=$2 out=$3
  shift 3
  magick montage "$@" -resize ${size}x${size} -tile ${#}x1 -geometry +$((size / 4))+$((size / 6)) \
    -background "$bg" "$out"
}
for bg in '#F1F1F5' '#1C1C1E'; do
  n=${bg:1}
  row $bg 128 "$tmp/$n-128.png" "${files[@]}"
  row $bg 64 "$tmp/$n-64.png" "${files[@]}"
  row $bg 32 "$tmp/$n-32.png" "${files[@]}"
  row $bg 128 "$tmp/$n-locked.png" "${locked[@]}"
  magick "$tmp/$n-128.png" "$tmp/$n-64.png" "$tmp/$n-32.png" "$tmp/$n-locked.png" \
    -background $bg -gravity west -append "$tmp/$n.png"
done
magick "$tmp/F1F1F5.png" "$tmp/1C1C1E.png" -gravity west -append "$dest"
echo "wrote $dest"
