#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GITHUB_BACKUP_VERSION="$(sed -n 's/^github-backup==//p' "${ROOT_DIR}/requirements/requirements.txt")"
export GITHUB_BACKUP_VERSION
TMP_DIR="$(mktemp -d)"
TEST_BIN_DIR="${TMP_DIR}/bin"
TEST_LOG_DIR="${TMP_DIR}/logs"
TEST_DATA_DIR="${TMP_DIR}/data"

cleanup() {
  rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

fail() {
  printf 'TEST FAILED: %s\n' "$*" >&2
  exit 1
}

assert_contains() {
  local file="$1"
  local expected="$2"
  grep -F -- "${expected}" "${file}" >/dev/null || fail "Expected '${expected}' in ${file}"
}

assert_not_contains() {
  local file="$1"
  local unexpected="$2"
  if grep -F -- "${unexpected}" "${file}" >/dev/null; then
    fail "Did not expect '${unexpected}' in ${file}"
  fi
}

assert_file_exists() {
  local file="$1"
  [[ -f "${file}" ]] || fail "Expected file to exist: ${file}"
}

reset_logs() {
  rm -rf "${TEST_LOG_DIR}" "${TEST_DATA_DIR}" "${TMP_DIR}/home"
  mkdir -p "${TEST_LOG_DIR}" "${TEST_DATA_DIR}" "${TEST_BIN_DIR}" "${TMP_DIR}/home"
}

write_stubs() {
  cat > "${TEST_BIN_DIR}/git" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
args=("$@")
if [[ "${args[0]:-}" == "-C" ]] && command -v cygpath >/dev/null 2>&1; then
  args[1]="$(cygpath -u "${args[1]}")"
  set -- "${args[@]}"
fi
printf '%s\n' "$*" >> "${TEST_LOG_DIR}/git.log"

if [[ "$1" == "--version" ]]; then
  printf '%s\n' "git version 2.47.3"
  exit 0
fi

if [[ "$1" == "config" ]]; then
  exit 0
fi

if [[ "$1" == "init" && "$2" == "--bare" ]]; then
  exit 0
fi

if [[ "$1" == "-C" ]]; then
  shift 2

  if [[ "$1" == "rev-parse" && "$2" == "--is-bare-repository" ]]; then
    echo true
    exit 0
  fi

  if [[ "$1" == "lfs" && "$2" == "fetch" ]]; then
    exit 0
  fi

  if [[ "$1" == "fsck" && "$2" == "--full" ]]; then
    exit 0
  fi

  if [[ "$1" == "for-each-ref" ]]; then
    printf '%s\n' "refs/heads/main 0123456789abcdef"
    exit 0
  fi

  if [[ "$1" == "push" && "$2" == "--mirror" ]]; then
    exit 0
  fi
fi

printf 'unexpected git args: %s\n' "$*" >&2
exit 1
EOF

  cat > "${TEST_BIN_DIR}/ghorg" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

if [[ "${1:-}" == "version" ]]; then
  printf '%s\n' "ghorg version 1.11.10"
  exit 0
fi

normalized_args=()
for arg in "$@"; do
  if [[ "${arg}" == --path=* ]] && command -v cygpath >/dev/null 2>&1; then
    normalized_args+=("--path=$(cygpath -u "${arg#--path=}")")
  else
    normalized_args+=("${arg}")
  fi
done
set -- "${normalized_args[@]}"
printf '%s\n' "$*" >> "${TEST_LOG_DIR}/ghorg.log"

scenario="${TEST_GHORG_SCENARIO:-success}"
target="${2:-}"
path=""
output_dir=""

for arg in "$@"; do
  case "${arg}" in
    --path=*)
      path="${arg#--path=}"
      ;;
    --output-dir=*)
      output_dir="${arg#--output-dir=}"
      ;;
  esac
done

case "${scenario}:${target}" in
  owner-fail:octocat|org-fail:my-org)
    printf 'simulated ghorg failure for %s\n' "${target}" >&2
    exit 1
    ;;
esac

mkdir -p "${path}/${output_dir}"

create_repo() {
  local repo_dir="$1"
  mkdir -p "${repo_dir}"
  touch "${repo_dir}/HEAD"
}

case "${target}" in
  octocat|OctoCat)
    create_repo "${path}/${output_dir}/public-repo"
    create_repo "${path}/${output_dir}/private-repo"
    create_repo "${path}/${output_dir}/public-repo.wiki"
    ;;
  my-org)
    create_repo "${path}/${output_dir}/org-seed"
    ;;
  *)
    create_repo "${path}/${output_dir}/misc-seed"
    ;;
