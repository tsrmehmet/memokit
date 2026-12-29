## In Codex and Antigravity (this replaces what your agent text says where they differ)

- `WORKING-MODEL.md §N` means `WORKING-MODEL-CODE.md` of the memokit folder, which has the same section numbers; the orchestrator writes its full path into this brief.
- No hook enforces anything here: nothing stops a command, a write outside your working directory or a change to repository history. Keep your text's limits yourself.
- There is no `mk-find`: the same command is `bash "<core>/bin/memokit-find.sh" <word> …`, `<core>` being the folder of `WORKING-MODEL-CODE.md`. An agent without a shell searches the index and opens the files that fit.
- There is no `mk-clean`. Temp files go in a folder from `mktemp -d`; name it in your report, and delete only a folder you created this way.
- A command your text forbids, or one that would destroy data, is not run: put the exact command in your report for the orchestrator.
