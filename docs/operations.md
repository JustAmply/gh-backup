# Operations Runbook

## Monitoring and incidents

```bash
docker compose run --rm gh-backup status --json
docker compose run --rm gh-backup health
```

Preserve `state/last-run.json`, its referenced log, and the latest verified recovery point when investigating a failure. The run log contains backup-stage diagnostics. Use container logs for external tools' output. Run `validate` after changing credentials or storage. Confirm Restic is idle before clearing a lock, and investigate repeated integrity failures as a recovery incident.

An HTTP 404 from a repository's `security-advisories` endpoint followed by a skip message means that advisories were unavailable to the backup credential. The metadata export continues. If that repository should have recoverable advisories, check access to the endpoint with the backup credential.

## Encrypted offsite storage

Keep a separate copy outside the active backup volume. Initialize the selected Restic repository before setting `RESTIC_REPOSITORY` and mounting `RESTIC_PASSWORD_FILE` read-only.

```bash
docker run --rm \
  -e RESTIC_REPOSITORY=/repository \
  -e RESTIC_PASSWORD_FILE=/run/secrets/restic-password \
  -v /offsite/repository:/repository \
  -v ./secrets/restic-password:/run/secrets/restic-password:ro \
  --entrypoint restic ghcr.io/justamply/gh-backup:latest init
```

Automatic retention needs delete access. Use separately managed retention for an append-only repository. Keep repository credentials outside the backup data and restrict access to the copies, which may contain private repositories and metadata.

## Rehearse a restore

An older success marker cannot roll back files updated in the active volume. To recover a previous snapshot, use the configured Restic environment and restore into a fresh directory.

```bash
snapshot_id="$(python3 -c 'import json; print(json.load(open("/data/state/last-success.json"))["run_stages"]["offsite"]["evidence"]["snapshot_id"])')"
restored_data="$(mktemp -d)"
restic restore "${snapshot_id}" --target "${restored_data}"
```

If local state is unavailable, use `restic snapshots --tag gh-backup` and confirm the candidate's `run:<run-id>` tag. Select a repository mirror from the restored data and push it to a disposable local bare repository. Compare the restored refs and object IDs before using a live destination.

Repository and wiki history and available LFS objects can be recovered to a compatible destination. Exported GitHub records and attachments are an archive. Plan for four hours to recover one prepared repository and 24 hours to make a full-account copy accessible. Rehearse against your actual storage and network before relying on those objectives.
