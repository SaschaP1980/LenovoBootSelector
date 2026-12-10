# Work-Path Rolling Build & Release Recovery Comment Template

Use this template as the default structure for the **single bounded active GitHub Issue comment** with verified linked archive history maintained during Lenovo Boot Selector Work-Path development.

For new work, `LBS-<github-issue-number>` uses the GitHub Issue number directly. Example: Issue `#90` -> `LBS-90` -> `work/LBS-90`.

Never create a second active ledger for a heartbeat or phase. Update the same active comment via the shared archive-first writer; typed archive segments and owner proposal comments preserve history and do not count as active ledgers. Singleton lifecycle sections (`Chat origin`, `Benchmark configuration`, `Candidate Entry`, `Release`, `Final Release Verification`, `Performance result`, `Evidence audit`, `Plan-conformance assessment`) occur exactly once and are updated in place; numbered attempt sections occur once per actual attempt/revision. Replace placeholders only with verified facts; do not invent unavailable values. Detailed validator totals and error evidence must survive the terminal update; do not shorten them to generic PASS claims.

For every Issue-bearing Work-Path conversation, create a new **searchable Work-Chat-ID** after the GitHub Issue number is known and before substantive Issue work. Use `LBS<issue-number>CHAT<12 uppercase random hexadecimal characters>` (for example, generated using six securely random bytes), with no whitespace or punctuation inside the marker. Generate a fresh identifier for each execution chat, not for each heartbeat or Issue update. Emit the **literal ID verbatim in a normal, user-visible assistant chat message** (not only in a tool call, repository file, or Issue comment), then copy that same ID into the single rolling Issue comment. This is a search marker, **not** ChatGPT's internal conversation ID, a chat URL, a GitHub Issue author identity, or proof of conversation ownership. Never derive or assert any inaccessible ChatGPT conversation ID. Do not publish the private chat URL as a substitute.

ChatGPT search may find messages containing this marker, but indexing/availability is account-dependent and not guaranteed; the user can test search manually. Do not claim successful discovery without user confirmation. Preserve the originating marker unchanged when updating the comment; on transfer to a different chat, emit a new Work-Chat-ID in that new chat and append it chronologically under `Additional execution chats`. Never replace the originating marker, never generate or invent an ID for an earlier chat, and record `not issued` or `unverified` when evidence is missing. The marker is public Issue metadata, not an authentication credential; it must carry no private data.

~~~markdown
## LBS-<github-issue-number> — Rolling Build & Release Recovery State

**Last heartbeat:** <UTC timestamp>  
**Agent-State:** ACTIVE | WAITING_FOR_GITHUB | BLOCKED_EXTERNAL | IDLE | STOPPED | COMPLETED  
**Issue:** LBS-<github-issue-number> / #<github-issue-number>  
**Base main:** `<sha>`  
**Work branch:** `work/LBS-<github-issue-number>` | deleted after successful release  
**Current work head:** `<sha/status>`  
**Last product checkpoint:** `<sha/status>`  
**Target version:** v<version>  
**Release profile:** `<profile>`  
**Release level:** <Major | Minor | Patch | Hotfix>  
**Current phase:** <phase>  
**Next action:** <exact next action>

### Chat origin

- **Execution platform:** <ChatGPT | other | unknown>
- **Originating Work-Chat-ID:** `<LBS<issue-number>CHAT<12 random uppercase hex digits> | not issued>`
- **Originating marker posted in chat:** <yes | no | unverified>
- **Additional execution chats:** <none | chronological list of new Work-Chat-IDs, each visibly posted in its corresponding chat>
- **Search confirmation:** <user-confirmed | unverified | unavailable>

### Explicit Work-Path decision / exception

<Why Work-Path applies. For a Patch/Hotfix exception, identify whether this is effort/risk escalation or an explicit user-authorized process-validation/benchmark, and include the exact durable Work-Branch-Reason.>

### Benchmark configuration

