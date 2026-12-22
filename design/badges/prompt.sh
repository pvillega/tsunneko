#!/usr/bin/env bash
# Prints the painter prompt for one badge from badges.json and prompt-template.txt,
# so every badge's prompt comes from the same template. Usage: prompt.sh <id>
# For a badge with a mascot, pass that mascot's reference image first (README, step 2).
# jq fills the template, so characters such as & in a subject stay literal.
source "$(dirname "$0")/lib.sh"
[ $# -eq 1 ] || die "usage: prompt.sh <id>"
b=$(badge "$1")
accent_hex "$(echo "$b" | jq -r .group)" >/dev/null
m=$(echo "$b" | jq -r '.mascot // empty')
if [ -n "$m" ]; then
  jq -e --arg m "$m" '.mascots[$m].description' badges.json >/dev/null ||
    die "unknown mascot '$m': add it to mascots in badges.json"
fi
jq -r --rawfile t prompt-template.txt --argjson b "$b" '
  . as $d
  | (if $b.mascot
     then ($d.mascots[$b.mascot].name // "the \($b.mascot)") as $n
       | "\($n[:1] | ascii_upcase)\($n[1:]) is the mascot from the first reference image, identical design: \($d.mascots[$b.mascot].description). "
     else "" end) as $mascot
  | $t | rtrimstr("\n")
  | gsub("\\{subject\\}"; $b.subject)
  | gsub("\\{accent\\}"; $d.accents[$b.group])
  | gsub("\\{mascot\\}"; $mascot)
' badges.json
