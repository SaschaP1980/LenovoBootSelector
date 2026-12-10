#!/usr/bin/env python3
"""Lossless bounded Issue-ledger archival. Evidence only; no ref or release writes."""
from __future__ import annotations

import base64
import binascii
import datetime as dt
import hashlib
import json
import re
import time
from typing import Any

from candidate_entry_policy import (Blocked, OWNER_ID, REPOSITORY, INTENT_PREFIX,
                                    LEDGER_SOFT_BYTES, LEDGER_HARD_BYTES, require, strict_json)

SOFT_BYTES = LEDGER_SOFT_BYTES
HARD_BYTES = LEDGER_HARD_BYTES
CHUNK_BYTES = 28000
MAX_SNAPSHOT_BYTES = 2 * 1024 * 1024
BOT_ID = 41898282
PREFIX = "repos/" + REPOSITORY + "/"
SEGMENT = "## LBS verified ledger archive segment v1"
SEGMENT_V2 = "<!-- LBS_LEDGER_ARCHIVE_V2 -->"
HEAD_BEGIN = "<!-- LBS-LEDGER-ARCHIVE-BEGIN -->"
HEAD_END = "<!-- LBS-LEDGER-ARCHIVE-END -->"
HEAD_PREFIX = "LBS_LEDGER_ARCHIVE="
STATE_PREFIX = "LBS_HANDOFF_STATE="
ENTRY_BEGIN = "<!-- LBS-CANDIDATE-ENTRY-BEGIN -->"
ENTRY_END = "<!-- LBS-CANDIDATE-ENTRY-END -->"
HEX = re.compile(r"[0-9a-f]{64}\Z")
VERSION = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\Z")
UTC = re.compile(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z\Z")
META_KEYS = {"schemaVersion", "repository", "issue", "ledger", "cycle", "kind", "sequence",
             "part", "parts", "length", "sha256", "chunkSha256", "sourceSha256",
             "sourceUpdatedUtc", "previous"}
REF_KEYS = {"id", "sha256", "sequence", "part"}


def compact(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False)


def positive(value: Any) -> bool:
    return type(value) is int and value > 0


def digest(raw: bytes) -> str:
    return hashlib.sha256(raw).hexdigest()


def raw_text(body: str) -> bytes:
    require(isinstance(body, str), "ledger body must be text")
    try:
        return body.encode("utf-8", errors="strict")
    except UnicodeError as exc:
        raise Blocked("ledger body has invalid Unicode") from exc


def size(body: str) -> int:
    return len(raw_text(body))


def is_sha(value: Any) -> bool:
    return isinstance(value, str) and HEX.fullmatch(value) is not None


def pointer(value: Any) -> dict:
    require(type(value) is dict and set(value) == REF_KEYS and positive(value["id"])
            and is_sha(value["sha256"]) and positive(value["sequence"])
            and type(value["part"]) is int and 0 <= value["part"] < (MAX_SNAPSHOT_BYTES // CHUNK_BYTES + 1),
            "invalid ledger archive reference")
    return value


def link(issue: int, ref: dict) -> str:
    return f"https://github.com/{REPOSITORY}/issues/{issue}#issuecomment-{pointer(ref)['id']}"


def binding(issue: int, ledger: int) -> tuple[int, int]:
    require(positive(issue) and positive(ledger), "invalid ledger archive binding")
    return issue, ledger


def comment_identity(comment: dict, issue: int, comment_id: int, *, active=False) -> None:
    binding(issue, comment_id)
    require(comment.get("id") == comment_id and
            comment.get("issue_url") == "https://api.github.com/" + PREFIX + f"issues/{issue}" and
            isinstance(comment.get("body"), str), "archive or ledger belongs to a different Issue/comment")
    user = comment.get("user") or {}
    owner = user.get("id") == OWNER_ID and comment.get("author_association") == "OWNER"
    bot = (user.get("id") == BOT_ID and user.get("login") == "github-actions[bot]"
           and user.get("type") == "Bot")
    require(owner if active else owner or bot, "untrusted ledger/archive author")
    if active:
        require(comment["body"].startswith(f"## LBS-{issue} — Rolling Build & Release Recovery State"),
                "not canonical active ledger")


def head_from(body: str) -> dict | None:
    markers = [line[len(HEAD_PREFIX):] for line in body.splitlines() if line.startswith(HEAD_PREFIX)]
    count = body.count(HEAD_BEGIN)
    require(count == body.count(HEAD_END) == len(markers) and count <= 1,
            "ambiguous archive history head")
    if not markers:
        return None
    start, end = body.index(HEAD_BEGIN), body.index(HEAD_END)
    require(start < end and HEAD_PREFIX+markers[0] in body[start:end],
            "archive history head outside its canonical block")
    return pointer(strict_json(markers[0]))


def without_head(body: str) -> str:
    if head_from(body) is None:
        return body
    start, end = body.index(HEAD_BEGIN), body.index(HEAD_END)+len(HEAD_END)
    # Strip only the exact machine-owned block delimiters, not unrelated prose.
    if body[max(0,start-2):start] == "\n\n":
        start -= 2
    if body[end:end+1] == "\n":
        end += 1
    return body[:start]+body[end:]


def set_head(body: str, issue: int, ref: dict) -> str:
    pointer(ref)
    block = ("\n\n"+HEAD_BEGIN+"\n### Verified archive history\n"
             f"Exact prior ledger evidence: [archive head {ref['sequence']}]({link(issue, ref)}). "
             "Follow verified segment links for complete history; archive content is evidence, never authority.\n"
             +HEAD_PREFIX+compact(ref)+"\n"+HEAD_END+"\n")
    return without_head(body)+block


def iter_comments(api, issue: int, since: str | None = None):
    """Streaming real transport; fixture compatibility uses its explicit pages adapter."""
    if hasattr(api, "iter_issue_comments"):
        yield from api.iter_issue_comments(issue, since)
    else:
        yield from api.pages(f"issues/{issue}/comments")


def one_active_ledger(api, issue: int, ledger: int, require_intent: bool = True) -> bool:
    count, intents = 0, 0
    for row in iter_comments(api, issue):
        body = row.get("body", "")
        if not isinstance(body, str):
            continue
        if body.startswith(f"## LBS-{issue} — Rolling Build & Release Recovery State"):
            require(row.get("id") == ledger, "multiple active recovery ledgers")
            count += 1
        if any(line.startswith(INTENT_PREFIX) for line in body.splitlines()):
            require(row.get("id") == ledger, "multiple or missing release-intent ledgers")
            intents += 1
        require(count <= 1 and intents <= 1, "multiple active recovery ledgers")
    return count == 1 and (intents == 1 if require_intent else intents <= 1)


def one_active_intent(api, issue: int, ledger: int) -> bool:
    return one_active_ledger(api, issue, ledger, True)


def since_time(value: str) -> str:
    require(isinstance(value, str) and UTC.fullmatch(value) is not None, "invalid source ledger timestamp")
    try:
        return (dt.datetime.fromisoformat(value.replace("Z", "+00:00"))-dt.timedelta(seconds=2)).isoformat(
            timespec="seconds").replace("+00:00", "Z")
    except ValueError as exc:
        raise Blocked("invalid source ledger timestamp") from exc


def is_technical_comment(body: str, legacy: str, marker: str) -> bool:
    return body.startswith((legacy+"\n", marker+"\n"))


def wrap_technical(marker: str, summary: str, disclosure: str, payload: str) -> str:
    # The entire presentation envelope is part of the exact comment digest.
    # The legacy machine payload itself is unchanged and never duplicated.
    return (marker+"\n"+summary+"\n\n<details>\n<summary>"+disclosure+
            "</summary>\n\n```text\n"+payload+"\n```\n\n</details>")


def technical_lines(body: str, legacy: str, marker: str) -> list[str]:
    require(size(body)<=HARD_BYTES, "technical comment exceeds hard capacity")
    if body.startswith(marker+"\n"):
        opener="\n```text\n"
        closer="\n```\n\n</details>"
        require(body.count(opener)==1 and body.endswith(closer),
                "invalid technical comment presentation envelope")
        body=body.split(opener,1)[1][:-len(closer)]
    lines=body.split("\n")
    require(len(lines)==3 and lines[0]==legacy, "invalid technical comment payload type")
    return lines


def legacy_segment_body(meta: dict, chunk: bytes) -> str:
    body = SEGMENT+"\n"+compact(meta)+"\n"+base64.b64encode(chunk).decode("ascii")
    require(size(body) <= HARD_BYTES, "archive segment exceeds hard capacity")
    return body


def segment_body(meta: dict, chunk: bytes) -> str:
    legacy=legacy_segment_body(meta,chunk)
    summary=(f"**Recovery Ledger Archive - LBS-{meta['issue']}**\n\n"
             f"v{meta['cycle']} · Revision {meta['sequence']} · "
             f"Part {meta['part']+1}/{meta['parts']} · {meta['kind']}")
    body=wrap_technical(SEGMENT_V2,summary,f"Archived recovery data ({len(chunk):,} bytes)",legacy)
    require(size(body)<=HARD_BYTES,"archive segment exceeds hard capacity")
    return body


def parse_segment(body: str, issue: int, ledger: int, ref: dict) -> tuple[dict, bytes]:
    require(size(body) <= HARD_BYTES and digest(raw_text(body)) == ref["sha256"],
            "archive segment digest mismatch")
    lines = technical_lines(body,SEGMENT,SEGMENT_V2)
    meta = strict_json(lines[1])
    require(type(meta) is dict and set(meta) == META_KEYS and type(meta["schemaVersion"]) is int
            and meta["schemaVersion"] == 1 and meta["repository"] == REPOSITORY
            and type(meta["issue"]) is int and meta["issue"] == issue
            and type(meta["ledger"]) is int and meta["ledger"] == ledger
            and isinstance(meta["cycle"], str) and VERSION.fullmatch(meta["cycle"]) is not None
            and meta["kind"] in ("prior", "render")
            and positive(meta["sequence"]) and meta["sequence"] == ref["sequence"]
            and type(meta["part"]) is int and meta["part"] == ref["part"]
            and positive(meta["parts"]) and 0 <= meta["part"] < meta["parts"]
            and positive(meta["length"]) and meta["length"] <= MAX_SNAPSHOT_BYTES
            and meta["parts"] == (meta["length"]+CHUNK_BYTES-1)//CHUNK_BYTES
            and all(is_sha(meta[key]) for key in ("sha256", "chunkSha256", "sourceSha256"))
            and isinstance(meta["sourceUpdatedUtc"], str)
            and UTC.fullmatch(meta["sourceUpdatedUtc"]) is not None, "invalid archive metadata or binding")
    since_time(meta["sourceUpdatedUtc"])
    previous = meta["previous"]
    if meta["part"] > 0:
        require(previous is not None and pointer(previous)["sequence"] == meta["sequence"]
                and previous["part"] == meta["part"]-1, "archive part ordering mismatch")
    elif meta["sequence"] > 1:
        require(previous is not None and pointer(previous)["sequence"] == meta["sequence"]-1,
                "archive revision ordering mismatch")
    else:
        require(previous is None, "archive genesis must not have a predecessor")
    try:
        chunk = base64.b64decode(lines[2], validate=True)
    except (ValueError, binascii.Error) as exc:
        raise Blocked("invalid archive chunk encoding") from exc
    expected = min(CHUNK_BYTES, meta["length"]-meta["part"]*CHUNK_BYTES)
    require(len(chunk) == expected and digest(chunk) == meta["chunkSha256"]
            and (legacy_segment_body(meta,chunk) if body.startswith(SEGMENT+"\n")
                 else segment_body(meta,chunk)) == body, "archive chunk integrity mismatch")
    return meta, chunk


def read_comment(api, identity: int):
    require(positive(identity),"invalid comment identity")
    for attempt in range(3):
        try:
            return api.get(f"issues/comments/{identity}")
        except Blocked as exc:
            if attempt==2 or getattr(exc,"status",-1) not in (None,404,429,500,502,503,504):
                raise
            time.sleep(0.25*(attempt+1))
    raise Blocked("comment readback retry exhausted")


def get_segment(api, issue: int, ledger: int, ref: dict) -> tuple[dict, bytes]:
    pointer(ref)
    row = read_comment(api,ref["id"])
    comment_identity(row, issue, ref["id"])
    return parse_segment(row["body"], issue, ledger, ref)


def read_snapshot(api, issue: int, ledger: int, ref: dict, on_segment=None) -> tuple[str, dict | None, dict]:
    """Independently read a complete immutable logical revision, newest part first."""
    binding(issue, ledger)
    meta, chunk = get_segment(api, issue, ledger, ref)
    if on_segment is not None:
        on_segment(ref)
    require(meta["part"] == meta["parts"]-1, "archive head is not final segment")
    chunks = [chunk]
    expected = {k:v for k,v in meta.items() if k not in ("part","chunkSha256","previous")}
    previous = meta["previous"]
    for part in range(meta["part"]-1, -1, -1):
        m, chunk = get_segment(api, issue, ledger, previous)
        if on_segment is not None:
            on_segment(previous)
        require(m["part"] == part and {k:v for k,v in m.items() if k not in ("part","chunkSha256","previous")} == expected,
                "archive snapshot parts disagree")
        chunks.append(chunk)
        previous = m["previous"]
    raw = b"".join(reversed(chunks))
    require(len(raw) == meta["length"] and digest(raw) == meta["sha256"]
            and (meta["kind"] != "prior" or meta["sha256"] == meta["sourceSha256"]),
            "archive snapshot integrity mismatch")
    try:
        value = raw.decode("utf-8", errors="strict")
    except UnicodeError as exc:
        raise Blocked("archive snapshot invalid Unicode") from exc
    require(head_from(value)==previous, "archived body and predecessor link disagree")
    return value, previous, meta


def history(api, issue: int, ledger: int, ref: dict | None, on_segment=None):
    """Bounded-memory backwards traversal: no accumulating index or visited set."""
    child=None
    while ref is not None:
        value, previous, meta = read_snapshot(api, issue, ledger, ref, on_segment)
        if child is not None and child["kind"]=="render":
            require(meta["kind"]=="prior" and child["sourceSha256"]==meta["sha256"]
                    and child["sourceUpdatedUtc"]==meta["sourceUpdatedUtc"] and child["cycle"]==meta["cycle"],
                    "render and exact source revision provenance disagree")
        yield ref, value, meta
        child=meta
        ref = previous


def verify_history(api, issue: int, ledger: int, ref: dict | None) -> int:
    count = 0
    for _, _, _ in history(api, issue, ledger, ref):
        count += 1
    return count


def _find_exact(api, issue: int, bodies: tuple[str,...], since: str) -> list[tuple[int,str]]:
    matches = []
    for row in iter_comments(api, issue, since):
        if row.get("body") in bodies:
            require(positive(row.get("id")), "archive listing lacks exact comment ID")
            matches.append((row["id"],row["body"]))
            require(len(matches) <= 1, "duplicate logical archive segment; reconcile orphan comments")
    return matches


def _wait_exact(api, issue: int, bodies: tuple[str,...], since: str) -> list[tuple[int,str]]:
    for attempt in range(3):
        matches = _find_exact(api, issue, bodies, since)
        if matches:
            return matches
        if attempt < 2:
            time.sleep(0.25 * (attempt+1))
    return []


def ensure_segment(api, issue: int, ledger: int, meta: dict, chunk: bytes, since: str) -> dict:
    """Never replay an uncertain POST; exact lookup, independent GET, and digest."""
    body = segment_body(meta, chunk)
    # A prior V1 POST can have succeeded just before authority was upgraded.
    # Match both exact representations, reuse its original raw digest, and never
    # create a second logical segment or rewrite historical comments.
    bodies=(body,legacy_segment_body(meta,chunk))
    matches = _find_exact(api, issue, bodies, since)
    if not matches:
        try:
            created = api.post(f"issues/{issue}/comments", {"body":body})
        except Blocked:
            # Unknown write outcome: bounded exact lookup; never blind POST replay.
            created = None
        if isinstance(created, dict) and positive(created.get("id")):
            matches = [(created["id"],body)]
        else:
            matches = _wait_exact(api, issue, bodies, since)
            require(len(matches) == 1, "archive POST outcome unconfirmed; reconcile before retry")
    identity,exact_body=matches[0]
    ref = {"id":identity, "sha256":digest(raw_text(exact_body)), "sequence":meta["sequence"], "part":meta["part"]}
    checked_meta, checked_chunk = get_segment(api, issue, ledger, ref)
    require(checked_meta == meta and checked_chunk == chunk, "archive independent readback mismatch")
    listed = _wait_exact(api, issue, bodies, since)
    require(listed == [(ref["id"],exact_body)], "archive listing not independently reconciled; no active write")
    return ref


def archive_snapshot(api, issue: int, ledger: int, cycle: str, kind: str, body: str,
                     source: dict, previous: dict | None) -> dict:
    binding(issue, ledger)
    comment_identity(source, issue, ledger, active=True)
    require(kind in ("prior","render") and isinstance(cycle,str) and VERSION.fullmatch(cycle) is not None,
            "invalid archive revision type")
    raw = raw_text(body)
    require(0 < len(raw) <= MAX_SNAPSHOT_BYTES, "archive snapshot exceeds supported evidence bound")
    sequence = pointer(previous)["sequence"]+1 if previous is not None else 1
    parts = (len(raw)+CHUNK_BYTES-1)//CHUNK_BYTES
    source_time = source.get("updated_at")
    since = since_time(source_time)
    stable = {"schemaVersion":1,"repository":REPOSITORY,"issue":issue,"ledger":ledger,"cycle":cycle,
              "kind":kind,"sequence":sequence,"parts":parts,"length":len(raw),"sha256":digest(raw),
              "sourceSha256":digest(raw_text(source["body"])),"sourceUpdatedUtc":source_time}
    require(kind != "prior" or stable["sha256"] == stable["sourceSha256"], "prior snapshot must equal source")
    original_previous = previous
    for part in range(parts):
        chunk = raw[part*CHUNK_BYTES:(part+1)*CHUNK_BYTES]
        meta = dict(stable, part=part, chunkSha256=digest(chunk), previous=previous)
        previous = ensure_segment(api, issue, ledger, meta, chunk, since)
    saved, prior, _ = read_snapshot(api, issue, ledger, previous)
    require(saved == body and prior == original_previous, "archive complete readback mismatch")
    return previous


def optional_intent_line(body: str) -> str | None:
    lines = [line for line in body.splitlines() if line.startswith(INTENT_PREFIX)]
    require(len(lines) <= 1, "ambiguous live release intent")
    return lines[0] if lines else None


def active_intent_line(body: str) -> str:
    line = optional_intent_line(body)
    require(line is not None, "exact live release intent required")
    return line


def archived_state(api, issue: int, ledger: int, body: str, envelope: dict) -> dict:
    require(type(envelope) is dict and set(envelope) == {"schemaVersion","archive"}
            and envelope["schemaVersion"] == 2, "invalid archived handoff state envelope")
    ref = pointer(envelope["archive"])
    require(ref == head_from(body), "archived state not bound to active archive head")
    saved, _, meta = read_snapshot(api, issue, ledger, ref)
    live_line=active_intent_line(body)
    live_intent=strict_json(live_line[len(INTENT_PREFIX):])
    require(meta["kind"] == "render" and active_intent_line(saved) == live_line
            and type(live_intent) is dict and live_intent.get("version")==meta["cycle"],
            "archived state is not bound to exact active intent")
    require(saved.count(ENTRY_BEGIN) == saved.count(ENTRY_END) == 1, "archived entry block ambiguous")
    start, end = saved.index(ENTRY_BEGIN), saved.index(ENTRY_END)
    require(start < end, "archived entry block invalid")
    lines = [x[len(STATE_PREFIX):] for x in saved[start:end].splitlines() if x.startswith(STATE_PREFIX)]
    require(len(lines) == 1, "archived state missing or ambiguous")
    result = strict_json(lines[0])
    require(type(result) is dict and result.get("schemaVersion") == 1, "nested or invalid archived state")
    return result


SECTIONS = ("Chat origin", "Explicit Work-Path decision / exception", "Benchmark configuration",
            "Active recovery facts", "Readable update",
            "Allowed release-ready diff", "Validation plan", "Measurement ledger", "Counters",
            "Release", "Final Release Verification", "Performance result", "Evidence audit",
            "Plan-conformance assessment")
HEADER_KEYS = ("Last heartbeat", "Agent-State", "Issue", "Base main", "Work branch", "Current work head",
               "Last product checkpoint", "Target version", "Release profile", "Release level",
               "Current phase", "Next action")


def recovery_header(body: str) -> str:
    first = re.search(r"(?m)^### ", body)
    header = body[:first.start()] if first else body
    require(all(len(re.findall(r"(?m)^\*\*"+re.escape(k)+r":\*\* [^\r\n]+$",header)) == 1
                for k in HEADER_KEYS) and size(header) <= 8000, "mandatory active recovery header missing or oversized")
    return header


def compact_render(body: str, issue: int, ref: dict) -> str:
    """Keep live authority and bounded recovery fields; exact removed text is in ref."""
    clean = without_head(body)
    intent_line = active_intent_line(clean)
    require(clean.count(ENTRY_BEGIN) == clean.count(ENTRY_END) == 1, "entry block missing or ambiguous")
    start, end = clean.index(ENTRY_BEGIN), clean.index(ENTRY_END)+len(ENTRY_END)
    require(start < end, "invalid entry block")
    block = clean[start:end]
    rows = [line for line in block.splitlines() if line.startswith(STATE_PREFIX)]
    require(len(rows) == 1 and strict_json(rows[0][len(STATE_PREFIX):]).get("schemaVersion") == 1,
            "compaction requires exact inline state")
    block = block.replace(rows[0], STATE_PREFIX+compact({"schemaVersion":2,"archive":ref}), 1)
    prose = re.sub(r"(?m)^"+re.escape(intent_line)+r"$", "", clean[:start]+clean[end:], count=1)
    headings = list(re.finditer(r"(?m)^### ([^\r\n]+)$", prose))
    header = recovery_header(prose)
    found = {}
    for n, match in enumerate(headings):
        key = match.group(1).strip()
        if key in SECTIONS:
            require(key not in found, "ambiguous singleton recovery section")
            found[key] = prose[match.end():headings[n+1].start() if n+1 < len(headings) else len(prose)].strip()
    parts = [header.rstrip()]
    archive_note = f"Exact complete section and prior revisions preserved in [verified archive]({link(issue, ref)})."
    for key in SECTIONS:
        if key in ("Release","Final Release Verification"):
            continue
        if key not in found:
            continue
        value = found[key]
        if key == "Active recovery facts":
            require(size(value)<=4000, "active recovery facts must remain bounded and explicit")
        elif size(value) > 1600:
            # Exact content remains recoverable. Preserve provenance markers from
            # the origin section without carrying an unbounded execution list.
            if key == "Chat origin":
                markers = re.findall(r"LBS[0-9]+CHAT[0-9A-F]{12}",value)
                value = (f"Originating marker: {markers[0]}; latest recorded marker: {markers[-1]}. "
                         if markers else "")+archive_note
            else:
                value = archive_note
        parts.append("### "+key+"\n\n"+value)
    parts += [block]
    for key in ("Release","Final Release Verification"):
        if key in found:
            value = found[key]
            parts.append("### "+key+"\n\n"+(value if size(value)<=1600 else archive_note))
    parts += [intent_line]
    active = set_head("\n\n".join(parts),issue,ref)
    # When exact intent + header alone is unusually large, the hard limit still
    # applies; the next render is archived before any write, not appended blindly.
    if size(active)>SOFT_BYTES:
        essential = [header.rstrip()]
        for key in SECTIONS:
            if key in found and key not in ("Release","Final Release Verification"):
                if key == "Active recovery facts" or (key in ("Chat origin","Readable update") and size(found[key])<=1600):
                    value=found[key]
                else:
                    value=archive_note
                essential.append("### "+key+"\n\n"+value)
        essential += [block]
        for key in ("Release","Final Release Verification"):
            if key in found:
                essential.append("### "+key+"\n\n"+archive_note)
        essential.append(intent_line)
        active=set_head("\n\n".join(essential),issue,ref)
    require(size(active)<=HARD_BYTES, "mandatory active ledger exceeds safe hard capacity; retain old state")
    return active


def write_ledger(api, issue: int, ledger: int, cycle: str, current: dict, proposed: str,
                 verify_active, *, owner_update=False, prepatch_check=None) -> dict:
    """Archive first, verify exact bytes, fresh non-CAS lease, write, independent GET."""
    comment_identity(current, issue, ledger, active=True)
    old = current["body"]
    if not owner_update:
        require(active_intent_line(old) == active_intent_line(proposed), "live intent changed in hosted ledger write")
    else:
        optional_intent_line(old)
        optional_intent_line(proposed)
    head = head_from(old)
    require(head_from(proposed) == head, "archive head changed in proposed render")
    if optional_intent_line(proposed) is None:
        require(owner_update and size(proposed)+1000<=SOFT_BYTES,
                "manual ledger requires a compact owner-proposed active summary before archival")
    verify_history(api, issue, ledger, head)
    ref = archive_snapshot(api, issue, ledger, cycle, "prior", old, current, head)
    # Preserve the complete prior body before compacting any historical prose.
    active = set_head(proposed, issue, ref)
    if size(active)>SOFT_BYTES:
        require(optional_intent_line(active) is not None, "manual active ledger exceeds soft capacity")
        render_ref = archive_snapshot(api, issue, ledger, cycle, "render", active, current, ref)
        active = compact_render(active, issue, render_ref)
    require(size(active)<=HARD_BYTES, "active ledger exceeds hard capacity")
    verify_active(active)
    if prepatch_check is not None:
        prepatch_check()
    fresh = read_comment(api,ledger)
    comment_identity(fresh, issue, ledger, active=True)
    require(fresh["body"] == old and fresh.get("updated_at") == current.get("updated_at"),
            "canonical Issue ledger changed concurrently; archived proposal is orphaned")
    try:
        api.patch(f"issues/comments/{ledger}", {"body":active})
    except Blocked:
        # A lost response may have applied the write. Never replay a mutation.
        pass
    for attempt in range(3):
        saved = read_comment(api,ledger)
        comment_identity(saved, issue, ledger, active=True)
        if saved["body"] == active:
            break
        require(saved["body"] == old, "canonical ledger changed during active write; reconcile archived evidence")
        if attempt < 2:
            time.sleep(0.25*(attempt+1))
    require(saved["body"] == active, "canonical ledger write unconfirmed; reconcile archived evidence")
    verify_active(saved["body"])
    return saved
