#!/usr/bin/env python3
"""Publish one exact Development Completion status and reconcile uncertain delivery."""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import time

CONTEXT = "development-completion/gate"
PENDING_DESCRIPTION = "Exact-SHA Development Completion is running"
REPOSITORY = "SaschaP1980/LenovoBootSelector"
SHA = re.compile(r"[0-9a-f]{40}\Z")
DELAYS = (0, 1, 2, 4)
MAX_RESPONSE = 2_000_000


class StatusError(RuntimeError):
    """Missing or conflicting status evidence; never authorize a release."""


def status_id(row):
    value = row.get("id")
    if type(value) is not int or value <= 0:
        raise StatusError("invalid status identity")
    return value


def matching_history(rows):
    if not isinstance(rows, list) or len(rows) > 100 or any(type(r) is not dict for r in rows):
        raise StatusError("invalid bounded status history")
    matches = [r for r in rows if r.get("context") == CONTEXT]
    identities = [status_id(r) for r in matches]
    if len(set(identities)) != len(identities):
        raise StatusError("duplicate status identity")
    if not matches and len(rows) == 100:
        raise StatusError("status baseline exceeds history bound")
    return matches


def matches_payload(row, payload):
    return type(row) is dict and all(row.get(k) == v for k, v in payload.items())


def publish(read, post, state, description, target, pending_id, *, read_combined=None, sleep=time.sleep):
    """Require newest matching record and its exact predecessor; never replay POST.

    GitHub documents status history in reverse chronological order:
    https://docs.github.com/en/rest/commits/statuses#list-commit-statuses-for-a-reference
    Numeric IDs are identities, not ordering or freshness assumptions.
    """
    payload = {"context": CONTEXT, "state": state, "description": description, "target_url": target}
    before = matching_history(read())
    predecessor = status_id(before[0]) if before else None
    if state != "pending":
        if (type(pending_id) is not int or not before or predecessor != pending_id
                or not matches_payload(before[0], {"context": CONTEXT, "state": "pending",
                                                   "description": PENDING_DESCRIPTION, "target_url": target})):
            raise StatusError("exact current run pending status not confirmed")
    elif pending_id is not None:
        raise StatusError("pending publication cannot consume a pending identity")
    try:
        response = post(payload)
    except StatusError:
        response = None
    response_id = None
    if response is not None:
        if not matches_payload(response, payload):
            raise StatusError("POST returned conflicting status evidence")
        response_id = status_id(response)
        if response_id == predecessor:
            raise StatusError("POST returned existing status identity")
    for delay in DELAYS:
        sleep(delay)
        try:
            after = matching_history(read())
            if not after or not matches_payload(after[0], payload):
                continue
            current = status_id(after[0])
            if current == predecessor or (response_id is not None and current != response_id):
                continue
            if predecessor is None:
                if len(after) != 1:
                    continue
            elif len(after) < 2 or status_id(after[1]) != predecessor:
                continue
            if read_combined is not None:
                combined = matching_history(read_combined())
                if (len(combined) != 1 or status_id(combined[0]) != current
                        or not matches_payload(combined[0], payload)):
                    continue
            return current
        except StatusError:
            continue
    raise StatusError("status delivery not independently confirmed; POST not replayed")


def gh_json(args):
    try:
        result = subprocess.run(["gh", "api", *args], capture_output=True, timeout=15, check=False)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise StatusError("GitHub status transport unavailable") from exc
    if result.returncode or not 0 < len(result.stdout) <= MAX_RESPONSE:
        raise StatusError("GitHub status transport returned no valid response")
    def unique_pairs(pairs):
        value = {}
        for key, item in pairs:
            if key in value:
                raise StatusError("duplicate key in GitHub status response")
            value[key] = item
        return value
    try:
        return json.loads(result.stdout, object_pairs_hook=unique_pairs)
    except (ValueError, UnicodeError) as exc:
        raise StatusError("GitHub status response is malformed") from exc


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mode", choices=("pending", "final"), required=True)
    parser.add_argument("--pending-id", type=int)
    parser.add_argument("--result", choices=("PASS", "FAIL", "BLOCKED"))
    parser.add_argument("--main-sha", default="")
    args = parser.parse_args()
    try:
        repo = os.environ.get("GITHUB_REPOSITORY", "")
        sha = os.environ.get("GITHUB_SHA", "")
        run_id = os.environ.get("GITHUB_RUN_ID", "")
        ref = os.environ.get("GITHUB_REF_NAME", "")
        if (repo != REPOSITORY or not SHA.fullmatch(sha) or not re.fullmatch(r"[1-9][0-9]*", run_id)
                or not re.fullmatch(r"work/LBS-[1-9][0-9]*", ref)
                or os.environ.get("GITHUB_SERVER_URL") != "https://github.com"):
            raise StatusError("invalid exact Work workflow identity")
        target = f"https://github.com/{repo}/actions/runs/{run_id}"
        if args.mode == "pending":
            if args.result is not None or args.pending_id is not None:
                raise StatusError("invalid pending arguments")
            state, description = "pending", PENDING_DESCRIPTION
        else:
            if args.result is None or args.pending_id is None or args.pending_id <= 0:
                raise StatusError("final status requires result and current pending ID")
            if args.result == "PASS" and not SHA.fullmatch(args.main_sha):
                raise StatusError("PASS requires exact main SHA")
            state = "success" if args.result == "PASS" else "failure"
            description = "PASS main="+args.main_sha if state == "success" else "Development Completion "+args.result
        def read():
            return gh_json([f"repos/{repo}/commits/{sha}/statuses?per_page=100"])
        def post(payload):
            fields = [item for k,v in payload.items() for item in ("-f", f"{k}={v}")]
            return gh_json(["--method", "POST", f"repos/{repo}/statuses/{sha}", *fields])
        def read_combined():
            combined = gh_json([f"repos/{repo}/commits/{sha}/status"])
            if type(combined) is not dict or combined.get("sha") != sha:
                raise StatusError("combined status SHA mismatch")
            return combined.get("statuses")
        identity = publish(read, post, state, description, target, args.pending_id,
                           read_combined=read_combined)
        print(f"DEVELOPMENT_COMPLETION_STATUS_VERIFIED={state} id={identity}")
        if args.mode == "pending":
            with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
                output.write(f"pending_id={identity}\n")
        return 0
    except (StatusError, OSError, KeyError) as exc:
        # Never log raw API bodies or credentials.
        print("DEVELOPMENT_COMPLETION_STATUS_BLOCKED="+str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
