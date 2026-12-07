#!/usr/bin/env python3
"""Writes the CI fixtures: GitHub webhook payloads and GitHub API answers.

The payloads have the fields of real `workflow_job` and `workflow_run`
events (GitHub documentation: "Webhook events and payloads"). The values are
invented. Run this script again only to change the fixtures:

    python3 tests/fixtures/ci/generate.py

Two runs of the workflow "CI" in the repository fixture-org/fixture-repo:

  run 9000000001  success  branch main              job build (success)
  run 9000000002  failure  branch feature/agent-42  job build (success), job test (failure in step "Run tests")

All times are relative to BASE. The replay script moves them to the present.
"""
import json
import pathlib
from datetime import datetime, timedelta, timezone

HERE = pathlib.Path(__file__).parent
BASE = datetime(2026, 12, 1, 10, 0, 0, tzinfo=timezone.utc)
OWNER, REPO = "fixture-org", "fixture-repo"
FULL = f"{OWNER}/{REPO}"
API = f"https://api.github.com/repos/{FULL}"
WEB = f"https://github.com/{FULL}"


def t(seconds):
    return (BASE + timedelta(seconds=seconds)).strftime("%Y-%m-%dT%H:%M:%SZ")


def user(login, uid):
    return {
        "login": login, "id": uid, "node_id": f"U_{uid}", "type": "User", "site_admin": False,
        "avatar_url": f"https://avatars.githubusercontent.com/u/{uid}?v=4",
        "url": f"https://api.github.com/users/{login}", "html_url": f"https://github.com/{login}",
    }


SENDER = user("fixture-agent", 4242)
REPOSITORY = {
    "id": 700000001, "node_id": "R_fixture", "name": REPO, "full_name": FULL, "private": True,
    "owner": {**user(OWNER, 4000), "type": "Organization"},
    "html_url": WEB, "description": "Fixture repository for the observability test", "fork": False,
    "url": API, "default_branch": "main", "visibility": "private", "custom_properties": {},
    "created_at": "2026-01-10T09:00:00Z", "updated_at": "2026-11-30T09:00:00Z", "pushed_at": t(-30),
}
ORGANIZATION = {"login": OWNER, "id": 4000, "node_id": "O_fixture", "url": f"https://api.github.com/orgs/{OWNER}"}
WORKFLOW = {
    "id": 100, "node_id": "W_100", "name": "CI", "path": ".github/workflows/ci.yml", "state": "active",
    "created_at": "2026-01-10T09:00:00Z", "updated_at": "2026-06-01T09:00:00Z",
    "url": f"{API}/actions/workflows/100", "html_url": f"{WEB}/blob/main/.github/workflows/ci.yml",
    "badge_url": f"{WEB}/workflows/CI/badge.svg",
}


def step(number, name, start, end, conclusion="success"):
    return {"name": name, "status": "completed", "conclusion": conclusion, "number": number,
            "started_at": t(start), "completed_at": t(end)}


def job(job_id, run_id, name, sha, branch, created, started, completed, conclusion, steps):
    return {
        "id": job_id, "run_id": run_id, "workflow_name": "CI", "head_branch": branch,
        "run_url": f"{API}/actions/runs/{run_id}", "run_attempt": 1, "node_id": f"CR_{job_id}",
        "head_sha": sha, "url": f"{API}/actions/jobs/{job_id}", "html_url": f"{WEB}/actions/runs/{run_id}/job/{job_id}",
        "status": "completed", "conclusion": conclusion, "created_at": t(created), "started_at": t(started),
        "completed_at": t(completed), "name": name, "steps": steps,
        "check_run_url": f"{API}/check-runs/{job_id}", "labels": ["ubuntu-latest"],
        "runner_id": 21, "runner_name": "GitHub Actions 21", "runner_group_id": 2, "runner_group_name": "GitHub Actions",
    }