- Assistant-identifiable model: <model family | unknown>; evidence: <assistant-declared | runtime-exposed | user-reported | unknown>. Do not imply the assistant can inspect the user's model selector.
- User-selected model in ChatGPT UI: <value | unknown>; evidence: <user-reported | independently exposed in runtime | unknown>. Distinguish UI selection from assistant-declared model identity.
- Thinking/reasoning effort: <Medium | High | other | unknown>; evidence: <user-reported | independently exposed in runtime | unknown>. Never infer effort from speed, response appearance, model identity, or prior chats. The assistant normally cannot read this UI setting.
- Workload signature: <release level, version-only versus functional diff, work-path versus fast-path, expected exact file scope, mandatory hosted gates>; deviations: <facts>.
- Benchmark comparison conditions: <comparable inputs/gate policy | differences and confounders>; never attribute changes in wall time to reasoning effort alone without controlled evidence.

### Active recovery facts

<Bounded current scope, checkpoint, unresolved findings, exact evidence, and next action; keep this section within 4,000 UTF-8 bytes.>

### Allowed release-ready diff

Only:
- `<path>`
- ...

State important forbidden scope explicitly, especially safety/privilege/firmware/runtime boundaries when relevant.

### Validation plan

- Focused validation owner(s): <checks>
- Python runtime-binding smoke: <PASS | BLOCKED | N/A with reason>
- Contract Propagation Sweep: <PASS | BLOCKED | N/A with reason>
- Ownership/Change-Impact Matrix: <PASS | BLOCKED | N/A with reason>
- Hosted exact-SHA Development Completion before Candidate: required

### Measurement ledger

| Event | UTC | Evidence |
| --- | --- | --- |
| User-authorized performance/work start | <timestamp | unavailable/approximate> | <evidence; never substitute Issue creation and call it user authorization> |
| Issue created / Work-Path decision recorded | <timestamp> | #<issue> |
| First product checkpoint | <timestamp> | `<sha>` |
| First Development Completion request | <timestamp> | run <id> |
| Final GREEN Development Completion | <timestamp> | run <id> |
| Candidate commit created / ref exposed | <timestamp | unknown> | `<sha>` / commit/ref evidence; do not substitute workflow-run created_at |
| Candidate Preflight run created | <timestamp> | run <id> |
| Candidate exact-SHA gates GREEN | <timestamp> | run <id> / 3/3 contexts; distinct from promotion |
| Candidate promotion completed | <timestamp> | run <id> / `CANDIDATE_TIMING_SUMMARY` or step evidence |
| Release Orchestrator run created | <timestamp> | run <id> |
| Release Verification PASS | <timestamp> | run <id> / authoritative summary |

Keep user-authorized start, Issue creation, Candidate commit/ref creation, run creation, GREEN gates, promotion and final verification as distinct events. A workflow timestamp is not evidence of an earlier commit's exact creation time.

### Counters

- Product checkpoints: <n>
- Development Completion attempts: <n>
- Development Completion failures/corrections: <n>
- Candidate revisions exposed: <n>
- Candidate failures: <n>
- Candidate correction loops: <n>
- Release attempts: <n>
- Release failures: <n>

### Minimal assembly / implementation phase — <UTC>

<Concise cumulative facts about prepared source/release-ready state and any pending validation.>

### Checkpoint <n>/<total or ?> — <UTC>

- Work checkpoint: `<sha>`
- Work tree: `<tree>`
- Current main: `<sha>`
- Scope: <facts>
- Validation executed: <facts/results>
- Native Windows tests: <PASS/pending/not applicable>
- Open work: <facts>
- Next action: <action>
- Blockers/decisions: <facts>

### Development Completion attempt <n> — <PASS | FAIL | in progress>

Run: `<run-id>`  
Created: <UTC>  
Completed: <UTC or pending>  
Elapsed wall time: <duration or pending>

