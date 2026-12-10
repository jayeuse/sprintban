## Project agent runtime

This project keeps local agent evidence in `.agent-runtime/`. It is gitignored and never committed.

1. Read `.agent-runtime/PROTOCOL.md` before substantial work, and `.agent-runtime/INDEX.md` to find the active run.
2. The parent session owns the run record, `INDEX.md`, `STATUS.md`, and `HANDOFF.md`. A role owns only its own logbook and returns its output contract.
3. Resume from `.agent-runtime/INDEX.md`, the active run's `STATUS.md`, and the five-line **Resume here** block in its `RUN.md`. Compare the checkpoint with the real branch, HEAD, tree, and changed paths before you continue.
4. Record a check only when it ran. `NOT RUN` is a missing check, not a pass.
5. No secret, credential, personal data, raw environment output, product code, or copied repository in `.agent-runtime/`.

## UI work: read both design skills first

For any work on the UI, read both files before you plan, design, edit, or review:

1. `.agents/skills/ui-ux-pro-max/SKILL.md`
2. `.agents/skills/impeccable/SKILL.md`

A delegate brief for UI work names both paths. If a file is missing, stop and report it.

| Skill | Decides | Source |
|---|---|---|
| `ui-ux-pro-max` (takes precedence) | Everything about UI/UX: layout, where each button goes, order and grouping, flow, interaction, states, accessibility, and how at ease a user feels with the system | `github.com/nextlevelbuilder/ui-ux-pro-max-skill` at `7a2be25` |
| `impeccable` | Visual design only: how the UI looks, which color fits a component, type, spacing, polish, and how easy the design is to take in | `github.com/pbakaus/impeccable` at `4cab92d` |

When the two disagree, `ui-ux-pro-max` wins. This also applies to the layout and UX advice inside `impeccable`.

- Correct: `ui-ux-pro-max` puts the main action in the column header; `impeccable` then picks its color and weight.
- Wrong: `impeccable` moves the button for visual balance, against the `ui-ux-pro-max` placement.

The skills live in `.agents/skills/`, with links in `.claude/skills/`. Both folders are gitignored, so a new clone does not have them. Keep Impeccable telemetry off (`.impeccable/config.json`).