esac
EOF

  cat > "${TEST_BIN_DIR}/github-backup" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "${1:-}" == "--version" ]]; then
  printf '%s\n' "github-backup ${GITHUB_BACKUP_VERSION}"
  exit 0
fi
if [[ "${1:-}" == "--help" ]]; then
  printf '%s\n' "--private --fork --issues --issue-comments --issue-events --pulls --pull-comments --pull-commits --pull-details --labels --milestones --releases --assets --attachments --security-advisories --gists --starred-gists --starred --watched --followers --following --organization"
  exit 0
fi
normalized_args=()
output_dir=""
for arg in "$@"; do
  if [[ "${arg}" =~ ^[A-Za-z]:\\ ]] && command -v cygpath >/dev/null 2>&1; then
    normalized_arg="$(cygpath -u "${arg}")"
  else
    normalized_arg="${arg}"
  fi
  normalized_args+=("${normalized_arg}")
done
for ((index = 0; index < ${#normalized_args[@]}; index++)); do
  if [[ "${normalized_args[index]}" == "--output-directory" ]]; then
    output_dir="${normalized_args[index + 1]}"
  fi
done
printf '%s\n' "${normalized_args[*]}" >> "${TEST_LOG_DIR}/github-backup.log"
mkdir -p "${output_dir}"
printf '%s\n' '{}' > "${output_dir}/account.json"
EOF

  cat > "${TEST_BIN_DIR}/git-lfs" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "${1:-}" == "version" ]]; then
  printf '%s\n' "git-lfs/3.6.1"
fi
exit 0
EOF

  cat > "${TEST_BIN_DIR}/restic" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "${1:-}" == "version" ]]; then
  printf '%s\n' "restic 0.18.0"
  exit 0
fi
normalized_args=()
for arg in "$@"; do
  if [[ "${arg}" =~ ^[A-Za-z]:\\ ]] && command -v cygpath >/dev/null 2>&1; then
    normalized_args+=("$(cygpath -u "${arg}")")
  else
    normalized_args+=("${arg}")
  fi
done
printf '%s\n' "${normalized_args[*]}" >> "${TEST_LOG_DIR}/restic.log"
if [[ "${1:-}" == "backup" ]]; then
  printf '%s\n' '{"message_type":"summary","snapshot_id":"restic-test-snapshot"}'
fi
EOF

  cat > "${TEST_BIN_DIR}/flock" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
exit 0
EOF

  cat > "${TEST_BIN_DIR}/supercronic" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "${1:-}" == "-test" ]]; then
  if [[ -n "${TEST_LOG_DIR:-}" ]]; then
    cp "$2" "${TEST_LOG_DIR}/validated.crontab"
  fi
  exit 0
fi
printf 'unexpected supercronic args: %s\n' "$*" >&2
exit 1
EOF

  cat > "${TEST_BIN_DIR}/sitecustomize.py" <<'EOF'
import io
import json
import os
import urllib.request

original_urlopen = urllib.request.urlopen


def test_urlopen(request, *args, **kwargs):
    if request.full_url != "https://api.github.com/user":
        return original_urlopen(request, *args, **kwargs)
    if os.environ.get("TEST_GITHUB_AUTH_FAILURE") == "true":
        raise RuntimeError(
            "simulated GitHub authentication failure: ghp_testtoken"
        )
    document = {"login": os.environ.get("TEST_GITHUB_AUTH_LOGIN", "octocat")}
    return io.BytesIO(json.dumps(document).encode("utf-8"))


urllib.request.urlopen = test_urlopen
EOF

  chmod +x \
    "${TEST_BIN_DIR}/git" \
    "${TEST_BIN_DIR}/ghorg" \
    "${TEST_BIN_DIR}/github-backup" \
    "${TEST_BIN_DIR}/git-lfs" \
    "${TEST_BIN_DIR}/restic" \
    "${TEST_BIN_DIR}/flock" \
    "${TEST_BIN_DIR}/supercronic"
}

