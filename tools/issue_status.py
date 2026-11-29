#!/usr/bin/env python3
"""Restricted owner-command adapter for native GitHub Issue planning statuses."""
from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path

REPOSITORY = "SaschaP1980/LenovoBootSelector"
OWNER_ID = 75809108
OWNER_LOGIN = "SaschaP1980"
API = "https://api.github.com/repos/" + REPOSITORY
COMMANDS = {"/lbs-status start": ("Backlog", "In progress"),
            "/lbs-status backlog": ("In progress", "Backlog")}
MAX_AGE = 900


class StatusError(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise StatusError(reason)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise StatusError("unexpected API redirect")


class GitHub:
    def __init__(self, token):
        require(bool(token), "missing repository token")
        self.token = token
        self.opener = urllib.request.build_opener(NoRedirect())

    def request(self, method, path, payload=None):
        require(re.fullmatch(r"/issues/(?:[1-9][0-9]*|comments/[1-9][0-9]*)", path),
                "unexpected API path")
        require(method == "GET" or (method == "PATCH" and re.fullmatch(r"/issues/[1-9][0-9]*", path)
                and isinstance(payload, dict) and set(payload) == {"status"}
                and payload["status"] in ("Backlog", "In progress")), "unexpected API mutation")
        req = urllib.request.Request(API + path, method=method,
            headers={"Authorization": "Bearer " + self.token,
                     "Accept": "application/vnd.github+json",
                     "X-GitHub-Api-Version": "2026-03-10",
                     "Content-Type": "application/json",
                     "User-Agent": "LenovoBootSelector-IssueStatus"},
            data=json.dumps(payload).encode("utf-8") if payload is not None else None)
        try:
            with self.opener.open(req, timeout=15) as response:
                require(response.status == 200, "unexpected API response status")
                result = json.load(response)
                require(isinstance(result, dict), "unexpected API response shape")
                return result
        except urllib.error.HTTPError as error:
            raise StatusError("GitHub API HTTP " + str(error.code)) from None
        except (urllib.error.URLError, TimeoutError, ValueError):
            raise StatusError("GitHub API transport or response failure") from None


def owner(user):
    return (isinstance(user, dict) and user.get("id") == OWNER_ID
            and user.get("login") == OWNER_LOGIN and user.get("type") == "User")


def command(event, repository, actor_id, attempt, now):
    require(repository == REPOSITORY and event.get("repository", {}).get("full_name") == REPOSITORY,
            "wrong repository")
    require(str(actor_id) == str(OWNER_ID) and owner(event.get("sender")), "unauthorized actor")
    require(str(attempt) == "1", "reruns cannot replay status commands")
    require(event.get("action") == "created", "only newly created comments are allowed")
    issue, comment = event.get("issue", {}), event.get("comment", {})
    number, cid = issue.get("number"), comment.get("id")
    require(type(number) is int and number > 0 and type(cid) is int and cid > 0, "invalid Issue/comment ID")
    require("pull_request" not in issue and issue.get("state") == "open", "not an open Issue")
    require(owner(comment.get("user")) and comment.get("author_association") == "OWNER",
            "unauthorized comment author")
    body = comment.get("body")
    require(isinstance(body, str) and body in COMMANDS, "unsupported exact command")
    created = comment.get("created_at")
    require(isinstance(created, str) and created == comment.get("updated_at"), "edited or invalid command")
    try:
        timestamp = dt.datetime.fromisoformat(created.replace("Z", "+00:00"))
        age = (now - timestamp).total_seconds()
    except (ValueError, TypeError):
        raise StatusError("invalid command timestamp") from None
    require(0 <= age <= MAX_AGE, "expired or future command")
    return number, cid, body, created


def read_status(issue, number):
    require(issue.get("number") == number and issue.get("repository_url") == API
            and "pull_request" not in issue and issue.get("state") == "open", "Issue identity/state mismatch")
    status = issue.get("status")
    require(isinstance(status, dict) and isinstance(status.get("name"), str),
            "native status unavailable")
    return status["name"]


def metadata(issue):
    # Exclude timestamps, comment counts and reaction counters, which can
    # legitimately move concurrently. Never write these metadata fields.
    return {key: issue.get(key) for key in ("id", "number", "title", "body", "state",
        "state_reason", "labels", "assignees", "milestone", "type",
        "issue_field_values", "locked", "closed_at")}


def apply(event, repository, actor_id, attempt, api, now):
    number, cid, body, created = command(event, repository, actor_id, attempt, now)
    source, target = COMMANDS[body]
    path = "/issues/" + str(number)
    live_comment = api.request("GET", "/issues/comments/" + str(cid))
    require(live_comment.get("id") == cid and live_comment.get("issue_url") == API + path
            and live_comment.get("body") == body and owner(live_comment.get("user"))
            and live_comment.get("author_association") == "OWNER"
            and live_comment.get("created_at") == created
            and live_comment.get("updated_at") == created, "live command changed or mismatched")
    before = api.request("GET", path)
    current = read_status(before, number)
    require(current in (source, target), "unexpected source status; no mutation")
    changed = current != target
    if changed:
        # Only the native status field is sent. Never use close/reopen as a
        # workaround. Do not retry a mutation after an uncertain API result.
        response = api.request("PATCH", path, {"status": target})
        require(read_status(response, number) == target, "mutation response status mismatch")
    after = api.request("GET", path)
    require(read_status(after, number) == target, "independent status read-back mismatch")
    require(metadata(before) == metadata(after), "unrelated metadata drift; inspect manually")
    return {"result": "PASS", "issue": number, "comment": cid, "before": current,
            "status": target, "changed": changed}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--event", type=Path, required=True)
    args = parser.parse_args()
    try:
        require(os.environ.get("GITHUB_EVENT_NAME") == "issue_comment", "wrong workflow event")
        result = apply(json.loads(args.event.read_text(encoding="utf-8")),
            os.environ.get("GITHUB_REPOSITORY"), os.environ.get("GITHUB_ACTOR_ID"),
            os.environ.get("GITHUB_RUN_ATTEMPT"), GitHub(os.environ.get("GH_TOKEN")),
            dt.datetime.now(dt.timezone.utc))
        print("ISSUE_STATUS_RESULT=" + json.dumps(result, sort_keys=True))
        return 0
    except (StatusError, OSError, ValueError, TypeError, AttributeError) as error:
        # Do not log event bodies, tokens, response bodies or arbitrary values.
        reason = str(error) if isinstance(error, StatusError) else "invalid event or response"
        print("ISSUE_STATUS_RESULT=" + json.dumps({"result": "FAIL", "reason": reason}), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