- Frozen Work-SHA: `<sha>`
- Work tree: `<tree>`
- Main-SHA: `<sha>`
- Contract Propagation: <PASS/FAIL, passed/expected; evidence job/log/summary>
- Release: <PASS/FAIL, passed/expected; evidence job/log/summary>
- Core: <PASS/FAIL, passed/expected; evidence job/log/summary>
- Boundary: <PASS/FAIL, passed/expected; evidence job/log/summary>
- Regression: <PASS/FAIL, passed/expected; evidence job/log/summary>
- Windows parser: <PASS/FAIL, passed/expected; evidence job/log/summary>
- Windows functional: <PASS/FAIL, passed/expected; evidence job/log/summary>
- Windows total: <queue/setup/runtime-preparation/test/total durations, where available>
- Totals retention: copy every applicable independently verified total, not just an aggregate PASS; otherwise mark unavailable and link the owning hosted job.
- Failure classification/correction: <if applicable>

### Candidate Entry — <PASS | BLOCKED>

`Candidate-Entry: <PASS | BLOCKED>`

- frozen Work-SHA: `<sha>`
- current Main-SHA: `<sha>`
- exact Work tree: `<tree>`
- runtime / catch audit / architecture baseline: <result>
- protected fragment intent: <result/value>
- repository delete intent: <result/value>
- focused/native checks: <result>
- Python runtime-binding smoke: <result>
- Contract Propagation Sweep: <result>
- Ownership/Change-Impact Matrix: <result>
- hosted Windows exact-SHA evidence: <result/run>
- unresolved deterministic findings: <n>

### Candidate #<n> — <GREEN | FAIL | in progress>

Run: `<run-id>`  
Created: <UTC>  
Completed: <UTC or pending>

- Candidate SHA: `<sha>`
- Parent: `<main-sha>`
- Tree: `<tree>`
- Linux: <PASS/FAIL>, queue <duration>, duration <duration>
- Linux validator totals: Contract Propagation <passed/expected>, Release <passed/expected>, Core <passed/expected>, Boundary <passed/expected>, Regression <passed/expected>; <run/job/log evidence or individually unavailable>
- Windows: <PASS/FAIL>, queue <duration>, duration <duration>; setup <duration>, runtime preparation <duration>, tests <duration> where available
- Candidate gate elapsed: <duration; exact machine-readable timing definition>
- Candidate promotion completed: <UTC/elapsed; distinct from exact-SHA gate GREEN>
- Critical path: <Linux | Windows>
- Parser: <passed/expected; evidence>
- Functional: <passed/expected; evidence>
- Failure/correction cause: <if applicable>

### Release

- Release Orchestrator run: `<run-id>`
- Created: <UTC>
- Current status: <status>
- Release attempts: <n>

### Final Release Verification

- `RELEASE_PREACTIVATION_SUMMARY.result`: <PASS>
- `RELEASE_VERIFICATION_SUMMARY.result`: <PASS>
- PR: #<pr>
- merged at: <UTC>
- final main: `<sha>`
- source tag: `v<version>`
- source commit: `<sha>`
- published UTC: <UTC>
- release ZIP: `<file>`, <bytes>, SHA-256 `<hash>`
- source ZIP: `<file>`, <bytes>, SHA-256 `<hash>`
- Candidate contexts: <3/3>
- Release contexts: <8/8>
- latest consistent: <true>
- release ZIP consistent: <true>
- reproducible: <true>
- historical ZIP integrity: <true>
- Candidate branch deleted: <true>
- Release branch deleted: <true>
- Work branch deleted: <true>

### Performance result

User-authorized start: <UTC if exactly observed | unavailable/approximate>  
Issue creation: <UTC>  
Final Release Verification summary: <UTC>

- raw durable GitHub end-to-end (Issue creation -> final verification): <duration>
- raw user-authorized start -> final verification: <duration | N/A when exact start unavailable>
- normalized repository-process time: <duration + listed verified excluded intervals | N/A if not reliably quantifiable>
- issue creation -> Development Completion request: <duration; Work-Path only>
- Development Completion queue/execution: <durations; job/run evidence>
- first Development Completion request -> final verification: <duration>
- final GREEN Development Completion -> final verification: <duration>
- Candidate commit/ref creation -> final verification: <duration | N/A if exact timestamp unknown>
- Candidate run creation -> exact-SHA gate GREEN: <duration>
- Candidate gate GREEN -> promotion completed: <duration>
- Candidate run creation -> final verification: <duration>
- promotion completed -> final verification: <duration>
- Release run creation -> final verification: <duration>
- Release queue/execution: <durations and measured boundaries>
- ChatGPT/connector orchestration gaps between hosted runs: <separately measured intervals; these are not direct model compute or thinking-time measurements>
- external infrastructure/user/chat-runtime pause time: <verified duration(s) or unknown; retain in raw chronology>
- failed/corrected gate attempts: <summary>