run_backup() {
  local output_file="$1"
  local ghorg_scenario="${2:-success}"
  local orgs="${3:-my-org}"
  local owner="${4:-octocat}"
  local auth_login="${5:-${owner}}"

  env \
    PATH="${TEST_BIN_DIR}:${PATH}" \
    HOME="${TMP_DIR}/home" \
    TEST_LOG_DIR="${TEST_LOG_DIR}" \
    TEST_GHORG_SCENARIO="${ghorg_scenario}" \
    TEST_GITHUB_AUTH_LOGIN="${auth_login}" \
    TEST_GITHUB_AUTH_FAILURE="${TEST_GITHUB_AUTH_FAILURE:-}" \
    GH_BACKUP_RUN_ID="regression-${TEST_RUN_ID_SUFFIX:-a1b2c3d4}" \
    GH_BACKUP_RUNNER_PYTHON="python" \
    GH_BACKUP_COMMAND_SHELL="$(cygpath -w /usr/bin/bash 2>/dev/null || true)" \
    PYTHONPATH="${TEST_BIN_DIR}:${ROOT_DIR}" \
    GITHUB_OWNER="${owner}" \
    GITHUB_ORGS="${orgs}" \
    GITHUB_TOKEN="${TEST_GITHUB_TOKEN-ghp_testtoken}" \
    GITHUB_TOKEN_FILE="${TEST_GITHUB_TOKEN_FILE:-}" \
    BACKUP_DATA_DIR="${TEST_DATA_DIR}" \
    BACKUP_MAX_AGE_HOURS="${TEST_BACKUP_MAX_AGE_HOURS:-26}" \
    BACKUP_MIN_FREE_GB="${TEST_BACKUP_MIN_FREE_GB:-0}" \
    GHORG_INCLUDE_SUBMODULES="${TEST_INCLUDE_SUBMODULES:-true}" \
    RESTIC_REPOSITORY="${TEST_RESTIC_REPOSITORY:-}" \
    RESTIC_PASSWORD_FILE="${TEST_RESTIC_PASSWORD_FILE:-}" \
    bash "${ROOT_DIR}/scripts/run-backup.sh" >"${output_file}" 2>&1
}

run_backup_expect_success() {
  local output_file="$1"
  local ghorg_scenario="${2:-success}"
  local orgs="${3:-my-org}"
  local owner="${4:-octocat}"
  local auth_login="${5:-${owner}}"

  if ! run_backup "${output_file}" "${ghorg_scenario}" "${orgs}" "${owner}" "${auth_login}"; then
    cat "${output_file}" >&2 || true
    fail "Expected backup scenario ${ghorg_scenario}/${orgs} to pass"
  fi
}

run_backup_expect_failure() {
  local output_file="$1"
  local ghorg_scenario="${2:-success}"
  local orgs="${3:-my-org}"
  local owner="${4:-octocat}"
  local auth_login="${5:-${owner}}"

  if run_backup "${output_file}" "${ghorg_scenario}" "${orgs}" "${owner}" "${auth_login}"; then
    fail "Expected backup scenario ${ghorg_scenario}/${orgs} to fail"
  fi
}

run_validate_expect_success() {
  local output_file="${TMP_DIR}/validate-success.log"
  local owner="${1:-octocat}"

  env \
    TEST_LOG_DIR="${TEST_LOG_DIR}" \
    PATH="${TEST_BIN_DIR}:${PATH}" \
    GH_BACKUP_RUNNER_PYTHON="python" \
    GH_BACKUP_COMMAND_SHELL="$(cygpath -w /usr/bin/bash 2>/dev/null || true)" \
    PYTHONPATH="${ROOT_DIR}" \
    BACKUP_DATA_DIR="${TEST_DATA_DIR}" \
    BACKUP_MIN_FREE_GB="0" \
    GITHUB_OWNER="${owner}" \
    GITHUB_TOKEN="ghp_testtoken" \
    bash "${ROOT_DIR}/scripts/validate.sh" >"${output_file}" 2>&1 || fail "Expected validate scenario to pass"
}

