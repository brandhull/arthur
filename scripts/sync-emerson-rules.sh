#!/bin/bash
# Copies Emerson's note-rule files into ArthurKit unchanged.
#   sh scripts/sync-emerson-rules.sh          copy them in and record where from
#   sh scripts/sync-emerson-rules.sh --check  only report differences
# Reads ~/Projects/emerson; never writes there. The copies are never edited in
# Arthur: changes to the rules are made in Emerson and copied again.
set -e
SRC="${EMERSON_SOURCES:-$HOME/Projects/emerson/Sources}"
DEST="$(cd "$(dirname "$0")/.." && pwd)/ArthurKit/Sources/ArthurKit/Emerson"
NOTE="$(cd "$(dirname "$0")/.." && pwd)/ArthurKit/EmersonRules.md"
FILES="Tasks Days Library Locked Attachments Moving Media Changes"

if [ "$1" = "--check" ]; then
  status=0
  for f in $FILES; do
    diff -q "$SRC/$f.swift" "$DEST/$f.swift" >/dev/null 2>&1 || { echo "differs: $f.swift"; status=1; }
  done
  [ $status = 0 ] && echo "ArthurKit's copies match Emerson's files."
  exit $status
fi

mkdir -p "$DEST"
for f in $FILES; do cp "$SRC/$f.swift" "$DEST/$f.swift"; done
COMMIT="$(git -C "$SRC/.." rev-parse --short HEAD 2>/dev/null || echo unknown)"
DIRTY=""
[ -n "$(git -C "$SRC/.." status --short Sources 2>/dev/null)" ] && DIRTY=" (Emerson had uncommitted changes in Sources/)"
cat > "$NOTE" <<NOTEEOF
# Emerson's rules, copied

The files in \`Sources/ArthurKit/Emerson/\` are Emerson's own, copied byte for byte
by \`scripts/sync-emerson-rules.sh\`. Do not edit them here. To change a rule, change
it in Emerson, then run the script again.

- Copied from: \`~/Projects/emerson/Sources\` at commit $COMMIT$DIRTY
- Files: $(echo $FILES | sed 's/ /.swift, /g').swift
- They are \`internal\`. The App and Bar targets reach them only through the public
  \`EmersonNotes\` wrapper in \`Sources/ArthurKit/EmersonNotes.swift\`.
- Check for drift: \`sh scripts/sync-emerson-rules.sh --check\`
NOTEEOF
echo "Copied from Emerson $COMMIT$DIRTY"