### Evidence audit

- Scope: <exact reviewed Issue/comment, commits/diffs, Actions runs/jobs, and summary IDs>
- Validator totals: <Contract Propagation, Release, Core, Boundary, Regression, Windows parser/functional preserved above with passed/expected and linked run/job evidence; unavailable values named explicitly>
- Every documented error, limitation, retry and failure: <short claim -> observed tool call/output or Actions run/job/step/log reference -> primary classification>. If evidence is not reproducible in GitHub, quote only the minimally necessary observed non-secret diagnostic and explicitly label the source as interactive tool output.
- Unverified or incorrectly attributed claims: <correct/remove, or flag explicitly unverified; never present an assumed local/network error as observed>
- Model and reasoning-effort provenance: <assistant-declared vs UI user-reported vs independently verified vs unknown; no unverifiable automatic setting claims>
- Work-Chat-ID provenance: <originating ID retains literal chat-posted spelling; any handoff IDs separately listed; search success only user-confirmed; mark missing/unverified evidence truthfully>
- Time-anchor audit: <Issue creation distinct from user authorization; Candidate commit/ref distinct from Candidate run creation; Candidate GREEN gate distinct from promotion complete; Release Verification summary distinct from workflow completion>
- Final structural consistency: <each singleton heading exactly once; numbered attempts unique; no stale BLOCKED/pending/active content in completed phases; source tag/PR/main/ZIP/cleanup agree with summaries>
- Unresolved evidence concerns: <none, or list with consequence for reporting/closure>

### Plan-conformance assessment

**<PASS | PASS WITH CORRECTION | FAIL>.**

1. <checkpoint behavior>
2. <Development Completion behavior>
3. <Candidate behavior>
4. <Release behavior>
5. <cleanup behavior>
6. <deviations classified as guideline / repository / external infrastructure / product finding>

At successful completion update this same comment to:

- **Agent-State:** COMPLETED
- **Current phase:** Release Verification complete
- **Next action:** close #<github-issue-number> as completed if all required acceptance is recorded; otherwise leave the Issue open and request owner acceptance of the published version through the normal update channel. Pending owner-machine acceptance never blocks technical publication.

Before Issue closure, perform the explicit Evidence audit and structural consistency pass: Chat origin is a single preserved section (a real chat-posted marker or an honest `not issued`), singleton headings occur once, numbered attempts are unique, every failure/error assertion has an observed source, validator totals remain available or are clearly marked unavailable, benchmark model/effort sources are correctly qualified, timing anchors are not conflated, no terminal section still says pending/in progress/not started, and the header/measurement/final-verification facts agree. Correct or clearly mark unsupported historical claims before completion. The terminal update of this same rolling comment is the final Work-Path implementation/release record. Do not add a second redundant completion comment unless it contains materially new information.
~~~


## Bounded active ledger and archive protocol (LBS-349)

Keep the original active comment ID and owner. Measure UTF-8 bytes: soft threshold 40,000; hard limit 65,536. Keep a compact current recovery projection, not an ever-growing transcript. Preserve the existing `LBS_LEDGER_ARCHIVE` machine block unchanged in owner proposals; the shared writer alone advances its verified head. Historical exact UTF-8 bodies are base64-encoded in typed same-Issue segments of at most 28,000 payload bytes, with SHA-256 integrity, source revision provenance, sequence and predecessor links. A logical archived revision is limited to 2 MiB. Over-limit unsupported input fails closed; no truncation of historical bodies. Oversized rendered machine state is represented by a verified archive envelope while the current intent and recovery facts remain active.

