#!/usr/bin/env python3
"""Skip iOS & tvOS nightly builds when HEAD already has a completed gate verdict."""

import json
import os
from pathlib import Path
import re
import subprocess
import sys

WORKFLOW_FILE = "ios-nightly.yml"
WORKFLOW_PATH = f".github/workflows/{WORKFLOW_FILE}"
TARGET_JOB_NAME = "ios-nightly"
COMPLETED_CONCLUSIONS = frozenset({"success", "failure"})


def has_gate_verdict(job: dict) -> bool:
    if job.get("conclusion") == "success":
        return True
    if job.get("conclusion") != "failure":
        return False
    completed = {
        step["name"]: step.get("conclusion")
        for step in job.get("steps") or []
        if step.get("status") == "completed"
    }
    return (
        completed.get("Run nightly Xcode gate") == "failure"
        and completed.get("Confirm host alive on failure") == "success"
    )


def gh_api_pages(endpoint: str, *args: str) -> list[dict]:
    cmd = [
        "gh",
        "api",
        "--hostname",
        "github.com",
        "--method",
        "GET",
        "--paginate",
        "--slurp",
        endpoint,
        "-F",
        "per_page=100",
        *args,
    ]
    result = subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        env={**os.environ, "GH_PROMPT_DISABLED": "1"},
        timeout=30,
        check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(f"gh api {endpoint} failed (exit {result.returncode}): {result.stderr.strip()}")
    pages = json.loads(result.stdout)
    if not isinstance(pages, list) or not pages or not all(isinstance(p, dict) for p in pages):
        raise RuntimeError(f"unexpected gh api response for {endpoint}")
    return pages


def find_completed_nightly_run(
    repo: str,
    sha: str,
    branch: str,
    current_run_id: int | None,
) -> tuple[str, str] | None:
    run_pages = gh_api_pages(
        f"repos/{repo}/actions/workflows/{WORKFLOW_FILE}/runs",
        "-f",
        f"head_sha={sha}",
        "-f",
        "status=completed",
    )
    runs = [run for page in run_pages for run in page.get("workflow_runs", [])]
    if len(runs) != run_pages[0].get("total_count"):
        raise RuntimeError(
            f"incomplete workflow run listing for {sha}: got {len(runs)}, expected {run_pages[0].get('total_count')}"
        )

    for run in runs:
        if current_run_id is not None and run.get("id") == current_run_id:
            continue
        if (
            run.get("head_sha") != sha
            or run.get("head_branch") != branch
            or run.get("path") != WORKFLOW_PATH
            or run.get("status") != "completed"
            or run.get("conclusion") not in COMPLETED_CONCLUSIONS
            or (run.get("head_repository") or {}).get("full_name") != repo
        ):
            continue

        run_id = run["id"]
        attempt = run["run_attempt"]
        job_pages = gh_api_pages(f"repos/{repo}/actions/runs/{run_id}/attempts/{attempt}/jobs")
        jobs = [job for page in job_pages for job in page.get("jobs", [])]
        if len(jobs) != job_pages[0].get("total_count"):
            raise RuntimeError(
                f"incomplete job listing for run {run_id} attempt {attempt}: "
                f"got {len(jobs)}, expected {job_pages[0].get('total_count')}"
            )

        for job in jobs:
            if (
                job.get("name") == TARGET_JOB_NAME
                and job.get("status") == "completed"
                and has_gate_verdict(job)
            ):
                return job["conclusion"], run.get("html_url", f"run {run_id}")

    return None


def write_output(should_run: bool, reason: str) -> None:
    value = "true" if should_run else "false"
    output_path = os.environ.get("GITHUB_OUTPUT")
    if output_path:
        with Path(output_path).open("a", encoding="utf-8") as fh:
            fh.write(f"run={value}\n")
    else:
        print(f"run={value}")

    print(reason)

    summary_path = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary_path:
        with Path(summary_path).open("a", encoding="utf-8") as fh:
            fh.write(f"{reason}\n")


def main() -> int:
    repo = os.environ.get("GITHUB_REPOSITORY", "").strip()
    sha = os.environ.get("GITHUB_SHA", "").strip()
    event_name = os.environ.get("GITHUB_EVENT_NAME", "").strip()
    branch = os.environ.get("GITHUB_REF_NAME", "main").strip() or "main"
    force = os.environ.get("FORCE", "").strip().lower() == "true"
    run_id_raw = os.environ.get("GITHUB_RUN_ID", "").strip()
    current_run_id = int(run_id_raw) if run_id_raw else None

    if not re.fullmatch(r"[^/\s]+/[^/\s]+", repo):
        raise RuntimeError(f"invalid GITHUB_REPOSITORY: {repo!r}")
    if not re.fullmatch(r"[0-9a-f]{40}", sha):
        raise RuntimeError(f"invalid GITHUB_SHA: {sha!r}")

    if event_name == "workflow_dispatch" and force:
        write_output(True, f"Running: forced via workflow_dispatch for {branch}@{sha[:7]}.")
        return 0

    existing = find_completed_nightly_run(repo, sha, branch, current_run_id)
    if existing is not None:
        conclusion, url = existing
        write_output(
            False,
            f"Skipping: {TARGET_JOB_NAME} already completed ({conclusion}) for {branch}@{sha[:7]} ({url}).",
        )
        return 0

    write_output(True, f"Running: no completed {TARGET_JOB_NAME} job found for {branch}@{sha[:7]}.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        print(f"::error::nightly-plan: {exc}", file=sys.stderr)
        sys.exit(1)
