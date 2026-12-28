# Companion skill list

`<core>` is the folder that holds this `procedures/` folder. How to propose and install: `skills.md`, next to this file.

Known findings were read on 2026-12-27.

| Skill | For | Kind of project | Source | Needs, side effects | Known finding |
|---|---|---|---|---|---|
| superpowers | planning, tests, debugging; first row of a code project | code | `obra/superpowers` | a plugin with `claude` (downloaded into the user's plugin folder, switched off in other projects), plain skills with the others | Snyk Critical: rules about working without asking; its brainstorming page loads an image from the maker's server |
| graphify | map of a larger code base | code | `Graphify-Labs/graphify` | the program (Python, `uv`) on the machine, costs no tokens there; with `claude` it writes `CLAUDE.md`, `.claude/CLAUDE.md` and hooks in `.claude/settings.json`; git does not ignore its folder | not measured |
| impeccable | UI design and polish | code, design | `pbakaus/impeccable` | Node; its program (24 MB) is fetched into `~/.impeccable` at its first use; offers a design hook; writes `.impeccable/`, `PRODUCT.md`, `DESIGN.md` | Socket Critical: a screenshot library that can load remote files; Snyk Medium |
| ui-ux-pro-max | design system: styles, palettes, fonts | code, design | `nextlevelbuilder/ui-ux-pro-max-skill` | Python, Node; not stated for `cursor` | none above Low |
| emil-design-eng | motion in the UI | code, design | `emilkowalski/skills` | none stated | Medium |
| choreograph | motion in the UI | code, design | `emilkowalski/skills` | none stated | none above Low |
| improve-animations | motion in the UI | code, design | `emilkowalski/skills` | none stated | none above Low |
| jury | looks at a finished screen and scores it | code, design | `juliobsz/skills` | Node, Playwright; downloads a browser | Medium |
| oil-motion | scroll- or pointer-driven animation from footage | code, design | `oil-oil/oil-motion` | Python, ffmpeg; its own video generation is paid | Snyk Critical: advertising links in its README |
| security-and-hardening | server side | code | `addyosmani/agent-skills` | none stated | Medium |
| api-and-interface-design | public API | code | `addyosmani/agent-skills` | none stated | none above Low |
| llm-council | a hard decision, several vendors' models | code, design, content | your own copy | an OpenRouter key; show this row only when the user names the folder of their own copy, or a user-level copy exists | not measured |

## Commands

`<agents>` is one name per tool the project uses, after one `-a`: `claude` → `claude-code`, `codex` → `codex`,
`antigravity` → `antigravity`, `copilot` → `github-copilot`, `cursor` → `grok`. With `claude` among the tools,
`claude-code` must be there.

- A row with a source (`<names>`: the skills of that source, by their row names):
  `npx -y skills add <source> --skill <names> -a <agents> --gitignore -y --no-telemetry`
- superpowers with `claude`, for this project only:
  `claude plugin install superpowers@claude-plugins-official --scope local` (`--scope project` only after a yes to
  Team, as it writes the shared settings file). First, if `claude plugin marketplace list` lacks
  `claude-plugins-official`: `claude plugin marketplace add anthropics/claude-plugins-official`; it writes the user
  settings (it enables no skill), so it has a yes of its own. Refused: leave superpowers out and say so.
- superpowers with the other tools, only these five; here `claude-code` is left out of `<agents>`, the one exception
  to the sentence above:
  `npx -y skills add obra/superpowers --skill brainstorming writing-plans systematic-debugging verification-before-completion test-driven-development -a <agents> --gitignore -y --no-telemetry`
- graphify (from its documentation, not tried): `graphify install --project` with `claude`,
  `graphify install --project --platform agents` for the other tools. The program first, if it is missing:
  `uv tool install graphifyy`, on the machine, with a yes of its own.
- llm-council: from your own copy, copied by hand as "Install" of `skills.md` says.
