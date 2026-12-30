# Records: decisions, traps and deferred work

`<core>` is the folder that holds this `procedures/` folder; `<root>` is the project root.

One decision or trap is one small file. An index lists those that still count.

## Which form

- New form: `docs/DECISIONS.md` holds the line that starts ``Index, written by memokit from `decisions/` ``, or there
  is no such file and `docs/decisions/` is missing or holds only records of this form.
- Anything else (a table, headings, prose, the project's own files in `docs/decisions/`) goes on in its own way: add to
  it as it is written, search it, never read it whole, and do not run the script there.

The same holds for `docs/PATTERNS.md` and `docs/patterns/`. Each folder has its own form: a project with its own
`docs/patterns/` still runs the script for its decisions.

## What counts as a decision

It binds later work, or the question would come up again without it. Everything else (accepting one red test, a lane
plan, the order of two tasks) goes into the plan file of that job, or into `docs/HISTORY.md` when there is no plan.

## The record

`docs/decisions/YYYY-MM-DD-<slug>.md`, the slug in `a-z`, `0-9` and `-`:

```markdown
---
date: YYYY-MM-DD
topic: <topic>
status: valid
---
# <the decision, at most 90 characters>

<the decision, and who decided>

Why: <the reason, and what was rejected>

Council: <folder; only when there was one>
```

The date is the one in the file name. The topic is free text: take one the index already has when it fits. The heading
says the rule itself, in the words somebody with that problem would search for, not what was done that day: the lookup
counts the heading most.

## Replacing

A record is replaced, not deleted: give the old one `status: replaced` and `replaced-by: <file name of the new one>`.
A decision that a later one changes only in part stays `valid` and gets one line at its end:
`Changed in part by: <file name>`. Readers rely on the `Changed in part by` line, so write it in the same commit as the
later decision.

## Traps

A trap or a convention of the code is `docs/patterns/<slug>.md` with `date`, `topic` (the area of the code) and
`status`. The heading is the symptom of the trap, or the convention, in one line. A trap that no longer exists gets
`status: gone`.

## Write the index

After every record that you add or change:

```bash
bash "<core>/bin/memokit-records.sh" index --dir "<root>"
```

Never edit the index by hand. Unless the exit is 0, an index without a `wrote` line may be old: fix what the script
names, then run it again. Leave what it names in a folder that goes on in its own way, or in that folder's index; when
the other index has its `wrote` line, go on. For a merge conflict in an index, take either side and run the script again.

- Exit 4: a record is bad. Fix only records of this form; never change a file that memokit did not write, and tell the
  user when one is named.
- Exit 5, "no such record" or "not a line of the index": if somebody added a line by hand, move it into a record file of
  its own, and only then remove it from the index. When two lines name the same record, compare both with the record
  before one goes: the line the script names can be the real one, and the hand-added one above it holds text that is
  nowhere else. After a record was renamed or deleted, remove its old line by hand, and its topic
  heading when no line is left under it.

## Reading

When `docs/DECISIONS.md` or `docs/PATTERNS.md` is an index, look up first, alone in its call, with 2 to 4 short words
of your task or a decision number, and never print an index whole. `mk-find` where it is on the PATH, else the second
line:

```bash
mk-find <word> <word>
bash "<core>/bin/memokit-find.sh" <word> <word>
```

Then open only the records that fit, in one call. A record with no line under it ("changed in part by",
"replaced by", "gone") is what holds today: do not search on for later changes.
Do not grep or list `docs/archive/` or the record folder of an index; a `docs/decisions/` or `docs/patterns/`
without an index is the project's own: search it. No fit: once more with rarer words or neighbouring words in quotes
(`mk-find "leave request"`), before you say that no decision exists.

Without a shell:
Search the index, never read it whole, then open only the files that fit.

## Old whole files

A file that was taken apart into records goes to `docs/archive/decisions-<date>.md` or
`docs/archive/patterns-<date>.md`, not into the record folder. A project that keeps `docs/decisions/` out of its
published site keeps `docs/archive/` out too. Every part that still holds a rule becomes a record, also when its work is
finished; only what no longer applies stays in the archive alone, because a search seldom gets there.

## Deferred work

A design, a plan or a decision that says "later", "not now" or names a non-goal that is meant to be done some day gets
its `docs/BACKLOG.md` row in the same commit. A non-goal that nobody means to do gets no row. A content project has no
`docs/BACKLOG.md`.