run_validate_expect_failure() {
  local output_file="$1"
  local owner="$2"
  local token="$3"

  if env \
    PATH="${TEST_BIN_DIR}:${PATH}" \
    GH_BACKUP_RUNNER_PYTHON="python" \
    GH_BACKUP_COMMAND_SHELL="$(cygpath -w /usr/bin/bash 2>/dev/null || true)" \
    PYTHONPATH="${ROOT_DIR}" \
    BACKUP_DATA_DIR="${TEST_DATA_DIR}" \
    BACKUP_MIN_FREE_GB="0" \
    GITHUB_OWNER="${owner}" \
    GITHUB_TOKEN="${token}" \
    bash "${ROOT_DIR}/scripts/validate.sh" >"${output_file}" 2>&1; then
    fail "Expected validate scenario owner='${owner}' token='${token}' to fail"
  fi
}

test_scheduled_backup_preserves_the_runtime_tool_path() {
  local cron_file scheduled_path

  (
    source "${ROOT_DIR}/scripts/entrypoint.sh"
    export PATH="${TEST_BIN_DIR}:${PATH}"
    export TEST_LOG_DIR
    cron_file="$(write_crontab)"
    scheduled_path="$(sed -n 's/^PATH=//p' "${cron_file}")"
    env PATH="${scheduled_path}" bash -c 'github-backup --version' \
      > "${TMP_DIR}/scheduled-tool-version.log"
  ) || fail "Expected scheduled backup to resolve tools from the runtime PATH"

  assert_contains "${TMP_DIR}/scheduled-tool-version.log" "github-backup ${GITHUB_BACKUP_VERSION}"
}

test_failed_startup_backup_keeps_scheduler_running() {
  local output_file="${TMP_DIR}/entrypoint-startup-failure.log"
  local status

  set +e
  (
    source "${ROOT_DIR}/scripts/entrypoint.sh"
    validate_configuration() { :; }
    write_crontab() { printf '%s\n' "/tmp/test.crontab"; }
    run_backup() { return 1; }
    start_scheduler() { printf '%s\n' "scheduler started"; }
    RUN_ON_STARTUP=true main scheduler
  ) >"${output_file}" 2>&1
  status=$?
  set -e

  [[ "${status}" -eq 0 ]] || fail "Expected scheduler startup after failed startup backup"
  assert_contains "${output_file}" "Startup backup failed with exit code 1"
  assert_contains "${output_file}" "scheduler started"
}

