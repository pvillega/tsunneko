#!/usr/bin/env bash
# Checks badges.json as a whole: every id is the lowercase kebab-case English title without
# apostrophes ("Rascal’s Keep Pile" is rascals-keep-pile), ids are unique, every group has an
# accent, every mascot exists with its reference image, every badge has its art, thresholds
# rise, and hidden badges are one-offs. Prints the totals. Exit 1 on any problem.
# Usage: check-catalog.sh
source "$(dirname "$0")/lib.sh"
problems=$(jq -r '
  def kebab: ascii_downcase | gsub("[’'"'"']"; "") | gsub("[^a-z0-9]+"; "-") | ltrimstr("-") | rtrimstr("-");
  . as $d
  | ([.badges[].id] | group_by(.) | map(select(length > 1) | "duplicate id \(.[0])") | .[]),
    (.badges[]
     | (select(.id != (.title | kebab)) | "\(.id): id should be \(.title | kebab)"),
       (select($d.accents[.group] == null) | "\(.id): no accent for group \(.group)"),
       (select(.mascot == null or $d.mascots[.mascot] == null) | "\(.id): unknown mascot \(.mascot)"),
       (select((.tiers // [1]) as $t | ($t | length) == 0 or ([range(1; $t | length) | select($t[.] <= $t[. - 1])] | length) > 0 or ($t[0] < 1))
        | "\(.id): tiers must be positive and rising"),
       (select(.hidden and ((.tiers // []) | length) > 1) | "\(.id): hidden badges are one-offs"))
' badges.json)
for id in $(jq -r '.badges[].id' badges.json); do
  b=$(badge "$id")
  [ -f "$(art_path "$b")" ] || problems+=$'\n'"$id: no art $(art_path "$b")"
done
for m in $(jq -r '.mascots | keys[]' badges.json); do
  ref=$(jq -r --arg m "$m" '.mascots[$m].reference' badges.json)
  [ -f "../../$ref" ] || problems+=$'\n'"mascot $m: no reference $ref"
done
problems=$(echo "$problems" | sed '/^$/d')
jq -r '"\(.badges | length) badges (\([.badges[] | select(.hidden)] | length) hidden), \([.badges[] | (.tiers // [1]) | length] | add) milestones"' badges.json
if [ -n "$problems" ]; then echo "$problems" >&2; exit 1; fi
echo "catalog ok"
