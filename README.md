# GitHub Backup

Schedule GitHub repository, wiki, LFS, and metadata backups in Docker. The supported resources and exclusions are in the [coverage policy](gh_backup/coverage_policy.json).

## Set up

Create a classic PAT with `repo`, `read:org`, and `gist`. Authorize it for organizations that require SSO. [GitHub token setup](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens#creating-a-personal-access-token-classic)

Copy [the environment example](.env.example) to `.env`. Set `GITHUB_TOKEN` there or mount a token file read-only and set `GITHUB_TOKEN_FILE` to its container path. For example, add this service override.

```yaml
services:
  gh-backup:
    environment:
      GITHUB_TOKEN_FILE: /run/secrets/github-token
    volumes:
      - ./secrets/github-token:/run/secrets/github-token:ro
```

The token's account is included automatically. Set `GITHUB_ORGS` to a comma-separated list when you also need organization backups.

For a host bind mount at `BACKUP_DATA_DIR`, give UID/GID `10001` write access and keep the directory private.

```bash
docker compose up -d --build
docker compose run --rm gh-backup backup-now
docker compose run --rm gh-backup validate
```

Use `status --json` to inspect an attempt and `health` for monitoring. For monitoring commands, offsite setup and restore, see the [operations runbook](docs/operations.md).

## Development

Run `bash scripts/check.sh` with Bash. Use Git Bash on Windows.
