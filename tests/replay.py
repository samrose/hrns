#!/usr/bin/env python3
"""Replays the CI fixtures into the local observability stack.

This proves the full path without a GitHub token or a public address:

  1. It sends the recorded `workflow_job` and `workflow_run` webhook payloads
     to the webhook endpoint of the Collector. The Collector makes traces.
  2. It starts a local copy of three GitHub API endpoints (`fake-github`) that
     serves the recorded runs, jobs and log text.
  3. It runs the real log collector one time against that local API. The log
     collector sends the log lines through the Collector to Loki.

The fixtures have fixed times. This script moves all times so that the runs
end a few minutes before now. Loki and Grafana then show them in "Last 1 hour".

Run it inside the devShell, with the services up:

    stack up
    python3 tests/replay.py            # failed runs only (the default setting)
    python3 tests/replay.py --all      # logs of all runs
    python3 tests/replay.py --new-ids  # replay as new runs (new run IDs)

A second replay without --new-ids shows that the log collector does not send
a run a second time.
"""
import argparse
import hashlib
import hmac
import json
import os
import pathlib
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import uuid
from datetime import datetime, timedelta, timezone

FIXTURES = pathlib.Path(__file__).parent / "fixtures" / "ci"
BASE = datetime(2026, 12, 1, 10, 0, 0, tzinfo=timezone.utc)  # the same value as in generate.py
LAST_EVENT = 399  # seconds after BASE of the last fixture event
REPOSITORY = "fixture-org/fixture-repo"
STAMP = re.compile(r"(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(\.\d+)?Z")
FIXTURE_ID = re.compile(r"\b(9[01]000000\d\d)\b")


def stack_env():
    """The addresses of the services, from `stack env`."""
    out = subprocess.run(["stack", "env"], check=True, capture_output=True, text=True).stdout
    return dict(line.split("=", 1) for line in out.splitlines() if "=" in line)


def read_dotenv(root):
    """Values of the .env file (for the webhook secret). The file is optional."""
    values = {}
    path = pathlib.Path(root) / ".env"
    if path.exists():
        for line in path.read_text().splitlines():
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                key, value = line.split("=", 1)
                values[key.strip()] = value.strip().strip('"').strip("'")
    return values


def transform(text, shift, id_offset):
    """Moves every timestamp by `shift` and every fixture ID by `id_offset`."""

    def move(match):
        moved = datetime.strptime(match.group(1), "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc) + shift
        return moved.strftime("%Y-%m-%dT%H:%M:%S") + (match.group(2) or "") + "Z"

    text = STAMP.sub(move, text)
    if id_offset:
        text = FIXTURE_ID.sub(lambda m: str(int(m.group(1)) + id_offset), text)
    return text


def trace_id(run_id, attempt=1):
    """The trace ID that the GitHub receiver computes for a run attempt."""
    return hashlib.sha256(f"{run_id}{attempt}t".encode()).hexdigest()[:32]


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def post_webhook(url, event, body, secret):
    headers = {
        "Content-Type": "application/json",
        "User-Agent": "GitHub-Hookshot/fixture",
        "X-GitHub-Event": event,
        "X-GitHub-Delivery": str(uuid.uuid4()),
        "X-GitHub-Hook-ID": "1",
    }
    if secret:
        headers["X-Hub-Signature-256"] = "sha256=" + hmac.new(secret.encode(), body, hashlib.sha256).hexdigest()
    request = urllib.request.Request(url, data=body, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            return response.status
    except urllib.error.HTTPError as error:
        return error.code


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--all", action="store_true", help="collect the logs of all runs, not only failed runs")
    parser.add_argument("--new-ids", action="store_true", help="give the runs and jobs new IDs")
    parser.add_argument("--no-webhooks", action="store_true", help="do not send the webhook payloads")
    args = parser.parse_args()

    env = stack_env()
    secret = os.environ.get("GITHUB_WEBHOOK_SECRET") or read_dotenv(env["STACK_ROOT"]).get("GITHUB_WEBHOOK_SECRET", "")
    shift = datetime.now(timezone.utc).replace(microsecond=0) - timedelta(minutes=3) - (BASE + timedelta(seconds=LAST_EVENT))
    id_offset = (int(time.time()) % 900000 + 1) * 100 if args.new_ids else 0

    run_ok, run_bad = 9000000001 + id_offset, 9000000002 + id_offset
    print(f"times moved by {shift}. Runs: {run_ok} (success), {run_bad} (failure)")

    # 1. Webhooks -> Collector (GitHub receiver) -> Tempo, and span metrics -> Prometheus.
    if not args.no_webhooks:
        for path in sorted((FIXTURES / "webhooks").glob("*.json")):
            event = path.name.split(".")[1]
            body = transform(path.read_text(), shift, id_offset).encode()
            status = post_webhook(env["STACK_WEBHOOK_URL"], event, body, secret)
            print(f"webhook {path.name}: HTTP {status}")
            if status >= 300:
                sys.exit(f"the webhook endpoint {env['STACK_WEBHOOK_URL']} refused the payload")

    # 2. A local GitHub API with the moved fixtures.
    with tempfile.TemporaryDirectory(prefix="replay-") as tmp:
        api_dir = pathlib.Path(tmp) / "api"
        for path in (FIXTURES / "github-api").rglob("*"):
            if path.is_file():
                name = transform(path.name, timedelta(0), id_offset)
                target = api_dir / path.parent.relative_to(FIXTURES / "github-api") / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(transform(path.read_text(), shift, id_offset))
        port = free_port()
        fake = subprocess.Popen(["fake-github", "-dir", str(api_dir), "-listen", f"127.0.0.1:{port}"],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            for _ in range(50):
                try:
                    socket.create_connection(("127.0.0.1", port), timeout=0.2).close()
                    break
                except OSError:
                    time.sleep(0.1)

            # 3. The real log collector, one poll.
            collector_env = dict(
                os.environ,
                GITHUB_TOKEN="fixture-token",
                CILOGS_API_URL=f"http://127.0.0.1:{port}",
                CILOGS_REPOSITORIES=REPOSITORY,
                CILOGS_OTLP_ENDPOINT=env["STACK_OTLP_HTTP_URL"],
                CILOGS_STATE_DIR=env["STACK_STATE_DIR"] + "/ci-log-collector",
                CILOGS_CONCLUSIONS="all" if args.all else "failed",
                CILOGS_LOOKBACK="24h",
            )
            result = subprocess.run(["ci-log-collector", "-once"], env=collector_env)
            if result.returncode != 0:
                sys.exit("the log collector failed")
        finally:
            fake.terminate()
            fake.wait()

    summary = {
        "repository": REPOSITORY,
        "success_run": {"run_id": run_ok, "trace_id": trace_id(run_ok)},
        "failed_run": {"run_id": run_bad, "trace_id": trace_id(run_bad)},
    }
    out = pathlib.Path(env["STACK_STATE_DIR"]) / "replay-last.json"
    out.write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2))
    print(f"(also written to {out})")


if __name__ == "__main__":
    if shutil.which("stack") is None:
        sys.exit("run this inside the devShell (`nix develop`), where the `stack` command is on PATH")
    main()
