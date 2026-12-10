## Project agent runtime

This project keeps local agent evidence in `.agent-runtime/`. It is gitignored and never committed.

1. Read `.agent-runtime/PROTOCOL.md` before substantial work, and `.agent-runtime/INDEX.md` to find the active run.
2. The parent session owns the run record, `INDEX.md`, `STATUS.md`, and `HANDOFF.md`. A role owns only its own logbook and returns its output contract.
3. Resume from `.agent-runtime/INDEX.md`, the active run's `STATUS.md`, and the five-line **Resume here** block in its `RUN.md`. Compare the checkpoint with the real branch, HEAD, tree, and changed paths before you continue.
4. Record a check only when it ran. `NOT RUN` is a missing check, not a pass.
5. No secret, credential, personal data, raw environment output, product code, or copied repository in `.agent-runtime/`.
