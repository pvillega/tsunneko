#!/usr/bin/env bash
# Checks a painted art file against the badge rules that a script can measure. The rest
# (no faces on objects, on-model mascots, reads at 32 pt) is the contact sheet's job.
# It measures the art after the same speck clean-up make-badge.sh does, and only its painted
# pixels, never the transparent padding. Limits come from the approved arts in art/ and
# reference/seed-gift.png; widen them only together with this comment.
# Usage: check-badge.sh <id> [art.png]   Exit 1 when any rule fails.
source "$(dirname "$0")/lib.sh"
[ $# -ge 1 ] || die "usage: check-badge.sh <id> [art.png]"
b=$(badge "$1")
art=${2:-$(art_path "$b")}
accent=$(accent_hex "$(echo "$b" | jq -r .group)")
mascot=$(echo "$b" | jq -r '.mascot // empty')
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail=0
rule() { # rule <ok 0|1> <message>
  if [ "$1" = 1 ]; then echo "  ok    $2"; else echo "  FAIL  $2"; fail=1; fi
}
frac() { awk -v n="$1" -v d="$2" 'BEGIN { printf "%.3f", (d > 0 ? n / d : 0) }'; }
pct() { awk -v x="$1" 'BEGIN { printf "%.0f%%", x * 100 }'; }
hue() { magick xc:"$1" -colorspace HCL -format "%[fx:r]" info:; }
near() { # fx test: is the pixel's hue within 0.06 of any of these hues (wrapping at red)
  local t="0" h
  for h in "$@"; do t="$t || min(abs(r - $h), 1 - abs(r - $h)) <= 0.06"; done
  echo "($t)"
}
count() { # count <fx condition>: share of the 96 px art's pixels where it holds
  magick "$tmp/hcl.miff" -fx "($1) ? 1 : 0" -channel R -separate -format "%[fx:mean]" info:
}
echo "$1 ($art)"

# Transparent background: the four corners are empty (on the raw file, before clean-up).
[ -f "$art" ] || die "no art file $art"
corners=$(magick "$art" -alpha extract -format "%[fx:max(max(p{2,2},p{w-3,2}),max(p{2,h-3},p{w-3,h-3}))]" info:)
rule "$(awk -v c=$corners 'BEGIN { print (c < 0.05) }')" "transparent background (corner alpha $corners)"

clean_art "$art" "$tmp/art.png"
magick "$tmp/art.png" -resize 96x96 -colorspace HCL "$tmp/hcl.miff"

# Shape: a compact subject fills the round coin; a long thin one ends up tiny.
read -r w h < <(magick "$tmp/art.png" -alpha extract -threshold 40% -trim -format "%w %h\n" info:)
ratio=$(awk -v w=$w -v h=$h 'BEGIN { printf "%.2f", w / h }')
rule "$(awk -v r=$ratio 'BEGIN { print (r >= 0.6 && r <= 1.7) }')" "compact shape (width/height $ratio, want 0.6 to 1.7)"

# Coverage: once fitted into the 640 px box, the art covers 20% to 60% of the glass disc.
cover=$(magick "$tmp/art.png" -alpha extract -threshold 40% -resize 640x640 \
  -format "%[fx:mean * w * h / (3.14159 * 434 * 434)]" info:)
rule "$(awk -v c=$cover 'BEGIN { print (c >= 0.20 && c <= 0.60) }')" \
  "fills the coin ($(pct $cover) of the disc, want 20% to 60%)"

# Palette. "Coloured" pixels are opaque and not grey or lavender white. Among them:
#   indigo-violet must dominate (approved arts 83 to 96%), not counting the mascot's own colours,
#   the group accent stays a detail (approved 4 to 14%), not counting pixels that match the
#   mascot's own colours: a brown, orange or yellow guide would otherwise read as all accent, so
#   for those guides the contact sheet judges the accent,
#   and almost nothing falls outside indigo-violet, the accent and the mascot colours (approved 0 to 3%).
ah=$(hue "$accent")
mh=""
if [ -n "$mascot" ]; then
  for c in $(jq -r --arg m "$mascot" '.mascots[$m].colours[]' badges.json); do mh="$mh $(hue "$c")"; done
fi
coloured="a > 0.5 && g > 0.15"
base="r >= 0.62 && r <= 0.84"
m_near=$(near $mh)
n_col=$(count "$coloured")
n_own=$(count "$coloured && !($base) && $m_near")
n_base=$(count "$coloured && $base")
n_acc=$(count "$coloured && !($base) && $(near $ah) && !$m_near")
n_off=$(count "$coloured && !($base || $(near $ah $mh))")
s_base=$(frac $n_base "$(awk -v c=$n_col -v o=$n_own 'BEGIN { print c - o }')")
s_acc=$(frac $n_acc $n_col)
s_off=$(frac $n_off $n_col)
rule "$(awk -v c=$n_col 'BEGIN { print (c > 0.01) }')" "has colour ($(pct $n_col) of pixels coloured)"
rule "$(awk -v s=$s_base 'BEGIN { print (s >= 0.60) }')" \
  "mostly indigo-violet ($(pct $s_base) of coloured pixels${mascot:+, not counting $mascot colours}, want at least 60%)"
rule "$(awk -v s=$s_acc 'BEGIN { print (s <= 0.25) }')" \
  "accent is a detail ($(pct $s_acc) of coloured pixels are $accent, want at most 25%)"
rule "$(awk -v s=$s_off 'BEGIN { print (s <= 0.05) }')" \
  "on palette ($(pct $s_off) of coloured pixels off palette, want at most 5%; accent $accent${mascot:+, $mascot colours})"

# Lightness of the painted pixels only, weighted by alpha (approved arts 0.58 to 0.72).
la=$(magick "$tmp/hcl.miff" -fx "b * a" -channel R -separate -format "%[fx:mean]" info:)
al=$(magick "$tmp/hcl.miff" -alpha extract -format "%[fx:mean]" info:)
l=$(frac $la $al)
rule "$(awk -v l=$l 'BEGIN { print (l >= 0.50 && l <= 0.80) }')" "pastel lightness (mean $l, want 0.50 to 0.80)"

exit $fail
