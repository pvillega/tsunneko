#!/bin/bash
B="${BLENDER:-blender}"  # Blender 4.5 LTS; set BLENDER if it is not on PATH
D=$(cd "$(dirname "$0")" && pwd)
for job in "expr 512 40" "turnaround 512 40" "lineup 640 48" "export 0 0" "idle 320 20"; do
  set -- $job
  echo "== $1 $(date +%T)"
  "$B" -b --factory-startup --python $D/mascot.py -- $1 $D/r/$1 $2 $3 2>&1 | grep -E -i "error|Traceback|Saved.*(00|_neutral|lineup)" 
done
echo "== done $(date +%T)"