def run(run_id, number, sha, branch, title, created, started, updated, conclusion):
    return {
        "id": run_id, "name": "CI", "node_id": f"WFR_{run_id}", "head_branch": branch, "head_sha": sha,
        "path": ".github/workflows/ci.yml", "display_title": title, "run_number": number, "event": "push",
        "status": "completed", "conclusion": conclusion, "workflow_id": 100, "check_suite_id": run_id + 500,
        "check_suite_node_id": f"CS_{run_id}", "url": f"{API}/actions/runs/{run_id}",
        "html_url": f"{WEB}/actions/runs/{run_id}", "pull_requests": [],
        "created_at": t(created), "updated_at": t(updated), "run_started_at": t(started),
        "actor": SENDER, "triggering_actor": SENDER, "run_attempt": 1, "referenced_workflows": [],
        "jobs_url": f"{API}/actions/runs/{run_id}/jobs", "logs_url": f"{API}/actions/runs/{run_id}/logs",
        "check_suite_url": f"{API}/check-suites/{run_id + 500}", "artifacts_url": f"{API}/actions/runs/{run_id}/artifacts",
        "cancel_url": f"{API}/actions/runs/{run_id}/cancel", "rerun_url": f"{API}/actions/runs/{run_id}/rerun",
        "previous_attempt_url": None, "workflow_url": f"{API}/actions/workflows/100",
        "head_commit": {
            "id": sha, "tree_id": sha[::-1], "message": title, "timestamp": t(created - 20),
            "author": {"name": "Fixture Agent", "email": "agent@example.com"},
            "committer": {"name": "Fixture Agent", "email": "agent@example.com"},
        },
        "repository": REPOSITORY, "head_repository": REPOSITORY,
    }


SHA_OK = "a1" * 20
SHA_BAD = "b2" * 20

# Run 1: success. Starts at +0 s.
JOB_OK_BUILD = job(9100000001, 9000000001, "build", SHA_OK, "main", 2, 8, 95, "success", [
    step(1, "Set up job", 8, 10), step(2, "Check out", 10, 14), step(3, "Build", 14, 62),
    step(4, "Run tests", 62, 93), step(5, "Complete job", 93, 95)])
RUN_OK = run(9000000001, 41, SHA_OK, "main", "Add the retry to the checkout client", 0, 2, 96, "success")

# Run 2: failure. Starts at +300 s.
JOB_BAD_BUILD = job(9100000002, 9000000002, "build", SHA_BAD, "feature/agent-42", 302, 307, 371, "success", [
    step(1, "Set up job", 307, 309), step(2, "Check out", 309, 312), step(3, "Build", 312, 369),
    step(4, "Complete job", 369, 371)])
JOB_BAD_TEST = job(9100000003, 9000000002, "test", SHA_BAD, "feature/agent-42", 302, 310, 398, "failure", [
    step(1, "Set up job", 310, 312), step(2, "Check out", 312, 315), step(3, "Run tests", 315, 395, "failure"),
    step(4, "Upload coverage", 395, 395, "skipped"), step(5, "Complete job", 395, 398)])
RUN_BAD = run(9000000002, 42, SHA_BAD, "feature/agent-42", "Change the order total rounding", 300, 302, 399, "failure")


def log(lines):
    """lines: list of (seconds, text). A text of None makes a line without a timestamp."""
    out = []
    for seconds, text in lines:
        whole = int(seconds)
        frac = int(round((seconds - whole) * 1e7))
        stamp = (BASE + timedelta(seconds=whole)).strftime("%Y-%m-%dT%H:%M:%S") + f".{frac:07d}Z"
        out.append(f"{stamp} {text}")
    return "\n".join(out) + "\n"


