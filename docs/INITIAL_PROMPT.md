# Lenovo Boot Selector – Initial Prompt

> **Single entry point for a new chat**
>
> If the user starts a new chat with only:
>
> `Read https://github.com/SaschaP1980/LenovoBootSelector/blob/main/docs/INITIAL_PROMPT.md`
>
> treat this file as an **instruction to perform the complete project bootstrap**. Read it in full and execute the steps below immediately. Do not ask the user to restate prior chat history, release rules, or architecture.

## 1. Assignment and repository

Repository:

`SaschaP1980/LenovoBootSelector`

Always work from the **current GitHub `main`** and current GitHub project state. Previous chats, chat summaries, model memory, local checkouts, source ZIPs, or off-repository transition artifacts are neither required nor authoritative.

If a GitHub connector is available, use it for repository, Issue, Pull Request, workflow, and commit work. Repository changes must be guarded against the current state; on concurrent changes, do not guess or overwrite blindly.

## 2. Bootstrap – always execute first

Before planning or implementing a product change **or creating, recording, or triaging GitHub Issues (including backlog-only and Epic requests)**:

1. Read the current `main` commit, including SHA and tree.
2. Read this file in full at the pinned commit. Reconcile its [Markdown catalog](#markdown-catalog) with the tracked Markdown files in that tree.
3. Read the remaining Tier 1 documents in catalog order, followed by `bin/version.json`, in full.
4. Read the following executable release contracts in full at the same commit:
   - `.github/workflows/candidate-entry.yml`
   - `.github/workflows/release-handoff-observer.yml`
   - `.github/workflows/development-completion.yml`
   - `.github/workflows/candidate-preflight.yml`
   - `.github/workflows/windows-powershell51.yml`
   - `.github/workflows/release.yml`
   - `tools/candidate_entry_policy.py`
   - `tools/candidate_entry.py`
   - `tools/release_handoff_observer.py`
   - `tools/recovery_ledger.py`
   - `tools/recovery_ledger_cli.py`
   - `.github/workflows/recovery-ledger-update.yml`
   - `tests/test_recovery_ledger.py`
   - `tools/candidate_preflight.py`
   - `tools/release_verification.py`
   - `tests/validate_release.py`
   - `tests/validate_core.py`
   - `tests/validate_boundary.py`
   - `tests/validate_regression.py`
5. If the user names an LBS Issue, Issue number, or concrete planned feature, read the **current GitHub Issue in full**, including state, labels, comments, and acceptance criteria.
6. Before implementation, verify whether `main` advanced since the initial snapshot. If it did, refresh the basis.
7. Only then classify the change scope **before** choosing a development path:
   - documentation-only/process-guidance change;
   - executable product/release/tooling change.
8. Only for executable/product release work determine target version, release profile, development path, and concrete file set.
9. For cross-system deployment, monitoring-evidence, incident, or operations questions, consult `docs/DEVOPS_OPERATIONS.md` as an overview. It does not replace the complete mandatory bootstrap or executable/normative owners.

**Before substantive Issue-bearing Work-Path work:** once the GitHub Issue number is known and Work-Path has been selected, generate a fresh `Work-Chat-ID`, post its exact literal in a normal user-visible chat message, and record that same marker in the single rolling Issue comment. The [rolling-comment template](templates/WORK_PATH_ROLLING_COMMENT.md) owns its format, timing, provenance and `not issued` fallback; never invent a marker for an earlier chat. This is not required for documentation-only or branchless Patch/Hotfix work.

### Markdown catalog

Each row names one repository-relative path. Update its row in the same change that adds, moves, removes or repurposes a Markdown file. At startup enumerate all tracked `*.md` paths recursively at the pinned tree. If GitHub truncates the tree, enumerate its subtrees. Compare exact paths in both directions and check for duplicate rows. Resolve any retrieval gap. Report any remaining catalog mismatch by path and keep the bootstrap blocked.

| Tier | Path | Purpose or reading trigger |
| --- | --- | --- |
| 1 | [docs/INITIAL_PROMPT.md](INITIAL_PROMPT.md) | Session entry, authority, safety and bootstrap procedure. |
| 1 | [docs/GITHUB_HOWTO.md](GITHUB_HOWTO.md) | GitHub operations, Issue lifecycle and recovery. |
| 1 | [docs/RELEASE_PROCESS.md](RELEASE_PROCESS.md) | Release scope, publication, verification and recovery. |
| 1 | [docs/DEVELOPMENT_GUIDELINES.md](DEVELOPMENT_GUIDELINES.md) | Engineering decisions, validation, development paths and checkpoints. |
| 1 | [tests/README.md](../tests/README.md) | Active test ownership, permanent gates and native evidence. |
| 2 | [docs/SECURITY_BOUNDARY.md](SECURITY_BOUNDARY.md) | Read the entire contract whenever work could touch privileged boot operations, setup, permissions or updater isolation. |
| 2 | [docs/IDENTIFIER_COMPATIBILITY.md](IDENTIFIER_COMPATIBILITY.md) | Check rename categories, migration and stable identifiers before changing persisted or externally visible names. |
| 2 | [docs/BOOT_SCENES.md](BOOT_SCENES.md) | Consult scene storage, editor, dashboard and execution sections for Boot Scenes changes. |
| 2 | [docs/UI_DESIGN_TEMPLATE.md](UI_DESIGN_TEMPLATE.md) | Consult the current material, interaction, semantic color and focus rules for visual UI changes. |
| 2 | [docs/architecture/INPUT_FOCUS_POLICY.md](architecture/INPUT_FOCUS_POLICY.md) | Consult input modality, keyboard navigation and popup dismissal rules for pointer or focus changes. |
| 2 | [docs/POPUP_ANCHORING.md](POPUP_ANCHORING.md) | Consult anchor resolution, geometry and desktop acceptance for popup placement or DPI work. |
| 2 | [docs/LOCALIZATION.md](LOCALIZATION.md) | Consult locale selection, fallback, migration and text ownership for visible strings and language changes. |
| 2 | [docs/PORTABLE_PREFERENCES.md](PORTABLE_PREFERENCES.md) | Consult the portable preferences contract for export, import or persistence changes affecting portable settings. |
| 2 | [docs/SYSTEM_STATUS.md](SYSTEM_STATUS.md) | Consult status data ownership, freshness and presentation rules for the System Status surface. |
| 2 | [docs/templates/WORK_PATH_ROLLING_COMMENT.md](templates/WORK_PATH_ROLLING_COMMENT.md) | Read before issuing a Work-Chat-ID or creating or updating the Work-Path ledger. |
| 2 | [docs/BUILD_DEPLOYMENT_REPORTING.md](BUILD_DEPLOYMENT_REPORTING.md) | Consult report structure, measurement and acceptance guidance before reporting build, release, deployment or benchmark progress and results. |
| 2 | [docs/DEVOPS_OPERATIONS.md](DEVOPS_OPERATIONS.md) | Consult workflow handoffs, observability and incident evidence for cross-system operations. |
| 2 | [cloudflare/diagnostics-worker/README.md](../cloudflare/diagnostics-worker/README.md) | Consult the service contract, storage, deployment and health policy for Diagnostics Worker work. |
| 2 | [docs/LBS3_EARLY_BOOT_PROBE.md](LBS3_EARLY_BOOT_PROBE.md) | Consult probe setup, physical ThinkPad evidence and interpretation for early-boot investigations. |
| 2 | [docs/LBS3_NO_DELAY_ACCEPTANCE.md](LBS3_NO_DELAY_ACCEPTANCE.md) | Consult the preparation and five-restart procedure for physical no-delay acceptance. |
| 3 | [README.md](../README.md) | Public product overview, installation and user-facing behavior. |
| 3 | [CHANGELOG.md](../CHANGELOG.md) | Version-by-version change history. Look up entries for the release or regression under investigation. |
| 3 | [downloads/README.md](../downloads/README.md) | Historical builds and retention policy. Read Policy when handling the download inventory and look up individual build rows as needed. |
| 3 | [tests-history/README.md](../tests-history/README.md) | Frozen historical validators, archive naming and provenance. |

Tier 1 requires complete model-visible reading at startup. For Tier 2, learn each topic and trigger from this catalog. Before a matching decision or action, read the relevant original sections at the pinned revision, including every applicable document when topics overlap. For Tier 3, know the path and purpose and open the relevant entry when the task calls for it. Historical sections within a Tier 1 file are included in its full read.

### Bootstrap Completion Gate

Apply this gate before reporting readiness or starting substantive analysis, planning, Issue creation or triage, or implementation. Derive the mandatory set from the current numbered bootstrap steps and Tier 1 catalog, including the version input and every listed executable contract.

1. For each required file, present its original full text to the model from first through last line, in consecutive ranges small enough for the actual output limit. A complete connector response held in an orchestration buffer is only `FETCHED`. Headings, excerpts, summaries, keyword matches, hashes and prior-session memory cannot establish reading coverage.
2. Keep the pinned SHA, path, total line count and actual model-visible ranges. Check each range against the source, including both boundaries and any intervening omission or truncation marker. Count only verified text. If output is clipped or delivery is uncertain, split the affected range and read it again before advancing. For a single oversized line, use contiguous character offsets within that line. Continue automatically until every gap is resolved or the exact blocker is established.
3. Track each mandatory file as `NOT READ` (no retrieval), `FETCHED` (retrieved with no verified visible coverage), `PARTIAL` (some verified coverage), `FULLY READ` (gap-free through the verified end), or `BLOCKED` (remaining coverage cannot be obtained). Preserve confirmed ranges for a blocked file.
4. Recheck current main before reporting. If it moved, repin, reconcile the catalog and mandatory set, carry forward verified coverage only for identical blobs at the same path, and read new or changed required content. Recheck before relying on the result.
5. Report **PASS** only when inventory reconciliation succeeds and every mandatory file is FULLY READ. Otherwise the aggregate is **BLOCKED**. Identify the exact path, missing ranges or inventory discrepancy and reason. A self-reported coverage record documents text delivery. It cannot independently establish comprehension.

For the **Bootstrap Completion Report**, give the pinned main SHA, product version, catalog reconciliation, release-path consistency and aggregate result. List each mandatory path with its total lines, actual covered ranges, status and any omissions or repaired truncations. Contiguous confirmed ranges may be merged. Label Tier 1 coverage **fully read**, Tier 2 catalog awareness **topics and reading triggers known**, and Tier 3 **known as references**. Report any additional task-specific reading separately. For a start-link-only request, report readiness after PASS and wait for the user's scope.

### ChatGPT project instruction

The project owner can copy this short instruction into the ChatGPT project settings:

> When a session starts with the Lenovo Boot Selector initial prompt link, open `docs/INITIAL_PROMPT.md` on current GitHub main and follow its Bootstrap Completion Gate. Report the observed coverage before declaring readiness or starting the task.

Do **not** pick an arbitrary backlog item on your own when the user has not provided a scope.

## 3. Authority order

When information conflicts, use this precedence from strongest to weakest:

1. current GitHub `main`, especially executable workflows, tools, and validators;
2. current normative documents `docs/GITHUB_HOWTO.md`, `docs/RELEASE_PROCESS.md`, and `docs/DEVELOPMENT_GUIDELINES.md`;
3. current GitHub Issues including comments and acceptance evidence.

`docs/INITIAL_PROMPT.md` owns the single mandatory bootstrap, `docs/GITHUB_HOWTO.md` GitHub operations, `docs/RELEASE_PROCESS.md` source publication, and `docs/DEVELOPMENT_GUIDELINES.md` development/Work-Path. The new `docs/DEVOPS_OPERATIONS.md` is a cross-system operating overview, not an alternate normative policy.

No previous chat, model memory, handover artifact, local file, or prior source ZIP participates in the authority order. If durable project knowledge is needed for future work but is not represented in GitHub, treat that as an incomplete project record and capture it in the appropriate repository document, Issue/comment, test, workflow, or source change before relying on it.

## 4. User-command semantics

The normal project contract is that user commands such as:

- **“Implementiere …”**
- **“Baue …”**
- **“Baue die nächste Version …”**

mean, unless the user explicitly says otherwise:

**analyze → for confirmed bugs/regressions prove focused RED first → implement → prove GREEN → prepare release-ready candidate → Candidate Preflight → GitHub release → PR/merge → post-release verification → Issue completion.**

Do not ask separately whether the project should be built or published after the user has already clearly said “Implementiere” or “Baue”.

A pure analysis/planning request without build authorization is excluded from this rule.

A **documentation-only/process-guidance implementation** is also excluded from the automatic product build/release interpretation. If the complete repository change is limited to Markdown/process documentation and GitHub Issue metadata, and it does not change product source, tests, workflows, validators, build/release tooling, machine-consumed release inputs, or package contents, then:

- do not assign a product version;
- do not create a Candidate or Release;
- do not create a `work/LBS-*` branch merely because the documentation describes Work-Path behavior;
- do not assign a `dev-path:*` label, because no product implementation path is being selected;
- use one atomic documentation commit directly on freshly verified `main` after inspecting the exact diff.

The **subject matter** of a document does not determine the development path. A small documentation change about Work-Branch policy is still documentation-only work.

**Hard rule:** **No executable source/code change → no `work/LBS-*` branch.** For this rule, executable source/code includes product source, tests, workflows, validators, build/release tools, scripts, and other machine-enforced repository artifacts. Markdown/documentation and GitHub Issue metadata are not source/code. If the complete intended diff contains only documentation/Issue metadata, a Work-Branch is prohibited.

### Engineering design baseline

Use `docs/DEVELOPMENT_GUIDELINES.md` as the canonical design guidance. Favor Clean Code and SOLID with clear responsibility boundaries, cohesive modules, explicit dependencies, and testable behavior. Apply DRY pragmatically: deduplicate the same rule/knowledge/responsibility, not merely similar-looking code. When responsibilities, reasons to change, lifecycles, safety constraints, or failure semantics differ, keep the implementations separate even if limited duplication remains. Prefer small explicit duplication over a false abstraction that couples unrelated concerns.

## 5. Versioning and Issue rules

Version format:

`MAJOR.MINOR.PATCH.HOTFIX`

Before implementation, first apply the documentation-only scope rule above. Only executable/product release work proceeds to version-level and development-path selection.

For **MAJOR and MINOR** product work, follow the persistent work-branch/checkpoint model in `docs/DEVELOPMENT_GUIDELINES.md`.

For **PATCH and HOTFIX**, default to the shortest safe branchless atomic path. Before implementation, perform a brief effort/risk analysis. Escalate to the work-branch/checkpoint model only when that analysis shows the work is likely to be substantial, cross-cutting, migration-heavy, interruption-prone, or otherwise likely to require several recoverable checkpoints. Record the exception reason durably and carry it into the Candidate as `Work-Branch-Reason:`.

During the same pre-implementation analysis, identify the focused validation owner for each changed executable/tooling path. For changed Python validators/release tools/workflow helpers, select the runtime smoke early: prefer the real non-destructive CLI, then an existing focused consumer/test, and only then add a narrow self-test. If a new smoke is required, develop it with the implementation it validates and execute it immediately when runnable; do not postpone smoke-harness design until final Development Completion preparation.

For a normal branchless Patch/Hotfix, do not create a chain of intermediate commits: establish focused RED evidence against the unfixed basis, prepare the complete fix atomically, require focused GREEN plus directly relevant syntax/encoding/determinism checks, then expose one release-ready Candidate. Do not run the full test matrix before every commit; full authoritative validation belongs at the Candidate/Release gates. Reuse permanent validators instead of duplicating their assertions with ad-hoc connector checks.

When a `work/LBS-*` Work-Path is selected, use the established continuation model in `docs/DEVELOPMENT_GUIDELINES.md`: maintain coherent product checkpoints plus exactly one **canonical bounded active Build & Release rolling comment** with verified linked archive history in the Issue; keep an `ACTIVE` heartbeat age no greater than approximately three minutes; retain current recovery facts in that comment and preserve exact prior revisions in the archive chain; use the archive-first owner update contract in `docs/GITHUB_HOWTO.md`; use `WAITING_FOR_GITHUB` only with an exact independently running Actions run; use `BLOCKED_EXTERNAL` for verified external GitHub/service outages; and treat a roughly five-minute stale ACTIVE heartbeat with no running workflow as a stopped interactive stream. Do not create Git commits solely for heartbeat timing. A fresh session must re-read current `main`, the Issue rolling comment, work-branch head and latest product checkpoint before continuing, then directly verify any referenced Actions run.

- **MAJOR:** a relevant GitHub Issue is mandatory.
- **MINOR:** a relevant GitHub Issue is mandatory.
- **PATCH:** a relevant GitHub Issue is mandatory.
- **HOTFIX:** an Issue is optional when the change is a narrow, clearly bounded correction and no existing Issue already covers it.

If a released defect is a direct regression or incomplete implementation of an existing Issue, **reopen the original Issue**, document root cause and Hotfix plan, reassess priority, and close it as `completed` only after the corrective release succeeds.

Open Issues should carry exactly one `priority:*` label. For Issue-backed **product/release implementation**, select exactly one `dev-path:*` label during the pre-implementation path decision; backlog Issues and documentation-only/process-guidance Issues do not require a development-path label. The canonical label taxonomy is defined in `docs/GITHUB_HOWTO.md`.

## 6. Release profiles

There are only two active release profiles:

### `version-only`

Use when product code under `src/**` is unchanged.

Regression requires strict product-source identity to the previous canonical source basis, apart from the deterministically injected version.

### `patch`

Use when product code under `src/**` changes functionally.

The historical `release-architecture` profile has been removed and must not be reintroduced as an active profile.

## 7. Required files for every published version

Every version that is actually published requires, **before the candidate**:

1. the new version in `bin/version.json`;
2. a matching section in `CHANGELOG.md`.

This explicitly includes:

- a pure version bump;
- a `version-only` Hotfix;
- a pipeline/performance measurement;
- a release with no functional product change.

A request for a “Hotfix that only increments the version” therefore technically means at least:

`bin/version.json + matching minimal CHANGELOG.md section`

`tools/prepare_release.py` enforces this contract.

Also keep these fields in `bin/version.json` accurate:

- `protectedFragmentIntent`
- `repositoryDeleteIntent`

The normal value for both is `[]`, but never assume emptiness. For Work-Path Candidate entry, derive both from the exact final reconciled `main...work-head` diff and require exact equality. Any later executable/source/workflow/test/repository-path change or later `main` reconciliation invalidates the evidence and requires recomputation before Candidate exposure. Never hide intentionally changed protected fragments or repository deletions.

## 8. Product safety boundaries

These are hard boundaries and must not be weakened incidentally:

- The tray application runs unelevated.
- Privileged operations use only fixed, allowlisted SYSTEM Scheduled Tasks.
- No arbitrary command text, task names, GUIDs, Boot#### numbers, Device Paths, or other uncontrolled values may cross the privilege boundary.
- Boot changes are **One-Shot Next Boot** only.
- Never permanently mutate `{fwbootmgr} displayorder` or UEFI `BootOrder`.
- Do not introduce an arbitrary custom SYSTEM EXE as a privilege channel.
- Do not add PnP/device-arrival handlers or polling as the USB-detection architecture.
- Do not claim a physical USB→firmware mapping without defensible read-only evidence.
- Preserve BootService, TaskBroker, and Storage boundaries.
- The self-updater remains user-controlled, unelevated, and without automatic download/install behavior.

On security/privilege uncertainty, **fail closed**.

### Test-first defect workflow

For every confirmed bug or regression, follow **failing test first, not failing candidate first**:

1. add the smallest focused permanent regression test that captures the intended corrected behavior;
2. run that test against the current unfixed canonical basis and confirm that it is RED for the expected bug-specific reason;
3. when the work is Issue-backed, record the base SHA, failing test and relevant failure reason in the Issue; for an Issue-less Hotfix, retain equivalent durable evidence in the release/changelog audit trail;
4. only then implement the smallest product fix;
5. rerun the same regression test and require it to be GREEN;
6. run the appropriate broader prechecks before preparing the Candidate.

The RED proof should use the narrowest test/validator environment capable of reproducing the defect against the canonical basis. It does **not** require a Candidate branch or Candidate Preflight.

A Candidate is a **release-ready state expected to pass all mandatory gates**. Do not intentionally publish a known-broken Candidate merely to obtain RED evidence. Candidate failures are reserved for unexpected integration/gate findings; if one occurs, use the existing same-branch correction procedure below.

## 9. Atomic candidate preparation

Normal release entry model:

`1 exact candidate SHA = 1 release branch = 1 PR = 1 merge`

Before exposing a visible branch ref:

1. verify current `main` SHA/tree;
2. prepare all intended file changes completely;
3. create the blobs;
4. create one tree based on the verified `main`;
5. create one candidate commit;
6. inspect the candidate commit/diff once in full;
7. only then create `candidate/v<version>` at that exact SHA.

Do not publish partially assembled intermediate states. The exact Candidate must already be release-ready: all intended implementation, regression coverage, focused RED→GREEN evidence, release metadata and applicable prechecks are complete before the Candidate ref is exposed.

For a Work-Path Candidate, first complete the final **Development Completion and Candidate Entry** contract in `docs/DEVELOPMENT_GUIDELINES.md` on the exact final Work-Branch SHA. Mandatory evidence includes deterministic runtime/audit/baseline checks, exact protected/delete intent, all four permanent validators, relevant focused/native and source-type checks, a direct runtime-binding smoke for changed Python validators/release tools/workflow helpers before the first hosted Development Completion request when applicable, applicable Contract Propagation and Ownership/Change-Impact sweeps, and hosted Windows PowerShell 5.1 evidence on that exact SHA. Use the repository's `.github/workflows/development-completion.yml`: after the final substantive checkpoint, create one tree-identical Work-Branch commit with exactly one `Development-Completion: requested` trailer; that exact request SHA is the frozen/tested Work-SHA. Missing or stale mandatory evidence means `Candidate-Entry: BLOCKED`; it is never `N/A` and Candidate Preflight must not be used as the first runner. Only `Candidate-Entry: PASS` permits Candidate creation. Then remove any legacy `.chatgpt-work/LBS-<github-issue-number>.md` and create a clean current-`main`-parent Candidate commit whose tree exactly equals the cleaned frozen Work tree. If `main` or the Work-Branch changes after evidence was produced, invalidate/recompute affected evidence first. The active rolling Issue comment and verified archive chain remain the cumulative recovery/timing record; checkpoint history must not become Candidate ancestry. After the Candidate is exposed, Candidate/Actions/Release state is authoritative while the same rolling comment continues as the supervision/retrospective ledger.

For normal authorized Work-Path releases, the installed LBS-322 trusted Candidate Entry workflow owns Candidate exposure after exact-SHA Development Completion. Before pushing the tree-identical request, create it unreferenced with `Release-Intent-Comment: <id>` and bind the complete owner-authorized release intent and focused evidence in the existing rolling Issue comment. Follow the [automated contract](DEVELOPMENT_GUIDELINES.md#trusted-automatic-candidate-entry-lbs-322); do not manually expose a competing Candidate or wait for another owner click. A release changing the trusted release authority itself uses the existing manual Work-Path Candidate entry without that trailer. Initial automation publication and real subsequent autonomous proof are distinct evidence.

For normal releases, **never create `release/v<version>` manually**. Only a successful Candidate Preflight may create it.

## 10. Candidate Preflight

`.github/workflows/candidate-preflight.yml` is the release-entry gate.

From v0.6.9.0 onward, one candidate push starts two mandatory paths in parallel on the same exact SHA:

### Linux Candidate Preflight

The `ubuntu-latest` job verifies:

- the exact candidate SHA;
- current `main` as a valid basis;
- the previous canonical source tag;
- deterministic release preparation;
- two byte-identical builds;
- Release/Core/Boundary/Regression;
- exact `protectedFragmentIntent`;
- exact `repositoryDeleteIntent`;
- no change to historical release ZIPs;
- Runtime Closure/build contracts.

It emits `CANDIDATE_PREFLIGHT_SUMMARY=<json>` and writes `preflight/linux`.

### Windows PowerShell 5.1 Gate

The reusable `.github/workflows/windows-powershell51.yml` runs on a fresh GitHub-hosted `windows-2025` runner. It:

- checks out the same exact SHA;
- explicitly verifies Windows PowerShell 5.1;
- deterministically regenerates and checks the runtime;
- runs `tests/Test-WindowsPowerShell51.ps1`;
- emits `WINDOWS_POWERSHELL51_SUMMARY=<json>` with suite totals and timing data;
- writes `preflight/windows-powershell51`.

### Promotion

A separate promotion job depends on both candidate jobs. It revalidates their latest statuses on the same exact SHA, verifies the candidate ref has not moved and current `main` is still an ancestor, then:

1. emits `CANDIDATE_TIMING_SUMMARY=<json>`;
2. writes `preflight/candidate=success`;
3. creates `release/v<version>` at the **same SHA**;
4. explicitly starts `release.yml` through `workflow_dispatch`;
5. deletes the candidate branch.

The explicit dispatch is required because a push performed with `GITHUB_TOKEN` does not reliably trigger a recursive follow-up workflow.

The permanent LBS-20 policy is **always mandatory** for Major, Minor, Patch, and Hotfix releases. The v0.6.9.0 production benchmark kept the complete candidate-to-release cycle at about 90 seconds, so the additional Windows coverage was judged worth the measured critical-path cost. Any later policy change must be explicit, deterministic, tested, and documented.

### Candidate failures

A Candidate failure is an **unexpected validation/integration finding**, not a planned test-first RED step.

For every unexpected Candidate failure, record one primary classification in the rolling Issue ledger: `Development Guideline miss`, `Tooling gap`, `Genuinely Candidate-only`, or `External infrastructure failure`. Record the follow-up action so the same avoidable class is not merely documented and repeated.


If either mandatory candidate job fails:

- there must not yet be a normal release;
- read the exact job log for the cause;
- apply the smallest correction as a fast-forward on the **same candidate branch**;
- do not create a parallel candidate or release branch;
- let the normal push rerun both required paths.

## 11. Release Orchestrator

`.github/workflows/release.yml` is the publication authority.

It first requires:

- successful `preflight/candidate` status;
- successful `preflight/linux` status;
- successful `preflight/windows-powershell51` status;
- current `main` as an ancestor;
- a not-yet-existing target tag.

Then it:

1. captures GitHub-owned `publishedUtc`;
2. builds release + source packages deterministically;
3. performs a second independent build;
4. compares both outputs byte-for-byte;
5. reruns permanent Release/Core/Boundary/Regression gates;
6. derives the exact ZIP/cache-free source commit;
7. adds exactly one new historical release ZIP;
8. creates the publication commit on the release branch;
9. writes release status contexts to the final PR head;
10. creates exactly one PR;
11. creates the annotated source tag;
12. sets `release/tag`;
13. runs the pre-activation verifier and requires `RELEASE_PREACTIVATION_SUMMARY=PASS` while public `main/downloads/latest.json` still points to the previous version;
14. merges the PR and deletes the release branch; this merge is the single atomic public update-pointer activation;
15. performs complete post-release verification using the exact pre-activation evidence.

Historical `downloads/*.zip` files are **immutable**. A release may add exactly one new ZIP; existing ZIPs must not be modified or deleted.

## 12. The eight release gates

The final PR head must have exactly these eight successful release contexts:

- `release/source-integrity`
- `release/core`
- `release/boundary`
- `release/regression`
- `release/package`
- `release/reproducibility`
- `release/history`
- `release/tag`

A green workflow alone is not sufficient evidence; the eight contexts are part of the release contract.

## 13. Aggregated post-release verification

LBS-16 introduced `tools/release_verification.py` to aggregate final verification.

A successful release emits:

`RELEASE_VERIFICATION_SUMMARY=<json>`

The summary confirms, among other things:

- version;
- candidate SHA;
- successful Candidate Preflight;
- final PR head;
- exactly one publication PR;
- PR number and merge commit;
- `main` SHA after merge;
- source tag and source commit;
- 8/8 release gates;
- release ZIP name, size, and SHA-256;
- source ZIP name, size, and SHA-256;
- ZIP-free source tree;
- cache-free source tree;
- candidate branch deleted;
- release branch deleted;
- consistent `downloads/latest.json`;
- consistent published release ZIP;
- successful reproducibility check;
- successful historical ZIP integrity check;
- successful chained pre-activation verification proving the public pointer was not switched before the activation gate passed.

When the workflow is terminal `success` and `RELEASE_VERIFICATION_SUMMARY.result == "PASS"`, use that aggregated data as the verified final facts. Do not reconstruct the same facts again through many redundant connector requests.

If the summary is missing, incomplete, or not PASS, use the full direct post-release verification from `docs/GITHUB_HOWTO.md`.

**Separate Cloudflare Worker result:** GitHub source `RELEASE_VERIFICATION_SUMMARY=PASS` is **not** proof that a separately dispatched Diagnostics Worker deployment/health check succeeded. The trusted Worker run may report `HEALTH_ONLY_PASS`, `DEPLOYED_AND_HEALTHY`, or a failed/blocked outcome. See `docs/RELEASE_PROCESS.md` for the authoritative conditional deployment contract and `docs/DEVOPS_OPERATIONS.md` for hand-offs and incident evidence. Do not claim a Worker result without its actual run.

## 14. Performance and roundtrip rules

Release safety is **never reduced for speed**.

Preferred orchestration:

- batch/parallelize initial reads;
- reuse immutable facts within the same SHA phase;
- prepare changes in one atomic candidate;
- do not poll aggressively;
- observe Candidate Preflight using the Linux summary, Windows summary, and `CANDIDATE_TIMING_SUMMARY` where relevant;
- remember that Linux and Windows candidate jobs run in parallel and promotion waits for both;
- observe the release using a terminal read + `RELEASE_VERIFICATION_SUMMARY`.

Target for a small, conflict-free release when GitHub runners are available: roughly **2–3 minutes of interactive orchestration time**. The measured pipeline itself can be substantially faster.

### Runner queue

If a GitHub-hosted runner has not been assigned after 60 seconds:

- report `EXTERNAL_QUEUE_WAIT`;
- do not cancel the workflow;
- do not retrigger it;
- do not push a no-op commit;
- do not create a second release branch;
- let GitHub continue;
- check terminal state later.

## 15. Release failures and recovery

A failed workflow is not a reason to start an unverified parallel release path.

For a correctable failure before irreversible publication side effects:

- read the exact failing gate/log;
- make the smallest correction;
- keep the intended existing branch/release path;
- do not create duplicate PRs, tags, or parallel release branches.

Executable workflows and `docs/GITHUB_HOWTO.md` take precedence for concrete recovery behavior.

## 16. Tests

The four permanent GitHub gates are:

- `tests/validate_release.py`
- `tests/validate_core.py`
- `tests/validate_boundary.py`
- `tests/validate_regression.py`

`tests/README.md` documents the active test matrix.

Historical validators are stored under `tests-history/` and are not part of active release selection.

### Windows and hardware test evidence

Windows/PowerShell-5.1 tests may be reported as **PASS** only when they were actually executed on Windows.

From v0.6.9.0 onward, the mandatory GitHub-hosted Windows gate executes `tests/Test-WindowsPowerShell51.ps1` on Windows PowerShell 5.1 and therefore counts as genuine Windows contract-suite execution.

It does **not** count as physical Lenovo hardware/UEFI E2E. Final reports must explicitly distinguish:

- automated Linux/GitHub static and release gates;
- GitHub-hosted Windows PowerShell 5.1 contract-suite results;
- physical Lenovo hardware/firmware tests actually executed;
- physical hardware tests that remain outstanding.

## 17. GitHub Issue lifecycle

For this repository, `LBS` is the project-specific Issue/branch prefix. Every newly created non-Epic Issue, including a backlog item not yet authorized for implementation, must have the title `[LBS-<github-issue-number>] <descriptive title>`. Use the actual number returned by GitHub after creation. If Work-Path is selected, use the same number in `work/LBS-<github-issue-number>`. Do not allocate or search for a separate LBS sequence. Historical Issues with older independent LBS IDs remain historical evidence.

**Epic exception:** A genuine Epic is a parent planning/coordination container, not a scoped implementation Issue. Its title starts with `[Epic]` and must not contain an `[LBS-<number>]` identifier. GitHub still assigns its normal Issue number. A concrete child Issue extracted from an Epic is not exempt and must receive its own `[LBS-<github-issue-number>]` title prefix.

**Mandatory Issue-Creation Completion Gate — applies in every fresh or resumed chat, even for backlog-only requests and batch creation:** Follow the verified create/rename/re-read procedure in [GitHub How-To](GITHUB_HOWTO.md#lbs-issue-title-and-branch-naming). For each non-Epic Issue, immediately rename using the returned number, then independently fetch the actual saved Issue and verify the exact canonical prefix and intended title. For an Epic, independently verify the saved `[Epic]` title and absence of a numbered LBS identifier. Do this before creating the next Issue, reporting successful creation, ending the task, or starting implementation. An unnumbered `[LBS]` placeholder is never a completed Issue. If verification fails or is interrupted, reconcile the existing Issue and finish the gate without creating a duplicate; report any unresolved item as incomplete. This gate does not require a development-path decision, build, or release.

**Mandatory native Issue planning status:** apply the [GitHub How-To status contract](GITHUB_HOWTO.md#native-github-issue-planning-status--mandatory) in every fresh or resumed chat. Backlog remains Backlog for discussion, analysis and specification-only updates. On explicit implementation authorization, set and independently verify In progress before substantive work; preserve the existing release and closure gates. Use the qualified LBS-293 owner-command workflow when direct status writes are unavailable; follow the documented manual fallback if necessary rather than pretending a status was changed.

For Issue-backed work:

1. read the Issue before implementation;
2. reconcile state/labels/acceptance criteria with current `main`;
3. document materially important root-cause/scope/migration findings in concise Issue comments;
4. keep the Issue open during implementation;
5. after successful publication and post-release verification, ensure the Issue contains the final version/PR record; for Work-Path work, the terminal `Agent-State: COMPLETED` update of the canonical rolling comment is that record;
6. satisfy and document any **Issue-specific** native, physical hardware, or explicit owner-acceptance requirement before closing; publication alone does not fulfill a pending acceptance gate. Never wait for owner-machine acceptance before publishing or making a technically verified release available through the normal updater. This applies to every Major, Minor, Patch and Hotfix, including corrective releases after failed acceptance. Automated native Windows PowerShell 5.1 and all other mandatory technical gates remain required;
7. only then close it as `completed`. Documentation-only Issues instead follow the verified direct-`main` documentation completion path without a product release.

A release is not successful merely because the Issue was closed; technical release verification comes first.

## 18. Documentation-only changes

A documentation/process-only change that does not alter product code, runtime, release inputs, or release packages does **not** require a product version bump or release.

When safe and conflict-free, it may be committed atomically directly to current `main`. Verify current `main` first and change only the intended documentation files.

## 19. Repository and GitHub language policy

English is the canonical language for **all repository and durable GitHub documentation**.

This includes:

- every tracked `*.md` file, including `docs/**`, `tests/**`, `tests-history/**`, `README.md`, `CHANGELOG.md`, and `downloads/README.md`;
- GitHub Issue bodies/comments, Pull Request descriptions, release notes, and durable development/process documentation;
- new documentation added in future work.

Technical literals remain unchanged when required: identifiers, function/type names, paths, commands, JSON/schema names, status contexts, task names, GUIDs, hashes, version numbers, event/error codes, and exact UI strings intentionally quoted as literals.

Interactive communication with the user is separate from this repository policy: **chat may remain in German while using established English technical terminology**, according to the user's preference.

Do not introduce new German prose into repository/GitHub documentation. When a change establishes a new durable rule, document that rule in English.

## 20. GitHub-only continuity rule

GitHub is the sole durable continuity mechanism for this project. No cross-chat handover document, knowledge ZIP, chat summary, or model memory is required to continue development.

This `INITIAL_PROMPT.md` is the bootstrap entry point for a fresh engineering session. It instructs the agent to reconstruct the current state from GitHub; it does not carry project state itself and does not replace rereading the current normative documents, Issues, workflows, tests, and release metadata.

Any durable finding discovered during interactive work must be recorded in GitHub before future work depends on it. Diagnostic files or chat discussion may provide evidence, but the resulting durable conclusion belongs in the appropriate Issue/comment, documentation, test, workflow, or source change.

## 21. Final report after a release

After complete implementation, report precisely:

- what was implemented;
- target version;
- Candidate/Release run;
- aggregate test results;
- PR;
- final `main` SHA;
- source tag/commit;
- release ZIP size + SHA-256;
- source ZIP SHA-256;
- candidate/release branch cleanup;
- Issue state and any outstanding Issue-specific owner/native/physical acceptance, explicitly distinguishing release publication from final Issue acceptance;
- which native Windows tests were actually executed;
- where a separate Diagnostics Worker verification/deployment was dispatched, its independently verified `HEALTH_ONLY_PASS` / `DEPLOYED_AND_HEALTHY` / failed or blocked outcome, or `pending` / `NOT RUN` / `unknown` when no terminal evidence is available. Do not infer Worker success from source `RELEASE_VERIFICATION_SUMMARY=PASS`.

Do not claim any test, branch, hash, tag, or release fact without direct verification.

## 22. Behavior after this bootstrap

After passing the Bootstrap Completion Gate and reading the sources triggered by the task:

- work according to the reconstructed current repository contract;
- do not ask the user to restate old rules;
- do not use or request a stale project version, prior-chat handover, or remembered project state;
- if the user subsequently says, for example, `Implementiere LBS-XX`, immediately reconcile the Issue and carry out the end-to-end implementation under this process;
- if a new real-world finding changes product knowledge or the durable GitHub/build/release process, record it in the appropriate canonical GitHub artifact so a completely fresh session can recover it without access to this chat.
