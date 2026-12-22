#!/usr/bin/env bash
# Assembles one badge from frame/frame.png and its painted art. Every badge gets the same
# frame, art placement, shadow and tier marks, so only the painted art varies.
# Usage: make-badge.sh <id>     Output in out/ (see README).
source "$(dirname "$0")/lib.sh"
[ $# -eq 1 ] || die "usage: make-badge.sh <id>"
id=$1
b=$(badge "$id")
art=$(art_path "$b")
tiers=$(tier_count "$b")
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p out/gc

# 0. Remove this badge's earlier outputs, matching its exact names only, so a rebuild with
#    fewer tiers leaves nothing stale and other ids that start the same way are untouched.
for f in out/"$id"* out/gc/"$id"*; do
  n=$(basename "$f")
  if [[ $n =~ ^$id(-t[0-9]+)?(@512|-locked)?\.png$ ]]; then rm -f "$f"; fi
done

# 1. Clean the art (lib.sh, the same step check-badge.sh measures), then fit it into a 640 px box.
clean_art "$art" "$tmp/clean.png"
magick "$tmp/clean.png" -resize 640x640 "$tmp/art.png"

# 2. Place it on the 1024 canvas, centred 12 px above the middle, with one fixed soft shadow.
magick -size 1024x1024 xc:none \
  \( "$tmp/art.png" -background black -shadow 28x14+0+18 \) -gravity center -geometry +0-4 -compose Over -composite \
  "$tmp/art.png" -gravity center -geometry +0-12 -compose Over -composite "$tmp/layer.png"

# 3. Frame, then art. The top tier gets a gold rim instead of indigo-violet.
frame=frame/frame.png
ring() { # tier marks: one pip per tier along the bottom of the rim; earned pips are white
  local n=$1 k=$2 draw="" i a x y fill
  for ((i = 0; i < n; i++)); do
    a=$(awk -v i=$i -v n=$n 'BEGIN { print (90 + (i - (n - 1) / 2) * -9) * 3.14159265 / 180 }')
    x=$(awk -v a=$a 'BEGIN { printf "%.1f", 512 + 473 * cos(a) }')
    y=$(awk -v a=$a 'BEGIN { printf "%.1f", 512 + 473 * sin(a) }')
    if ((i < k)); then fill="rgba(255,255,255,0.95)"; else fill="rgba(30,20,90,0.35)"; fi
    draw+="fill $fill circle $x,$y $(awk -v x=$x 'BEGIN { print x + 13 }'),$y "
  done
  echo "$draw"
}
compose() { # compose <frame> <out> [pips]
  magick "$1" "$tmp/layer.png" -compose Over -composite \
    ${3:+-draw "$3"} "$2"
}

if ((tiers == 0)); then
  compose "$frame" "out/$id.png"
else
  # A gold rim for the top tier: the rim's own shading, recoloured through a gold ramp.
  magick $frame -alpha off -colorspace Gray -level 10%,80% \
    \( -size 1x256 gradient:'#A8701C'-'#FFE9A0' \) -clut \
    \( -size 1024x1024 xc:white -fill black -draw "circle 512,512 512,76" -blur 0x1.5 -alpha off \) \
    -compose CopyOpacity -composite $frame +swap -compose Over -composite \
    \( $frame -alpha extract \) -compose CopyOpacity -composite "$tmp/frame-gold.png"
  for ((k = 1; k <= tiers; k++)); do
    f=$frame
    if ((k == tiers)); then f=$tmp/frame-gold.png; fi
    compose "$f" "out/$id-t$k.png" "$(ring $tiers $k)"
  done
  cp "out/$id-t1.png" "out/$id.png"
fi

# 4. Exports: 512 px for the app (256 pt @2x), flattened 1024 px for Game Center (it masks a
#    circle the size of the image), and a preview of the locked state the app draws at run time
#    (visible badges only).
names=("$id")
for ((k = 1; k <= tiers; k++)); do names+=("$id-t$k"); done
for n in "${names[@]}"; do
  magick "out/$n.png" -resize 512x512 "out/$n@512.png"
  magick "out/$n.png" -background '#4B3FE0' -flatten -alpha off "out/gc/$n.png"
done
# Hidden badges show nothing until earned, so they get no locked preview.
if [ "$(echo "$b" | jq -r '.hidden // false')" != true ]; then
  magick "out/$id.png" -modulate 100,0 -channel A -evaluate multiply 0.45 +channel "out/$id-locked.png"
fi
echo "made out/$id.png ($tiers tiers)"
