# gh-backup

## Verification

- After Python or shell changes, run the shared local and CI gate `bash scripts/check.sh`. Use Git Bash on Windows.
- For Docker or Compose changes, also run `docker compose config --quiet` and container validation. Report when no Docker daemon is available.

## Recovery invariants

- Run all fallible work after ID assignment inside the Python orchestration so the Run Manifest reaches exactly one terminal state (`verified`, `failed`, or `degraded`).
- Keep container and process glue in shell. Own state transitions, target normalization, verification, and publication in `gh_backup`. Test them through the backup-run interface.
- A failed run may update `last-run` and must preserve `last-success`. Keep secrets out of error evidence and persisted logs.
- For changes to Recovery Point or publication semantics, read `CONTEXT.md` and the relevant ADR first. Add a regression test for the intended transition.
