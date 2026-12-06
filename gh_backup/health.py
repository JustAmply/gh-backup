"""Operational status derived from persisted backup-run evidence."""

from __future__ import annotations

import argparse
import json
import os
import sys
from collections.abc import Callable
from dataclasses import asdict, dataclass
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any, Mapping, Sequence, TextIO

from gh_backup.configuration import HealthConfig


@dataclass(frozen=True)
class HealthReport:
    status: str
    reason: str
    last_run_id: str | None
    recovery_point_run_id: str | None
    recovery_age_seconds: int | None

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def _read_json(path: Path) -> dict[str, Any] | None:
    if not path.is_file():
        return None
    with path.open(encoding="utf-8") as handle:
        document = json.load(handle)
    if not isinstance(document, dict):
        raise ValueError("recovery state root must be an object")
    return document


def _parse_timestamp(value: str) -> datetime:
    return datetime.fromisoformat(value.replace("Z", "+00:00")).astimezone(UTC)


def _incomplete_report(reason: str, last_run_id: str | None = None) -> HealthReport:
    return HealthReport(
        status="unhealthy",
        reason=reason,
        last_run_id=last_run_id,
        recovery_point_run_id=None,
        recovery_age_seconds=None,
    )


def evaluate_health(
    *, state_dir: Path, now: datetime, maximum_age: timedelta
) -> HealthReport:
    last_run_path = state_dir / "last-run.json"
    recovery_point_path = state_dir / "last-success.json"
    try:
        last_run = _read_json(last_run_path)
    except (OSError, ValueError):
        return _incomplete_report(f"recovery state is unreadable: {last_run_path.name}")

    last_run_id: str | None = None
    attempt_status: str | None = None
    if last_run is not None:
        run_id = last_run.get("run_id")
        attempt_status = last_run.get("status")
        if (
            not isinstance(run_id, str)
            or not run_id
            or not isinstance(attempt_status, str)
            or attempt_status not in {"verified", "failed", "degraded"}
        ):
            return _incomplete_report(f"recovery state is invalid: {last_run_path.name}")
        last_run_id = run_id

    try:
        recovery_point = _read_json(recovery_point_path)
    except (OSError, ValueError):
        return _incomplete_report(
            f"recovery state is unreadable: {recovery_point_path.name}", last_run_id
        )
    if recovery_point is None:
        return _incomplete_report("no verified recovery point exists", last_run_id)

    try:
        run_id = recovery_point.get("run_id")
        finished_at_value = recovery_point.get("finished_at")
        if (
            recovery_point.get("status") != "verified"
            or not isinstance(run_id, str)
            or not run_id
            or not isinstance(finished_at_value, str)
        ):
            raise ValueError("recovery point is not verified")
        recovery_point_run_id = run_id
        finished_at = _parse_timestamp(finished_at_value)
    except (KeyError, TypeError, ValueError):
        return _incomplete_report(
            f"recovery state is invalid: {recovery_point_path.name}", last_run_id
        )

    age = now.astimezone(UTC) - finished_at
    age_seconds = age.total_seconds()
    status = "unhealthy"
    if age_seconds < 0:
        reason = "latest recovery point timestamp is in the future"
    elif attempt_status == "failed":
        reason = "latest backup run failed"
    elif attempt_status == "verified" and last_run_id != recovery_point_run_id:
        reason = "latest verified run does not match the published recovery point"
    elif age > maximum_age:
        reason = "latest recovery point is stale"
    else:
        status = "healthy"
        reason = "latest recovery point is current"
    return HealthReport(
        status=status,
        reason=reason,
        last_run_id=last_run_id,
        recovery_point_run_id=recovery_point_run_id,
        recovery_age_seconds=int(age_seconds),
    )


def _write_human_report(report: HealthReport, output: TextIO) -> None:
    print(f"health: {report.status}", file=output)
    print(f"reason: {report.reason}", file=output)
    print(f"last run: {report.last_run_id or 'none'}", file=output)
    print(
        f"recovery point: {report.recovery_point_run_id or 'none'}", file=output
    )
    if report.recovery_age_seconds is not None:
        print(f"recovery age seconds: {report.recovery_age_seconds}", file=output)


def main(
    argv: Sequence[str] | None = None,
    *,
    environment: Mapping[str, str] = os.environ,
    now: Callable[[], datetime] = lambda: datetime.now(UTC),
    output: TextIO | None = None,
) -> int:
    output = output or sys.stdout
    parser = argparse.ArgumentParser(description="Inspect backup recovery health")
    parser.add_argument("command", choices=("status", "health"))
    parser.add_argument("--json", action="store_true", dest="as_json")
    arguments = parser.parse_args(argv)

    config = HealthConfig.from_environment(environment)
    report = evaluate_health(
        state_dir=config.data_dir / "state",
        now=now(),
        maximum_age=config.maximum_age,
    )
    if arguments.as_json:
        json.dump(report.to_dict(), output, sort_keys=True)
        output.write("\n")
    else:
        _write_human_report(report, output)

    if arguments.command == "status":
        return 0
    return 0 if report.status == "healthy" else 1


if __name__ == "__main__":
    sys.exit(main())
