#!/bin/sh
# Writes a guide's app image sets from its design files (docs/mascot-packs.md):
#   siblings/<id>.png             -> <id>-idle.imageset
#   expressions/<id>-<mood>.png   -> <id>-<mood>.imageset, for the six moods
# Fit the whole silhouette into a 512 px cell with a shared foot line, then scale the cell to
# 176 px: @2x of the 88 pt GuidePortrait, the only place the app draws guides. Larger images only
# grow the app. Needs ImageMagick 7.
set -eu
id=${1:?usage: export-app-art.sh <id>}
here=$(cd "$(dirname "$0")" && pwd)
catalog="$here/../../App/TaskPriority/Assets.xcassets"

export_one() { # source name
  set_dir="$catalog/$2.imageset"
  mkdir -p "$set_dir"
  magick "$1" -channel A -fx 'u<0.06?0:u' +channel -bordercolor none -border 1 -trim +repage \
    -resize 448x448 -background none -gravity south -extent 512x512+0-40 \
    -filter Lanczos -resize 176x176 -channel A -fx 'u<0.06?0:u' +channel -strip "PNG32:$set_dir/$2.png"
  cat >"$set_dir/Contents.json" <<EOF
{
  "images" : [
    { "filename" : "$2.png", "idiom" : "universal", "scale" : "2x" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
EOF
}

source_id=$id
if [ "$id" = tsunneko ]; then
  source_id=cat
  export_one "$here/reference/cat.png" "$id-idle"
else
  export_one "$here/siblings/$id.png" "$id-idle"
fi
for mood in smug pleased annoyed worried sleepy proud; do
  export_one "$here/expressions/$source_id-$mood.png" "$id-$mood"
done