Use the owner update contract and CLI in [GitHub How-To](../GITHUB_HOWTO.md#work-path-rolling-recovery-comment). LBS-353 requires each newly authored V2 proposal to contain one explicit compact `### Readable update` section. Include the following six single-line fields in order; each value is nonempty, printable and at most 240 UTF-8 bytes. State unavailable or outstanding evidence honestly; do not infer acceptance or PASS. The CLI projects these exact fields into the visible summary, escapes presentation syntax and checks the complete comment body. Update these fields to reflect each new proposal, not historical status. The summary is not a substitute for the full canonical ledger or independent gate evidence.

~~~text
### Readable update

- Checkpoint: <number or exact stage>
- Progress: <actual completed work>
- Tests: <actual passed/expected and unexecuted evidence>
- Outstanding: <remaining work>
- Limitations: <blockers/deviations or none observed>
- Next: <next action>
~~~

New technical comments use a default-collapsed V2 Markdown presentation envelope. Preserve existing V1 comments byte-for-byte; never retrofit their presentation. New archive summaries show only identity, cycle, sequence, part and kind; do not duplicate progress or claim verification before actual readback. Manual proposals retain bounded active recovery facts and leave headroom for archive metadata. The archive is verified before active PATCH; source digest and updated timestamp are reread, followed by exact active readback. Never directly edit the active comment concurrently with hosted writers or modify historical archive segments. A missing ancestor, corrupt segment, stale source or uncertain mutation requires reconciliation, not blind retry. Audit orphan segments without deleting them. GitHub REST is not atomic compare-and-swap; independent readback is mandatory, not a claim of atomicity. For initial authority installation only, follow the currently installed main contract.

## Automated Candidate Entry contract (LBS-322)

For the normal installed Work-Path route, add exactly one single-line `LBS_RELEASE_INTENT=<JSON object>` to this owner-authored canonical comment before exposing the tree-identical final request SHA. The request commit has both the existing Development Completion trailer and exactly one `Release-Intent-Comment: <id>` trailer. Explicit owner publication authorization and evidence references are prerequisites.

| Strict JSON fields | Required value |
| --- | --- |
| schemaVersion, authorization | 1, publish |
| issue, comment | Actual positive numeric Issue and canonical comment IDs |
| workBranch, workSha, treeSha, mainSha | Exact branch and immutable request/tree/current-main SHA |
| version, profile, workBranchReason | Exact version, canonical profile, required Patch/Hotfix Work-Path exception (empty for Major/Minor) |
| scopePaths | Sorted exact final main-to-Work changed path set |
| protectedFragmentIntent, repositoryDeleteIntent | Sorted exact declarations |
| evidence | Object with focused, pythonRuntimeSmoke, ownership, language and unresolvedFindings |

The first four evidence entries are objects with exactly result (PASS or genuinely justified N/A) and reference (concrete evidence or reason). Focused and language must PASS; changed Python paths must have runtime smoke PASS. UnresolvedFindings is the integer 0. Record applicable source-type/native checks in the focused reference and corresponding ledger evidence.

Replace the singleton Candidate Entry section with the following actual unindented markers and initial state, not an additional section.

~~~text
<!-- LBS-CANDIDATE-ENTRY-BEGIN -->
### Candidate Entry — BLOCKED
Candidate-Entry: BLOCKED

Awaiting exact authorized Development Completion.
LBS_HANDOFF_STATE={"schemaVersion":1,"candidateSha":null,"runId":null,"runAttempt":null,"dispatch":"NOT_REQUESTED","summary":null,"observations":{}}
<!-- LBS-CANDIDATE-ENTRY-END -->
~~~

The trusted adapter independently reads back its PASS block before Candidate ref creation. Do not manually mutate the machine-owned state during hosted reconciliation. Missing permission, ambiguous dispatch, stale tree, unrecoverable archive/capacity failure, missing summary or conflicting ref blocks; no second Candidate or blind dispatch retry is authorized. The directly dependent trusted observer records separate Candidate, source release and Worker evidence from exact existing runs, with a bounded observation deadline and no publication writes. The owner-only recovery observer can reconcile the exact existing run if needed. Completed hosted release state does not close an Issue that still requires owner acceptance.