main() {
  reset_logs
  write_stubs

  test_scheduled_backup_preserves_the_runtime_tool_path
  test_failed_startup_backup_keeps_scheduler_running

  run_validate_expect_success
  assert_contains "${TEST_LOG_DIR}/validated.crontab" "PATH=${TEST_BIN_DIR}:"
  run_validate_expect_success ""
  run_validate_expect_success "change-me"
  run_validate_expect_failure "${TMP_DIR}/validate-empty-token.log" "octocat" ""
  assert_contains "${TMP_DIR}/validate-empty-token.log" "GitHub token value is empty"

  reset_logs
  write_stubs
  run_backup_expect_success "${TMP_DIR}/success-output.log"
  assert_contains "${TEST_DATA_DIR}/state/last-success.json" "-a1b2c3d4"
  assert_contains "${TEST_LOG_DIR}/ghorg.log" "clone octocat --scm=github --clone-type=user --token="
  assert_contains "${TEST_LOG_DIR}/ghorg.log" "--path=${TEST_DATA_DIR}/mirrors --output-dir=octocat_backup --backup --clone-wiki --github-user-option=owner --include-submodules"
  assert_contains "${TEST_LOG_DIR}/ghorg.log" "clone my-org --scm=github --clone-type=org --token="
  assert_contains "${TEST_LOG_DIR}/ghorg.log" "--path=${TEST_DATA_DIR}/mirrors --output-dir=my-org_backup --backup --clone-wiki --include-submodules"
  assert_not_contains "${TEST_LOG_DIR}/ghorg.log" "ghp_testtoken"
  assert_not_contains "${TEST_LOG_DIR}/github-backup.log" "ghp_testtoken"
  assert_contains "${TEST_LOG_DIR}/git.log" "-C ${TEST_DATA_DIR}/mirrors/octocat_backup/public-repo lfs fetch --all"
  assert_contains "${TEST_LOG_DIR}/git.log" "-C ${TEST_DATA_DIR}/mirrors/octocat_backup/private-repo lfs fetch --all"
  assert_contains "${TEST_LOG_DIR}/git.log" "-C ${TEST_DATA_DIR}/mirrors/my-org_backup/org-seed lfs fetch --all"
  assert_contains "${TEST_LOG_DIR}/github-backup.log" "--output-directory ${TEST_DATA_DIR}/metadata/octocat"
  assert_contains "${TEST_LOG_DIR}/github-backup.log" "--output-directory ${TEST_DATA_DIR}/metadata/my-org"
  assert_contains "${TEST_DATA_DIR}/state/last-success.json" "\"owner\": \"octocat\""
  assert_contains "${TEST_DATA_DIR}/state/last-success.json" "\"orgs\": ["
  assert_contains "${TEST_DATA_DIR}/state/last-success.json" "\"my-org\""

  TEST_GITHUB_TOKEN="" \
    TEST_INCLUDE_SUBMODULES="perhaps" \
    TEST_BACKUP_MAX_AGE_HOURS="1e100" \
    TEST_BACKUP_MIN_FREE_GB="-1" \
    TEST_RUN_ID_SUFFIX="invalidconfig" \
    run_backup_expect_failure "${TMP_DIR}/invalid-configuration.log"
  assert_contains "${TEST_DATA_DIR}/state/last-run.json" "-invalidconfig"
  assert_contains "${TEST_DATA_DIR}/state/last-run.json" '"status": "failed"'
  assert_contains "${TEST_DATA_DIR}/state/last-run.json" "GitHub token value is empty"
  assert_contains "${TEST_DATA_DIR}/state/last-run.json" "GHORG_INCLUDE_SUBMODULES must be a boolean value"
  assert_contains "${TEST_DATA_DIR}/state/last-run.json" "BACKUP_MAX_AGE_HOURS exceeds the supported duration"
  assert_contains "${TEST_DATA_DIR}/state/last-run.json" "BACKUP_MIN_FREE_GB must not be negative"
  assert_contains "${TEST_DATA_DIR}/state/last-success.json" "-a1b2c3d4"
  assert_not_contains "${TEST_DATA_DIR}/state/last-success.json" "-invalidconfig"

  cp "${TEST_DATA_DIR}/state/last-success.json" "${TMP_DIR}/previous-success.json"
  mv "${TEST_DATA_DIR}/logs" "${TMP_DIR}/previous-logs"
  : > "${TEST_DATA_DIR}/logs"
  TEST_RUN_ID_SUFFIX="blocked-log" \
    run_backup_expect_failure "${TMP_DIR}/blocked-log.log"
  assert_contains "${TEST_DATA_DIR}/state/last-run.json" '"run_id": "regression-blocked-log"'
  assert_contains "${TEST_DATA_DIR}/state/last-run.json" '"status": "failed"'
  assert_contains "${TEST_DATA_DIR}/state/last-run.json" "Backup log cannot be created"
  cmp "${TEST_DATA_DIR}/state/runs/regression-blocked-log.json" "${TEST_DATA_DIR}/state/last-run.json"
  cmp "${TMP_DIR}/previous-success.json" "${TEST_DATA_DIR}/state/last-success.json"

  reset_logs
  write_stubs
  printf '\xff' > "${TMP_DIR}/invalid-token"
  TEST_GITHUB_TOKEN_FILE="${TMP_DIR}/invalid-token" \
    run_backup_expect_failure "${TMP_DIR}/invalid-token.log"
  assert_contains "${TEST_DATA_DIR}/state/last-run.json" '"status": "failed"'
  assert_contains "${TEST_DATA_DIR}/state/last-run.json" "GitHub token file is not readable as UTF-8"
  [[ ! -e "${TEST_DATA_DIR}/state/last-success.json" ]] || fail "An unreadable token published a recovery point"

  reset_logs
  write_stubs
  printf '%s' "restic-test-password" > "${TMP_DIR}/restic-password"
  TEST_RESTIC_REPOSITORY="${TMP_DIR}/restic-repository" \
    TEST_RESTIC_PASSWORD_FILE="${TMP_DIR}/restic-password" \
    run_backup_expect_success "${TMP_DIR}/offsite-output.log" "success" ""
  assert_contains "${TEST_LOG_DIR}/restic.log" "backup ${TEST_DATA_DIR}/mirrors ${TEST_DATA_DIR}/metadata --tag gh-backup --tag run:"
  assert_contains "${TEST_LOG_DIR}/restic.log" "check"
  assert_contains "${TEST_LOG_DIR}/restic.log" "forget --tag gh-backup --keep-daily 7 --keep-weekly 5 --keep-monthly 12 --prune"
  assert_contains "${TEST_DATA_DIR}/state/last-success.json" "\"offsite\""
  assert_contains "${TEST_DATA_DIR}/state/last-success.json" "\"snapshot_id\": \"restic-test-snapshot\""

  reset_logs
  write_stubs
  run_backup_expect_success "${TMP_DIR}/normalized-owner.log" "success" "" "octocat" "OctoCat"
  assert_contains "${TMP_DIR}/normalized-owner.log" "Normalizing GITHUB_OWNER from octocat to OctoCat"
  assert_contains "${TEST_LOG_DIR}/ghorg.log" "clone OctoCat --scm=github --clone-type=user --token="
  assert_contains "${TEST_LOG_DIR}/ghorg.log" "--path=${TEST_DATA_DIR}/mirrors --output-dir=OctoCat_backup --backup --clone-wiki --github-user-option=owner --include-submodules"
  assert_contains "${TEST_LOG_DIR}/github-backup.log" "--output-directory ${TEST_DATA_DIR}/metadata/OctoCat"
  assert_contains "${TEST_DATA_DIR}/state/last-success.json" "\"owner\": \"OctoCat\""

  reset_logs
  write_stubs
  run_backup_expect_failure "${TMP_DIR}/owner-mismatch.log" "success" "" "octocat" "someoneelse"
  assert_contains "${TMP_DIR}/owner-mismatch.log" "GITHUB_OWNER (octocat) must match the GitHub account behind GITHUB_TOKEN (someoneelse)"

  reset_logs
  write_stubs
  TEST_RUN_ID_SUFFIX="verified123" \
    run_backup_expect_success "${TMP_DIR}/before-auth-failure.log" "success" ""
  TEST_GITHUB_AUTH_FAILURE="true" TEST_RUN_ID_SUFFIX="failed456" \
    run_backup_expect_failure "${TMP_DIR}/auth-failure.log" "success" ""
  assert_file_exists "${TEST_DATA_DIR}/state/last-run.json"
  assert_contains "${TEST_DATA_DIR}/state/last-run.json" "-failed456"
  assert_contains "${TEST_DATA_DIR}/state/last-run.json" '"status": "failed"'
  assert_not_contains "${TEST_DATA_DIR}/state/last-run.json" "ghp_testtoken"
  assert_contains "${TEST_DATA_DIR}/logs/regression-failed456.log" "simulated GitHub authentication failure: ***"
  assert_not_contains "${TEST_DATA_DIR}/logs/regression-failed456.log" "ghp_testtoken"
  assert_contains "${TEST_DATA_DIR}/state/last-success.json" "-verified123"
  assert_not_contains "${TEST_DATA_DIR}/state/last-success.json" "-failed456"

  reset_logs
  write_stubs
  run_backup_expect_failure "${TMP_DIR}/owner-failure.log" "owner-fail" ""
  assert_contains "${TMP_DIR}/owner-failure.log" "ERROR: ghorg backup failed for octocat"

  reset_logs
  write_stubs
  run_backup_expect_failure "${TMP_DIR}/org-failure.log" "org-fail"
  assert_contains "${TMP_DIR}/org-failure.log" "ERROR: ghorg backup failed for my-org"
  assert_not_contains "${TMP_DIR}/org-failure.log" "ERROR: ghorg backup failed for octocat"
}

main "$@"
