# Shared by the badge scripts: badges.json lookups that fail loudly, and the one art clean-up
# that both check-badge.sh and make-badge.sh use, so they measure and build the same pixels.
# Written for bash 3.2 (macOS) as well as bash 5.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

die() { echo "$*" >&2; exit 1; }

# badge <id>: the badge's JSON object.
badge() {
  jq -e --arg id "$1" '.badges[] | select(.id == $id)' badges.json ||
    die "no badge '$1' in badges.json"
}

# accent_hex <group>: the group's accent colour as #RRGGBB.
accent_hex() {
  local a
  a=$(jq -er --arg g "$1" '.accents[$g]' badges.json) || die "no accent for group '$1' in badges.json"
  [[ $a =~ (#[0-9A-Fa-f]{6}) ]] || die "accent for group '$1' has no #RRGGBB colour: $a"
  echo "${BASH_REMATCH[1]}"
}

# tier_count <badge json>
tier_count() { echo "$1" | jq '.tiers // [] | length'; }

# art_path <badge json>: art/<id>.png, or the art of the badge named in "art".
art_path() { echo "art/$(echo "$1" | jq -r '.art // .id').png"; }

# clean_art <in.png> <out.png>: drop the stray semi-transparent specks image models leave
# around the subject (any opaque island under 2000 px) and trim to the subject.
clean_art() {
  [ -f "$1" ] || die "no art file $1"
  local keep
  keep=$(mktemp -t badge-keep.XXXXXX)
  magick "$1" -alpha extract -threshold 40% -define connected-components:area-threshold=2000 \
    -define connected-components:mean-color=true -connected-components 8 -blur 0x1 "png:$keep"
  magick "$1" \( "$1" -alpha extract "png:$keep" -compose Multiply -composite \) \
    -alpha off -compose CopyOpacity -composite -trim +repage "$2"
  rm -f "$keep"
}
