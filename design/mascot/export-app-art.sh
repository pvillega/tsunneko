#!/bin/sh
# Writes a guide's app image sets from its design files (docs/mascot-packs.md):
#   siblings/<id>.png             -> <id>-idle.imageset
#   expressions/<id>-<mood>.png   -> <id>-<mood>.imageset, for the six moods
# Images are fitted inside 512 px (@2x of the 256 pt cell), and pixels under 6% opacity are made
# fully transparent so they don't catch clicks. Needs ImageMagick 7.
set -eu
id=${1:?usage: export-app-art.sh <id>}
here=$(cd "$(dirname "$0")" && pwd)
catalog="$here/../../App/TaskPriority/Assets.xcassets"

export_one() { # source name
  set_dir="$catalog/$2.imageset"
  mkdir -p "$set_dir"
  magick "$1" -resize '512x512>' -channel A -fx 'u<0.06?0:u' +channel -strip "$set_dir/$2.png"
  cat >"$set_dir/Contents.json" <<EOF
{
  "images" : [
    { "filename" : "$2.png", "idiom" : "universal", "scale" : "2x" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
EOF
}

export_one "$here/siblings/$id.png" "$id-idle"
for mood in smug pleased annoyed worried sleepy proud; do
  export_one "$here/expressions/$id-$mood.png" "$id-$mood"
done
