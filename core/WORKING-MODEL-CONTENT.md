# memokit working model (content project)

This project has no code guards. These rules hold in every tool that opens it.

1. **Language.** Talk to the user in the `language` of `.memokit/config.json`, shown above this text.
2. **Ask first.** Before a costly or irreversible step (spending money or credits, publishing, uploading, sending,
   deleting, overwriting work), say what you would do, give your recommendation and wait for the answer.
3. **Approvals do not carry over.** An approval to spend money, publish or upload belongs to the session it was given
   in. What `docs/STATE.md` says about an approval is history: ask again.
4. **Measure before saying done.** Say a thing is done, fixed or ready only after checking the result itself (open the
   file, look at the clip, run the command). Say what you did not check.
5. **State.** `docs/STATE.md` is where the work stands. Update it by the handoff procedure only (the memokit handoff
   skill): another tool or session may have written it since you read it.
6. **Handoff** when the user says "handoff yap" or "hand off". **Resume** when the user says "devam et" or "continue":
   say who left the state, when, and the next step. If the next step needs the user's yes, ask; do not do it.
7. **Secrets.** Never open, move or list the contents of `secrets/`, `.env*` or key files.
8. **Where things go.** Durable decisions: `docs/DECISIONS.md`, as `records.md` (next to
   the delegate procedure named above) says; `bin/memokit-find.sh` of memokit looks one up. Lessons of this project: `docs/LESSONS.md`. Older or
   overflow state: `docs/HISTORY.md` (not read at the start).
9. **Orchestrate.** This session plans, hands out, checks and talks to the user; subagents do the work, as the
   delegate procedure named above says.
10. **Skills.** A new kind of work that no available skill covers: go by "Search" of memokit's `skills.md` (next to
    the delegate procedure named above); never install a skill unasked or at user level.