LOG_BAD_TEST = log([
    (310.1, "Current runner version: '2.330.0'"),
    (310.4, "##[group]Runner Image"),
    (310.4, "Image: ubuntu-24.04"),
    (310.5, "##[endgroup]"),
    (311.2, "Prepare workflow directory"),
    (312.2, "##[group]Run actions/checkout@v7"),
    (312.3, "with:"),
    (312.3, "  repository: fixture-org/fixture-repo"),
    (312.4, "##[endgroup]"),
    (313.6, "Fetching the repository"),
    (314.7, "HEAD is now at b2b2b2b Change the order total rounding"),
    (315.2, "##[group]Run go test ./..."),
    (315.2, "go test ./..."),
    (315.3, "shell: /usr/bin/bash -e {0}"),
    (315.3, "##[endgroup]"),
    (341.8, "ok  \texample.com/shop/cart\t1.204s"),
    (388.5, "--- FAIL: TestOrderTotalRounding (0.01s)"),
    (388.5, "    order_test.go:57: total for 3 items at 0.335: got 1.00, want 1.01"),
    (388.6, "FAIL"),
    (388.6, "FAIL\texample.com/shop/order\t0.412s"),
    (394.1, "ok  \texample.com/shop/payment\t3.870s"),
    (394.2, "FAIL"),
    (394.4, "##[error]Process completed with exit code 1."),
    (395.6, "Post job cleanup."),
    (397.2, "Cleaning up orphan processes"),
])
LOG_BAD_BUILD = log([
    (307.1, "Current runner version: '2.330.0'"),
    (309.3, "##[group]Run actions/checkout@v7"),
    (309.4, "##[endgroup]"),
    (312.2, "##[group]Run go build ./..."),
    (312.3, "##[endgroup]"),
    (368.7, "Build completed"),
    (370.1, "Cleaning up orphan processes"),
])
LOG_OK_BUILD = log([
    (8.1, "Current runner version: '2.330.0'"),
    (10.3, "##[group]Run actions/checkout@v7"),
    (10.4, "##[endgroup]"),
    (14.2, "##[group]Run go build ./..."),
    (14.3, "##[endgroup]"),
    (61.5, "Build completed"),
    (62.2, "##[group]Run go test ./..."),
    (62.3, "##[endgroup]"),
    (92.4, "ok  \texample.com/shop/order\t0.398s"),
    (94.1, "Cleaning up orphan processes"),
])


def job_event(j):
    return {"action": "completed", "workflow_job": j, "repository": REPOSITORY, "organization": ORGANIZATION, "sender": SENDER}


def run_event(r):
    return {"action": "completed", "workflow_run": r, "workflow": WORKFLOW, "repository": REPOSITORY,
            "organization": ORGANIZATION, "sender": SENDER}


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(data if isinstance(data, str) else json.dumps(data, indent=2) + "\n")


hooks = HERE / "webhooks"
# The file name is "<order>.<event name>.<description>.json". GitHub sends the job events before the run event.
write(hooks / "01.workflow_job.success-run-job-build.json", job_event(JOB_OK_BUILD))
write(hooks / "02.workflow_run.success-run.json", run_event(RUN_OK))
write(hooks / "03.workflow_job.failed-run-job-build.json", job_event(JOB_BAD_BUILD))
write(hooks / "04.workflow_job.failed-run-job-test.json", job_event(JOB_BAD_TEST))
write(hooks / "05.workflow_run.failed-run.json", run_event(RUN_BAD))

api = HERE / "github-api" / OWNER / REPO
write(api / "runs.json", {"total_count": 2, "workflow_runs": [RUN_BAD, RUN_OK]})
write(api / "jobs-9000000001-1.json", {"total_count": 1, "jobs": [JOB_OK_BUILD]})
write(api / "jobs-9000000002-1.json", {"total_count": 2, "jobs": [JOB_BAD_BUILD, JOB_BAD_TEST]})
write(api / "logs-9100000001.txt", LOG_OK_BUILD)
write(api / "logs-9100000002.txt", LOG_BAD_BUILD)
write(api / "logs-9100000003.txt", LOG_BAD_TEST)
print("fixtures written below", HERE)
