#!/usr/bin/env bash
# Exports every badge tier as an image set into an asset catalog folder, such as
# App/TaskPriority/Assets.xcassets/Badges. Each milestone becomes badge-<id>-t<tier>.imageset
# (tiers count from 1, so a one-off is badge-<id>-t1) with the coin at 256 px (@1x) and
# 512 px (@2x): the app draws badges at up to 256 points. The top tier of a tiered badge has
# the gold rim. It rebuilds any badge whose build in out/ is missing or older than its art,
# badges.json, the frame or the scripts, replaces any badge-*.imageset already in the
# folder so removed or renamed badges leave nothing stale, and leaves everything else there.
# Locked states are drawn by the app; hidden badges have no placeholder.
# Usage: export-assets.sh <asset folder>
[ $# -eq 1 ] || { echo "usage: export-assets.sh <asset folder>" >&2; exit 1; }
mkdir -p "$1" && dest=$(cd "$1" && pwd) || exit 1
source "$(dirname "$0")/lib.sh"
./check-catalog.sh >/dev/null

[ -f "$dest/Contents.json" ] || printf '{\n  "info" : {\n    "author" : "xcode",\n    "version" : 1\n  }\n}\n' >"$dest/Contents.json"
rm -rf "$dest"/badge-*.imageset
stale() { # stale <id> <art>: out/<id>.png is missing or older than what it is built from
  local f
  [ -e "out/$1.png" ] || return 0
  for f in "$2" badges.json make-badge.sh lib.sh frame/frame.png; do [ "$f" -nt "out/$1.png" ] && return 0; done
  return 1
}
n=0
for id in $(jq -r '.badges[].id' badges.json); do
  b=$(badge "$id")
  if stale "$id" "$(art_path "$b")"; then ./make-badge.sh "$id" >/dev/null; fi
  tiers=$(tier_count "$b")
  for ((k = 1; k <= (tiers > 0 ? tiers : 1); k++)); do
    src=out/$id-t$k.png
    if ((tiers == 0)); then src=out/$id.png; fi
    name=badge-$id-t$k
    set_dir=$dest/$name.imageset
    mkdir -p "$set_dir"
    magick "$src" -resize 256x256 "$set_dir/$name.png"
    magick "$src" -resize 512x512 "$set_dir/$name@2x.png"
    cat >"$set_dir/Contents.json" <<EOF
{
  "images" : [
    { "filename" : "$name.png", "idiom" : "universal", "scale" : "1x" },
    { "filename" : "$name@2x.png", "idiom" : "universal", "scale" : "2x" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
EOF
    n=$((n + 1))
  done
done
echo "exported $n image sets to $dest"
