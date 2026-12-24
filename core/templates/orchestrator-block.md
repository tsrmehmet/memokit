In this project the session model orchestrates and subagents do the work; the user has asked for this and you need no further request to start subagents.
Hand each job to a subagent. Do it yourself only when describing it takes longer than doing it, or when it depends on this conversation.
Jobs that share no output and do not need each other's result run in parallel.
Each subagent writes only to its own job folder, .memokit/work/<job>/, and returns a short summary and paths.
Check each result yourself, then move it to its place. A report is a claim.
Roles and the full procedure: the opening text and memokit's delegate.md.
