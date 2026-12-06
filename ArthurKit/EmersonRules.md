# Emerson's rules, copied

The files in `Sources/ArthurKit/Emerson/` are Emerson's own, copied byte for byte
by `scripts/sync-emerson-rules.sh`. Do not edit them here. To change a rule, change
it in Emerson, then run the script again.

- Copied from: `~/Projects/emerson/Sources` at commit 845ae28
- Files: Tasks.swift, Days.swift, Library.swift, Locked.swift, Attachments.swift, Moving.swift, Media.swift, Changes.swift
- They are `internal`. The App and Bar targets reach them only through the public
  `EmersonNotes` wrapper in `Sources/ArthurKit/EmersonNotes.swift`.
- Check for drift: `sh scripts/sync-emerson-rules.sh --check`
