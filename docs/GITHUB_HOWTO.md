# GitHub How-To

## Bootstrap for a new chat

The canonical one-line entry point for a completely new chat is `docs/INITIAL_PROMPT.md`. If the user only points to that file, the new chat must execute the complete bootstrap described there and then read this guide and the other current contracts.

When a fresh engineering session takes over development, a build, a Hotfix, or a GitHub release for Lenovo Boot Selector, it must reconstruct the complete current project state from GitHub. No previous chat, handover artifact, model memory, local checkout, or prior source ZIP is required or authoritative.

**Canonical mandatory bootstrap:** Execute **all numbered steps in [Initial Prompt](INITIAL_PROMPT.md#2-bootstrap--always-execute-first)**, including full reads of `docs/DEVELOPMENT_GUIDELINES.md`, `tests/README.md`, `bin/version.json`, and all listed workflows, tools and four validators. Do this **before scope classification**, regardless of whether the later task is documentation-only, Patch/Hotfix fast path, or Work-Path. This document defines **no shorter alternative mandatory read set**.

After bootstrap, reconcile `main` and any relevant Issue/comments/labels. If resuming `work/LBS-*`, inspect its head and the **single bounded active GitHub Issue rolling recovery comment** and its verified archive chain, then independently check cited GitHub Actions runs. Legacy `.chatgpt-work/LBS-*.md` files are not the canonical recovery record. Choose version and implementation path **after** classifying scope. For the cross-system operational map, see [DevOps Operations](DEVOPS_OPERATIONS.md), which does not redefine the underlying GitHub/release contracts.

### Authority order

When information conflicts:

1. current GitHub `main`, including executable workflows/tools;
2. current normative documents `docs/GITHUB_HOWTO.md`, `docs/RELEASE_PROCESS.md`, and `docs/DEVELOPMENT_GUIDELINES.md`;
3. current GitHub Issues and their comments, including recorded acceptance evidence.

Off-repository material such as previous chats, model memory, local files, source ZIPs, or handover artifacts has no authority. If a durable fact is missing from GitHub, capture it there rather than carrying it forward privately.

### Minimum start check before any implementation

Before creating code or release refs, the new chat must be able to answer at least:

- What SHA is current `main`?
- What is the current product version?
- Which Issue or Hotfix scope authorizes the change?
- Is the intended version level Major, Minor, Patch, or Hotfix?
- Which release profile is correct: `version-only` or `patch`?
- Which files are allowed to change functionally?
- Which Candidate/Release gates must end GREEN?
- Which native Windows tests were actually executed and which were only covered statically/in CI?

If any of these fundamentals is unclear, read the repository/Issue first instead of guessing.

## Authority and conflict resolution

The **single precedence** is defined in [Initial Prompt](INITIAL_PROMPT.md#3-authority-order): current executable GitHub `main` contracts first, the appropriate normative GitHub/release/development documents second, and current Issues/comments third. This section is a navigation reference, not a competing authority policy.

Previous chat context is not an authority source. Do not use stale feature branches as development bases merely because they exist.
## Living-document maintenance — mandatory

This operational GitHub guide is a **living project artifact** and must be kept current.

Whenever work reveals a new durable fact about the GitHub integration, repository publishing behavior, release workflow, connector capabilities/limitations, recovery procedure, validation contract or another operational GitHub rule, update `docs/GITHUB_HOWTO.md` in the same workstream as soon as that fact is established.

Likewise, whenever the GitHub integration or its release/operating process is intentionally changed, update this guide so that it describes the new behavior rather than preserving an obsolete procedure.

Do not rely on chat memory or off-repository transition artifacts for such knowledge. Durable GitHub-operating knowledge belongs in this guide or another appropriate GitHub artifact.

When interactive work reveals a durable fact that a future engineering session will need, update the appropriate repository documentation, Issue/comment, test, workflow, or source contract in the same workstream. The continuity test is simple: a fresh session with access only to GitHub must be able to recover the fact.

## Historical completed migration with retained enforcement — LBS-30

The GitHub Release Orchestrator continues to reject arbitrary tracked-file deletions. The unique LBS-30 migration deletes `tests/validate_lbs23_localization.py` **only** when the archived `tests-history/localization-v0.8.0.0.py` has exactly the same Git blob SHA as the previous canonical `origin/main` file. The exact one path is declared in `repositoryDeleteIntent`; any extra deletion remains blocked. All 74 original LBS-13 archives must be retained unchanged. Native localization behavior, fixed-count Contract Propagation and separate Linux/Windows Candidate, four Release/Core/Boundary/Regression and release integrity gates remain mandatory. The assertion mapping lives in `tests/README.md`.

## LBS-125 — bounded post-deployment health checks

The cross-system Worker operational and incident/evidence map is in [DevOps Operations](DEVOPS_OPERATIONS.md). This How-To remains the GitHub operating contract.

After a real Wrangler deploy, the helper `cloudflare/diagnostics-worker/scripts/verify-post-deploy-health.mjs` repeats the entire read-only health contract (including valid HTTP-200 stale fingerprints). It is strictly bounded: five requests, eight seconds each, 2/4/6/8-second delays, 70-second total budget. Invalid health identity or changed upload state blocks immediately. The single pending deployment receipt is finalized using existing success/failure steps; retries do not deploy or access Cloudflare secrets. The unchanged-Worker health-only verification remains unaffected. The helper is part of the deployment dependency fingerprint.

## Conditional Cloudflare deployment outcome (LBS-123)

After every verified product release the trusted Worker workflow checks the latest successful GitHub production deployment receipt plus the live deployment fingerprint. `HEALTH_ONLY_PASS` means no Cloudflare production deployment or deployment-secret consumption; `DEPLOYED_AND_HEALTHY` means the full Worker deployment path succeeded. Never claim Worker deployment from a source Release Orchestrator PASS alone. A drift/malformed/failed receipt must not silently pass as unchanged. This mechanism was introduced in v1.1.1.0; older releases always redeployed.

## Source of truth

- `main` is the canonical development basis.
- `bin/version.json` is the only authoritative release version input.
- GitHub Issues are the only authoritative backlog. Do not maintain a competing local backlog.
- GitHub repository state plus durable GitHub Issues/comments form the complete project continuity record; previous chats and handover artifacts are never required.
- Existing files under `downloads/*.zip` are immutable historical releases.
- The annotated version tag points to the exact ZIP-free source commit.
- `main` after a release points to the merged publication state and therefore also contains the newly added historical release ZIP.
- Source-tag state and post-merge `main` are intentionally not identical.

## User command semantics

When the user says **“Implementiere …”**, **“baue …”** or otherwise explicitly requests implementation, the normal project contract is:

`implement -> build -> test -> GitHub publication -> final verification`

Do not stop after editing source unless the user explicitly says not to build or not to publish.

When the user says **“Github Status”**, verify the complete last relevant release state, not only whether one workflow is green. The status check must cover workflow, PR/merge, tag, `main`, 8/8 release statuses, release-branch cleanup, `downloads/latest.json`, the release ZIP, and the ZIP/cache-free source tag.

## Safety invariants that a GitHub change must not weaken

The following are architectural hard boundaries:

- The tray application runs unelevated.
- Privileged operations use only fixed allowlisted SYSTEM Scheduled Tasks.
- No free command text, arbitrary task names, arbitrary GUIDs, Boot#### numbers, device paths or equivalent generic privileged arguments may cross the privilege boundary.
- Do not introduce a custom SYSTEM EXE/broker.
- Boot selection is a **one-shot Next Boot** operation.
- Never permanently mutate UEFI `BootOrder` or `{fwbootmgr}` `displayorder`.
- Do not add polling or PnP/device-arrival handlers as a shortcut for storage or boot refresh.
- Storage discovery is read-only context. Do not claim an unsupported physical-device-to-firmware-target mapping.
- The updater remains unelevated and must not become a second privileged control channel.
- BootService, TaskBroker, Storage and firmware/BCD boundaries must remain unchanged unless the requested feature explicitly requires a reviewed change there.

## Version and release profile

The version format is four components:

`MAJOR.MINOR.PATCH.HOTFIX`

Historical three-component versions compare as `HOTFIX = 0`.

Before a release:

1. Update `bin/version.json`.
2. Add the corresponding `CHANGELOG.md` section **for every released version**, including a version-only Hotfix or a pure release-performance measurement.
3. Choose the release profile intentionally.
4. If product code under `src/**` is unchanged, use `version-only`. This profile requires strict product-source byte identity to the previous canonical source basis, apart from the injected runtime version.
5. If product code under `src/**` changes functionally, use `patch`.
6. These are the only active profiles. The former `release-architecture` profile was removed in v0.6.6.0 because it encoded a completed one-time AppVersion-template migration and caused misleading profile selection/false positives.

### Mandatory changelog contract

Every version that is actually published must have a matching `CHANGELOG.md` section **before** the candidate branch is created.

This also applies when the requested product change is only “raise the version number”, a version-only Hotfix, or a release-pipeline/performance measurement. In those cases the minimum release diff is:

`bin/version.json + matching minimal CHANGELOG.md section`

Do not interpret “only bump the version” as permission to omit the changelog. `tools/prepare_release.py` enforces this contract and Candidate Preflight will fail before the release branch if the section is missing.

The v0.6.7.1 measurement confirmed this behavior: the first candidate was rejected because only `bin/version.json` had changed; after adding the minimal v0.6.7.1 changelog section, the same candidate branch passed.

### Mandatory language readiness before Candidate exposure

Use **English** for the new changelog heading and release notes, including version-only Hotfixes. The v1.1.6.1 Candidate initially failed when its new notes were written in German; fixing the notes on the Candidate branch was avoidable.

On the **intended candidate tree, before creating/pushing a `candidate/v*` ref**, run:

```bash
python3 -B tools/pre_candidate_language_check.py --root .
```

Only proceed after `PRE_CANDIDATE_LANGUAGE_RESULT=PASS`. The check is read-only, requires the first `CHANGELOG.md` version heading to match `bin/version.json`, requires a nonempty release-note bullet, inspects the new section for German wording, and reruns the permanent repository Markdown-language validator. Correct failures in the unreferenced candidate tree and rerun before exposing the branch. For an issue-less version-only Hotfix, a standard valid note is: `- Increase the release version only; no functional changes.`

`tools/candidate_preflight.py` and `tools/prepare_release.py` also invoke this check fail-closed before expensive builds or generated file mutations; these are independent defensive checks **after** Candidate creation and cannot by themselves prevent a direct API client from creating a Candidate ref. The pre-exposure requirement remains mandatory for all Fast-Path operators. The checker is heuristic for natural language; it does not certify every possible English/German sentence.

## Fresh-worktree rule

Build and validation must operate from a fresh, known repository state based on current `main`/the intended release head.

Do not silently fall back to an old local source ZIP when GitHub access is inconvenient.

For Python release tooling use no-bytecode mode:

- `python -B ...`
- `PYTHONDONTWRITEBYTECODE=1` for child processes/workflows

The exact source tag must contain neither ZIP files nor `__pycache__`/`.pyc` artifacts.

## Runtime module closure — template is the single source of truth

Lenovo Boot Selector is modular in source but published as a deterministic single-file PowerShell runtime.

From v0.6.5.0 onward, the ordered `# @include <path>` markers in `src/App/LenovoBootSelector.template.ps1` are the **only runtime-module registry**. `tools/build_runtime.py` discovers the include list directly from the template; there is no second static `INCLUDES` list to keep in sync.

For every new runtime module:

1. add exactly one `# @include <path>` marker at the intended position in the template;
2. ensure the path is a relative `src/**/*.ps1` file and exists;
3. run the runtime builder/preflight.

The builder fails on duplicate markers, unsafe/invalid paths, missing files, unresolved include markers or an unresolved version token.

### Why this rule exists

The first v0.6.3.0 publication attempt (GitHub Actions run #17) failed because `UpdateTransport.ps1` existed in the template but was omitted from the former static `tools/build_runtime.py::INCLUDES` registry. v0.6.5.0 removes that double bookkeeping entirely.

## Pre-publication validation

Validation before Candidate exposure is **development-path specific**.

### Branchless Patch/Hotfix fast path

Use the lightweight atomic contract defined in `docs/RELEASE_PROCESS.md` and `docs/DEVELOPMENT_GUIDELINES.md`:

- prove the focused bug/regression RED→GREEN when applicable;
- run directly relevant syntax/parser/encoding/determinism smoke checks;
- verify version/changelog/release metadata and inspect the complete Candidate diff;
- do not create a chain of local/full-matrix commits merely to imitate Candidate Preflight.

For this deliberately lightweight path, Candidate Preflight is the first authoritative full repository integration matrix unless another explicit release contract makes a pre-Candidate check mandatory.

### Work-Path

For `work/LBS-*`, the final exact Work SHA must satisfy the mandatory Candidate Entry contract below. That contract includes deterministic runtime/audit/baseline, all four permanent validators, intent equality, relevant focused/native/source-type checks, propagation/ownership sweeps when applicable, and hosted Windows exact-SHA evidence.

A missing mandatory Work-Path capability is `BLOCKED`; it is not permission to fall back to Candidate as the first runner.

### Common release facts

GitHub owns the canonical `publishedUtc`; any local timestamp is provisional only.

If Windows/PowerShell tests have not actually been executed on Windows, never report them as passed. Static/source-contract coverage is not a substitute for a Windows pass. A GitHub-hosted Windows PowerShell 5.1 run is a real Windows test run for the contract suite, but it is **not** Lenovo hardware/UEFI E2E and must be reported separately from physical-machine acceptance.

### Work-Path Candidate Entry operational rule

For any `work/LBS-*` release, the detailed Candidate-entry contract in `docs/DEVELOPMENT_GUIDELINES.md` is mandatory.

Before implementation of changed executable/tooling paths, establish the focused validation owner. For changed Python validators/release tools/workflow helpers, select the runtime path early; prefer the real non-destructive CLI, then an existing focused consumer/test, and create a new self-test only when neither exists. A new self-test belongs with the implementation it validates and should be executed immediately when runnable.

For normal authorized Work-Path releases after LBS-322 is installed, use the [trusted automatic Candidate Entry contract](DEVELOPMENT_GUIDELINES.md#trusted-automatic-candidate-entry-lbs-322). Record explicit focused, language, runtime-smoke and ownership decisions before pushing the final tree-identical request. The trusted default-branch workflow performs the post-qualification checks, updates the canonical ledger, creates the exact Candidate and explicitly dispatches Candidate Preflight. Do not manually create a competing Candidate. The existing manual steps below remain the fail-closed bootstrap/authority-change path and are also the required evidence checklist for automation.

Operationally:

1. freeze the intended final Work-Branch SHA;
2. verify that the focused validation plan was executed during implementation; do not postpone constructing required Python smoke infrastructure until this final stage;
3. before the first hosted Development Completion request, directly execute/reconfirm the changed Python validator/release-tool/workflow-helper runtime path when applicable; syntax/AST/import-only checks do not satisfy this runtime-binding smoke;
4. produce all mandatory Candidate-entry evidence on that exact SHA;
5. run the Contract Propagation Sweep when test/validator/workflow contracts changed;
6. run the Ownership/Change-Impact Matrix when responsibility ownership moved;
7. derive and verify protected/delete intent from the exact final reconciled diff;
8. require hosted Windows PowerShell 5.1 evidence on the exact final Work SHA;
9. re-read `main` and Work-Branch head after the checks;
10. update the Issue rolling comment with an explicit `Candidate-Entry: PASS|BLOCKED` block;
11. expose Candidate only when the block is PASS.

For mandatory evidence, unavailable tooling is **BLOCKED**, not `N/A`. `N/A` is valid only when a check is genuinely not applicable to the change and the reason is recorded.

Do not use Candidate Preflight as the first executor of a missing mandatory Development Completion check.

#### Starting Development Completion from a connector-only session

The canonical implementation is `.github/workflows/development-completion.yml`.

After the intended Work tree is complete and all release metadata/generated artifacts are synchronized:

1. re-read current `main` and reconcile the Work tree;
2. confirm that any required Python runtime smoke was already designed with the implementation and that a newly created smoke was executed when it was introduced; this final step is a reconfirmation, not the normal time to invent the harness;
3. if changed Python validators/release tools/workflow helpers are part of the tree, run/reconfirm a direct focused runtime smoke that reaches each changed execution path; record the exact command/test and PASS result. `py_compile`, AST/source inspection, or import-only success is not enough to catch runtime binding/order failures;
4. persist the last substantive Work-Branch checkpoint;
5. create one new commit with **the identical tree** and the exact trailer `Development-Completion: requested`;
6. advance the same `work/LBS-<github-issue-number>` ref to that request commit;
7. observe the resulting `Development Completion` Actions run for that exact SHA;
8. require terminal PASS, `DEVELOPMENT_COMPLETION_SUMMARY=<json>`, and `development-completion/gate=success`;
9. require the summary/status Main SHA to remain current and the Work-Branch head to remain the tested SHA;
10. record the run ID, summaries, totals, timings and Candidate Entry block in the rolling Issue ledger.

For the automatic route, create the unreferenced request with the additional exact `Release-Intent-Comment: <id>` trailer, update and independently read back the owner-authored structured release intent in the existing rolling comment, then advance the Work ref. The hosted handoff, not an interactive agent, owns steps 7–10 and Candidate creation. No direct `workflow_dispatch` action is required on the normal successful path. Ordinary checkpoint pushes intentionally produce only a skipped Development Completion run because they lack the request trailer. Requests without the release-intent trailer remain legacy/manual and never cause automatic publication.

Since v2.0.0.21 the trusted Candidate Entry run itself owns the dependent observer job. The previous downstream workflow_run observer did not start for the actual bot-dispatched v2.0.0.20 Candidate, Release or Worker runs. GitHub documents token-trigger restrictions and workflow_run depth limits (https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow and https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflow_run); the specific internal suppression rule is not exposed by the run history. Do not rely on recursive completion events to persist terminal release evidence. The direct job receives the exact Candidate SHA through validated job output, observes existing runs for at most 2400 seconds, and has no contents/actions write authority. The standalone release-handoff-observer.yml is now owner-only workflow_dispatch recovery on main with the exact existing run ID; it does not dispatch or publish a release.

The first v2.0.0.22 combined acceptance request under LBS-327 produced a complete PASS JSON summary but failed afterward with an invalid JSON transport response; the exact commit status remained pending. The second exact-tree request failed its native LBS-200 fixture and both missing success-only aggregate artifacts masked the upstream disposition. Since the corrective v2.0.0.22 release, Development Completion publishes pending and terminal status through a bounded reconciliation helper. GitHub documents reverse-chronological status history (https://docs.github.com/en/rest/commits/statuses#list-commit-statuses-for-a-reference). Verify the new exact context, state, description and run target against the previously confirmed pending identity and combined-status view; never infer ordering from numeric status IDs or blindly replay a POST. Preserve an available failed aggregate summary as an exact run/attempt artifact, and require successful artifact upload before terminal success publication. Candidate Entry rejects known terminal non-success before accessing success evidence. Missing, stale or conflicting evidence still blocks. The actual original transport cause and intermittent WinForms timeout cause remain unconfirmed; isolated injected failures establish the defensive contract, not provider fault attribution.

If any correction changes the Work tree or moves the Work head after a gate attempt, previous evidence is stale. Persist the correction, create a fresh tree-identical request commit, and rerun.

Candidate Preflight independently enforces the successful exact Work-SHA status plus its bound Main SHA and exact Work/Candidate tree equality.

When a test contract changes, explicitly search active repository contracts for stale suite names, total markers, expected counts, aggregate keys, wrappers, hosted parsers, permanent validators and test inventory references before declaring Candidate Entry PASS.

When an automated transformation touches executable/machine-consumed files, inspect the exact diff and per-file change volume before checkpointing. An unexpectedly large or structurally unrelated delta is a hard stop; rebuild the affected file from a verified basis instead of incrementally repairing an untrusted transformation.


### Test-first bug/regression rule: failing test first, not failing candidate first

For a confirmed bug or regression, establish the regression contract **before changing the product code**:

1. add a focused permanent regression test that expresses the corrected behavior;
2. execute that test against the current unfixed canonical basis and verify that it fails for the expected bug-specific reason;
3. record the RED evidence durably when applicable: base SHA, test/validator and relevant failure reason belong in the active Issue for Issue-backed work; an Issue-less Hotfix must retain equivalent evidence in its changelog/PR/release audit trail;
4. implement the smallest fix;
5. rerun the same test and require GREEN;
6. complete the applicable broader prechecks before creating the Candidate.

The RED run should use the narrowest available test or validator harness capable of reproducing the defect against the canonical basis. A materialized canonical basis or focused local/container check is sufficient when it executes the relevant contract. The purpose is to prove that the new regression test detects the old defect, not to make the release pipeline fail.

**Do not intentionally create or push a known-failing `candidate/v<version>` to collect RED evidence.** Candidate branches are release candidates: they are exposed only after implementation, focused RED→GREEN proof, release metadata and applicable prechecks are complete, and all mandatory Candidate gates are expected to pass.

An unexpected Candidate Preflight failure is still handled by the normal same-branch fast-forward correction process; this exception does not convert Candidate Preflight into a test sandbox.

## Candidate-tree preflight before release branch creation

From v0.6.5.0 onward, a product release enters GitHub through a temporary **`candidate/v<version>`** branch, not directly through `release/v<version>`. The Candidate is a release-ready state whose mandatory gates are expected to pass; it is not used for deliberate RED test runs.

From v0.6.9.0 onward, the exact candidate SHA is validated by two mandatory jobs that run in parallel after the candidate push:

1. **Linux Candidate Preflight** on `ubuntu-latest`:
   - verifies candidate branch/version pairing and current `main` ancestry;
   - checks that the target release branch/tag do not already exist;
   - materializes the immediately previous canonical source tag as the regression basis;
   - runs `tools/candidate_preflight.py`;
   - performs deterministic preparation and two byte-identical provisional builds;
   - runs Release/Core/Boundary/Regression;
   - validates protected-fragment intent and repository-delete intent;
   - rejects any pre-publication modification of historical `downloads/*.zip`;
   - writes `preflight/linux` on the exact candidate SHA.
2. **Windows PowerShell 5.1 Gate** through `.github/workflows/windows-powershell51.yml` on a fresh GitHub-hosted `windows-2025` runner:
   - checks out the same exact candidate SHA;
   - explicitly verifies Windows PowerShell 5.1;
   - deterministically regenerates/checks the runtime;
   - runs `tests/Test-WindowsPowerShell51.ps1`;
   - emits `WINDOWS_POWERSHELL51_SUMMARY=<json>` with parser/suite totals and setup/runtime/test/total timings;
   - writes `preflight/windows-powershell51` on the exact candidate SHA.

A separate **promotion job** has `needs` dependencies on both jobs. It may create `release/v<version>` only if both jobs are successful, the latest `preflight/linux` and `preflight/windows-powershell51` statuses are successful on the same exact SHA, the candidate branch still points to that SHA, and current `main` is still an ancestor. Only then does it write `preflight/candidate=success`, create the release ref, explicitly dispatch `release.yml`, and delete the temporary candidate branch.

The promotion job also emits `CANDIDATE_TIMING_SUMMARY=<json>`. It records Linux/Windows queue and execution durations, Windows setup/runtime-preparation/test timings, total time until both candidate gates are complete, and whether Linux or Windows owned the candidate critical path.

The explicit dispatch is required because GitHub deliberately prevents a normal push performed with `GITHUB_TOKEN` from recursively starting another workflow. `workflow_dispatch` is the supported handoff. If dispatch fails, promotion overwrites `preflight/candidate` to failure and deletes the just-created release branch again.

The Release Orchestrator independently requires successful `preflight/candidate`, `preflight/linux`, and `preflight/windows-powershell51` statuses on the exact release SHA and also verifies that current `origin/main` remains its ancestor. A manually created, stale, or partially validated release branch therefore fails closed.

The Windows workflow also supports manual `workflow_dispatch` runs for benchmark/retest purposes. Manual runs do not count as a candidate gate and must not be reported as firmware/hardware E2E.

The hosted Windows Candidate policy is **always mandatory** for Major, Minor, Patch, and Hotfix releases.

The first production benchmark was v0.6.9.0. Its Windows runner reported Windows PowerShell 5.1.26100.33438 with 46/46 parser checks and 174/174 functional contract checks. The Windows job took about 25.0 seconds total (about 12.7 seconds setup, 1.3 seconds runtime preparation, and 10.9 seconds test execution). Linux Candidate Preflight completed in about 4 seconds. Because both ran in parallel, the Windows gate owned the candidate critical path and added about 27.8 seconds relative to Linux completion. The complete candidate-start-to-release-complete cycle was about 90 seconds, still comfortably inside the project's roughly 2–3 minute orchestration target.

Based on that measured critical-path impact and the additional Windows-specific coverage gained on every release, the gate remains mandatory for all version levels. Future timing data continues to be emitted by `CANDIDATE_TIMING_SUMMARY`; changing this policy requires an explicit, tested, documented release-process change.

If either candidate gate fails unexpectedly, **no release branch exists yet**. Keep the same `candidate/v<version>` branch, apply the minimal fast-forward correction, and let the normal push rerun both mandatory paths. Do not create a parallel candidate or release branch. Do not manufacture such a failure as part of normal test-first evidence.

For every unexpected Candidate failure, update the rolling Issue ledger with exactly one primary classification:

- `Development Guideline miss`;
- `Tooling gap`;
- `Genuinely Candidate-only`;
- `External infrastructure failure`.

Then record the corrective action. Guideline misses require a process/permanent-contract hardening action; tooling gaps require a linked tooling/automation Issue; genuinely Candidate-only findings require a reason why no pre-Candidate check could evaluate them; external failures must not be counted as repository correctness failures.


### Protected-fragment intent is release-specific

`bin/version.json` carries `protectedFragmentIntent`, an explicit list of protected fragment keys intentionally changed by that version.

For Work-Path Candidate entry, derive the declaration from the **exact final reconciled diff** before Candidate exposure. Re-read current `main`, compute the actual protected-fragment change set for the final Work-Branch state, and require exact set equality:

`actual protected changes == protectedFragmentIntent`

Undeclared protected changes fail. Stale/extra declarations fail. An empty list is valid only after the exact final diff proves the actual set is empty.

Any later executable/source/workflow/test change that can affect the protected diff, or any later `main` reconciliation, invalidates the evidence and requires recomputation before Candidate entry.

Candidate Preflight independently repeats the authoritative release-entry calculation against the immediately previous canonical source tag.

The former permanent `INTENTIONALLY_CHANGED_FROZEN` bypass is removed. A function that was intentionally changed in an earlier release is fully protected again in the next release.

### Repository deletion intent

`bin/version.json` also carries `repositoryDeleteIntent`.

For Work-Path Candidate entry, derive it from the same exact final reconciled diff used for protected-fragment intent and require exact set equality. Any later repository-path change or `main` reconciliation makes the evidence stale and requires recomputation.

Candidate Preflight independently compares all repository deletions against this exact list and rejects undeclared or stale deletion intent. Historical release ZIPs may not be changed by the candidate at all.

The GitHub Release Orchestrator remains the authoritative second backstop and reruns the server-side release gates; Candidate Preflight reduces avoidable publication attempts but never replaces final GitHub verification.

## Canonical publication model

For a product build:

`1 exact candidate SHA = 1 release branch = 1 PR = 1 merge`

Entry branch:

`candidate/v<version>`

Promoted publication branch, created automatically only after GREEN:

`release/v<version>`

The candidate branch is temporary and is deleted by the Candidate Preflight workflow after successful promotion. Do not manually create `release/v<version>` for a normal product release and do not manually add the new historical release ZIP. The Release Orchestrator builds and adds it.

The persistent `.github/workflows/release.yml` is the publication authority. There is intentionally no version-specific workflow, no helper source branch, no Base64 patch transport, no separate PR workflow and no required post-merge finalizer.

## What the Release Orchestrator is expected to do

A successful release run should, in substance:

1. Check out the one release branch.
2. Capture one GitHub-owned UTC publication timestamp after the hosted runner starts.
3. Recreate generated runtime/audit/release state.
4. Build release and source packages.
5. Perform a second independent rebuild and compare outputs byte-for-byte.
6. Run the permanent release/core/boundary/regression gates.
7. Derive the exact ZIP-free source commit without creating a source helper branch.
8. Verify that the source commit contains no ZIP/cache artifacts.
9. Add exactly one new historical release ZIP while leaving all older ZIPs byte-unchanged.
10. Commit the publication state to the release branch.
11. Write successful release-status contexts onto the final PR head.
12. Create exactly one PR.
13. Create the annotated source tag only after the PR exists and all preceding gates passed.
14. Add the tag status gate.
15. Run `tools/release_pre_activation.py` and require `RELEASE_PREACTIVATION_SUMMARY=PASS` while public `main/downloads/latest.json` still advertises the previous version and the staged PR head already contains the verified new pointer/ZIP.
16. Merge the PR and delete the release branch. This single merge is the atomic public update-pointer activation.
17. Verify the merged `main` publication metadata.
18. Run the integrated post-release verifier with the exact pre-activation evidence and emit one `RELEASE_VERIFICATION_SUMMARY=<json>` line plus the GitHub Job Summary.

## Orchestration efficiency

For connector-supervised releases, optimize the **number of orchestration roundtrips**, not the depth of validation.

Use phase snapshots:

1. **Preparation snapshot:** read current `main` SHA/tree, implementation Issue, version and all files required for the planned change in one batched/parallel read where technically possible. Reuse that snapshot while its base SHA remains current.
2. **Patch/Hotfix focused validation:** for the normal branchless path, run the bug-specific RED regression against the unfixed canonical basis, then require that same regression GREEN after the fix. Add only source-type smoke checks that protect distinct risks (for example Python syntax, PowerShell parser/encoding/BOM, deterministic generated-output checks). Do not run or reconstruct the full repository matrix before every intermediate Git object.
3. **Atomic candidate preparation:** create all intended blobs, one tree and one candidate commit; inspect that commit once before exposing `candidate/v<version>`. For a normal Patch/Hotfix, avoid file-by-file visible implementation commits.
4. **Candidate observation:** perform one initial run lookup. Do not tight-poll. When the run is terminal, read run/jobs/logs together where possible and consume `CANDIDATE_PREFLIGHT_SUMMARY=<json>`.
5. **Release observation:** after dispatch, avoid re-reading unchanged candidate facts. On terminal success, consume the single `RELEASE_VERIFICATION_SUMMARY=<json>` emitted by the Release Orchestrator.
6. **Issue completion:** use the verified summary for the release facts, record the final release evidence, and close the Issue only after any required post-publication owner acceptance is recorded. Do not delay publication for owner acceptance. Do not repeat individual PR/tag/status/latest/ZIP/source-tree reads merely to reconstruct facts already verified in the summary.

`tools/release_pre_activation.py` is the public-pointer activation gate. Immediately before merge it proves that the old public pointer is still live, the staged new pointer/ZIP/tag are internally consistent, Base Main has not moved, the PR is still open/unmerged, and all 3/3 Candidate plus 8/8 release contexts are GREEN. It emits `RELEASE_PREACTIVATION_SUMMARY=<json>`.

`tools/release_verification.py` performs the complete server-side post-release aggregation after the merge. It requires the exact pre-activation PASS evidence, then verifies the merged PR, exactly one publication PR, 8/8 release statuses, all 3/3 candidate statuses (`preflight/candidate`, `preflight/linux`, `preflight/windows-powershell51`), annotated source tag/commit, ZIP-/cache-free source tree, the now-live `downloads/latest.json`, published release ZIP size/hash, candidate/release branch cleanup and the prior reproducibility marker.

The structured summary is an **aggregation of completed checks**, not a replacement for them. If the workflow is not terminal success, the summary is missing, `result != PASS`, or a requested fact is absent, fall back to the full direct post-release checklist below.

The practical target for a small conflict-free patch, once code is ready and runners are available, is roughly **2–3 minutes of interactive orchestration**, while GitHub still executes all existing gates.

### Avoid duplicate validation

Once a behavior/invariant has a permanent executable owner, call that test or validator instead of rebuilding the same proof with connector-side string searches. An additional test is justified only when it covers a distinct layer or failure mode.

In particular:

- prefer an existing Functional Core/native/integration test over a new issue-specific validator that only mirrors it;
- avoid exact prose/punctuation assertions for human documentation unless tooling genuinely consumes that exact text;
- do not manually repeat catalog parity, runtime closure, protected-fragment or other checks already owned by permanent validators;
- do not re-verify fields individually after a successful aggregate Candidate/Release summary unless investigating an inconsistency.

## The eight release status gates

A fully accepted release has exactly these successful contexts on the final PR head:

- `release/source-integrity`
- `release/core`
- `release/boundary`
- `release/regression`
- `release/package`
- `release/reproducibility`
- `release/history`
- `release/tag`

A green workflow is important, but the final acceptance check should also verify these 8/8 statuses directly.

## Runner queue policy

After a release push, allow at most 60 seconds for a GitHub-hosted runner assignment during interactive supervision.

If after 60 seconds the run is still `queued` with no runner:

- report `EXTERNAL_QUEUE_WAIT`;
- do not cancel the workflow;
- do not retry it;
- do not push another no-op commit;
- do not create a second release branch;
- let GitHub continue autonomously.

A later **Github Status** check must verify the terminal result.

For broader GitHub/service write outages, use `Agent-State: BLOCKED_EXTERNAL` in the rolling ledger when the comment path remains writable. Preserve the last confirmed SHA/state, avoid rapid retries/no-op writes, and resume only after write capability is independently confirmed. If Issue-comment writes are also unavailable, do not claim a heartbeat was persisted; record the outage immediately when writes recover. Retain outage duration in raw wall-clock history but exclude it from normalized repository-process performance metrics.


## Recovery after a failed release run

A failed workflow run does **not** automatically mean a new release branch/version is required.

If the run fails before PR/tag/publication side effects:

1. Read the failing job log and identify the exact gate.
2. Keep the same `release/v<version>` branch.
3. Apply the minimal correction as a fast-forward commit on that branch.
4. Let the normal branch push trigger the next workflow run.
5. Do not manually rerun the failed job if a code correction is required.
6. Do not create a parallel release branch or duplicate publication path.

The project invariant is **one release branch / one PR / one merge**, not necessarily one workflow-run attempt.

Multiple workflow runs on the same release branch are acceptable during correction. There must still be exactly one successful publication PR, one source tag and one merge.

### v0.6.3.0 verified recovery example

- Run #17 failed during release preparation because the new runtime module was missing from `tools/build_runtime.py::INCLUDES`.
- It failed before PR/tag/release publication.
- The same `release/v0.6.3.0` branch was fast-forwarded with the build-closure fix.
- Run #18 succeeded.
- Exactly one publication PR (#28), one `v0.6.3.0` tag and one merge were produced.

### v1.5.17.0 verified recovery after PR/tag creation (LBS-233)

The original [release run 45398684565](https://github.com/SaschaP1980/LenovoBootSelector/actions/runs/45398684565) failed before activation: the combined-status response omitted `release/tag` even though a later exact-head read returned all eight successful contexts. Delayed visibility is consistent with the evidence; its precise cause is unproven. Main and the public pointer were unchanged, but the publication PR and annotated source tag already existed.

Do not blindly rerun the normal orchestrator in this state: it rejects an existing tag. Do not replace the tag, recreate the PR, publish a parallel release, or merge merely because a later status read is green.

With explicit owner continuation, [one-shot recovery run 45400486677](https://github.com/SaschaP1980/LenovoBootSelector/actions/runs/45400486677) used an isolated operations-only ref, not another release branch. It pinned the existing main, candidate, final PR head, work SHA, tag object and source commit; rebuilt both packages twice at the original publication timestamp; matched the original hashes, sizes, source tree and full PR tree; verified historical ZIP integrity and reran the permanent validators. The unchanged canonical pre-activation helper rejected an intentionally wrong base before passing on the exact real base. Only then did it squash-merge the existing PR with a head-match guard, remove the existing release/work refs, run the unchanged final verifier, dispatch the trusted Worker workflow and remove the temporary recovery ref. The original tag and publication content were preserved. Final verification and the separate [Worker health-only run](https://github.com/SaschaP1980/LenovoBootSelector/actions/runs/45400560863) both passed. Full evidence: [LBS-233 rolling recovery record](https://github.com/SaschaP1980/LenovoBootSelector/issues/233#issuecomment-7131798548).

This is a verified historical recovery, not a generic executable resume feature or authorization to bypass a gate. Any future recovery must reconcile its own exact state, preserve immutable artifacts, fail closed on mismatches, and obtain fresh canonical pre-activation and final-verification evidence.

### v2.0.2.0 verified recovery and bounded status readback (LBS-337 / LBS-340)

The [original release run 48329565344](https://github.com/SaschaP1980/LenovoBootSelector/actions/runs/48329565344) failed at pre-activation with the same missing `release/tag` context as LBS-233. A later exact-head read returned all eight successful contexts. Delayed visibility is consistent with the evidence; the provider's internal cause is not established. The owner-authorized [recovery run 48331037678](https://github.com/SaschaP1980/LenovoBootSelector/actions/runs/48331037678) reconstructed both packages at the original timestamp, matched their hashes and sizes and both exact trees, reran the permanent validators, rejected a wrong base, passed canonical pre-activation, merged existing PR #339 and passed final verification. Original tag and publication content were preserved; temporary recovery, work and release refs were removed. The [Worker health-only run 48331142402](https://github.com/SaschaP1980/LenovoBootSelector/actions/runs/48331142402) independently passed.

LBS-340 adds a bounded read-only retry to `tools/release_pre_activation.py`: at most six exact-commit combined-status reads, with two seconds between incomplete valid responses. Only absent required release contexts may trigger another read. Explicit non-success of any observed required context, wrong/missing SHA, malformed rows, duplicate required contexts or API errors fail immediately. A single fresh complete response must pass the unchanged eight-context validator; never combine partial responses or manufacture status evidence. Exhaustion fails closed. Candidate and final post-release checks remain strict; no automatic publication retry, tag replacement, PR recreation or automatic post-PR/tag recovery is introduced. The permanent pre-activation self-test reproduces the delayed context and covers exhaustion, non-success and invalid evidence.

## Post-release verification checklist

Do not declare a release complete until all relevant items are verified:

1. Release workflow is terminal `success`.
2. Exactly one publication PR exists and is merged.
3. `main` points to the expected merge result/publication state.
4. Final PR head has 8/8 successful release contexts.
5. The annotated `v<version>` tag exists.
6. The tag resolves to the intended exact source commit.
7. The source commit contains no `.zip`, `__pycache__` or `.pyc`.
8. `downloads/latest.json` has the expected version, tag, file, SHA-256, size and GitHub-owned publication timestamp.
9. The new historical release ZIP exists.
10. Previously published ZIPs are unchanged.
11. The release branch has been deleted.
12. Only after this should the corresponding implementation Issue be closed as `completed`.
13. For Issue-backed work, record the final release/version/PR result in the Issue before closing it. For Work-Path work, update the canonical rolling recovery comment to its terminal `COMPLETED` state instead of adding a redundant second completion comment.
14. If the release is a corrective Hotfix for a reopened Issue, close it only after the Hotfix itself is published and verified.
15. Candidate branch cleanup is confirmed.

From v0.6.7.0 onward, `RELEASE_VERIFICATION_SUMMARY` verifies items 2–11 and 15 together inside the same authoritative Release Orchestrator. For normal interactive supervision, one terminal workflow/log read of a `result=PASS` summary is sufficient evidence for those aggregated facts; do not issue redundant connector reads for each field. Item 1 (terminal workflow success) is still checked directly. Issue closure remains a separate explicit action.

## GitHub Issues / backlog discipline

GitHub Issues are the backlog and the canonical implementation/audit trail for planned product work.

### Native GitHub Issue planning status — mandatory

Use the native GitHub Issue planning status (the dropdown beneath the Issue title), not an additional status label, a Project-only field, or the open/closed state as a substitute. The status is a lifecycle indicator, not implementation authorization or release evidence.

- **Backlog:** new, unapproved or planning-only work, including discussion, analysis, design proposals, acceptance-criteria refinement and Issue/comment updates. Do not advance it merely because an agent reads, discusses or edits the specification. If an Issue is already in active implementation, a subsequent discussion does not return it to Backlog.
- **In progress:** immediately when the owner explicitly authorizes implementation of that Issue (for example, "Implementiere Issue #181"), before substantive implementation work, irrespective of Fast-Path, Work-Path or documentation-only Issue classification. Reconcile this status on resume. A pause, failed test, running GitHub gate or interrupted chat does not itself return authorized work to Backlog.
- Respect GitHub's automatic lifecycle transitions, including In review for a linked PR ready for review, without treating them as proof of owner acceptance. Keep the Issue open until the existing release/documentation completion and applicable acceptance gates are satisfied. Closing as completed sets Done; do not choose Done early. Reopening for authorized corrective implementation requires In progress again. Do not use Not planned or Duplicate without the corresponding established disposition.
- Set and independently re-read the actual persisted native status after each required transition. When creating a planning-only Issue, verify Backlog alongside the mandatory title/metadata gate. Do not use assignment, dummy PRs, labels, or speculative status values to simulate a missing native status-write capability.
- The GitHub REST API supports the `status` field on Issue creation/update; an authorized status-capable client can use the native status parameter. Prefer a supported direct status write if available. The current ChatGPT GitHub connector can read raw Issue status but does not expose a status write parameter (verified 2026-11-29). LBS-293 provides the narrowly scoped [native Issue status command workflow](../.github/workflows/issue-status.yml) as the only approved automation fallback; it is not a general API proxy. Read the current status first; if already correct, no mutation is necessary.
- For explicitly authorized implementation, post exactly `/lbs-status start` as a new top-level comment on the target open Issue. For explicitly authorized return to planning, post exactly `/lbs-status backlog`. These commands are operative, not illustrative when posted alone. Normal discussion and specification comments must not contain a standalone command. Never send a backlog command merely because a chat stops. Never post either command on a different Issue or use it for Done, review, reopening or closure.
- The default-branch workflow accepts only newly created exact commands authored by the fixed repository owner (verified login, numeric identity and OWNER association). The handler re-fetches the comment and current Issue, enforces freshness (15 minutes), rejects edited comments, reruns, unexpected sources, closed Issues and PRs, and permits only Backlog to In progress or In progress to Backlog, plus an idempotent already-correct status. Only the status field is PATCHed using the ephemeral repository token with issues: write and checkout-only contents: read. No PAT, arbitrary command execution, general repository mutation or user-provided executable ref. Per-Issue Actions concurrency serializes workflow commands; it cannot serialize simultaneous manual GitHub changes. Avoid concurrent manual edits during execution. The fresh source check and read-back detect drift but the REST endpoint is not a compare-and-swap transaction.
- Before first use, require actual post-publication connector-comment trigger qualification in LBS-293. Live token qualification on a disposable Issue proves the API permission but does not by itself prove event delivery. For every command, identify the exact new comment ID and corresponding Actions run. Require terminal success and `ISSUE_STATUS_RESULT` PASS matching Issue, comment ID and target status, then independently GET the actual Issue and verify `status.name`. If no run appears, permission is denied, the response is uncertain, or the result differs, inspect and reconcile rather than replay the mutation blindly. Use the existing manual dropdown fallback and verify the actual status before substantive implementation if automation is unavailable. Never report a status mutation that was not verified. Do not introduce any broader workaround workflow, extra permissions or substitute labels.

See [GitHub's Issue status documentation](https://docs.github.com/en/issues/tracking-your-work-with-issues/learning-about-issues/about-issue-statuses). The feature is in public preview; re-check the available API/client capabilities when executing this contract.

### Issue requirement by version level

The version level determines whether an Issue is mandatory **before implementation starts**:

- **MAJOR:** at least one relevant GitHub Issue is mandatory before implementation.
- **MINOR:** at least one relevant GitHub Issue is mandatory before implementation.
- **PATCH:** at least one relevant GitHub Issue is mandatory before implementation.
- **HOTFIX:** a pre-existing/new Issue is optional. A narrowly scoped defect may be fixed, built, tested and released directly when no Issue already covers it.

A Major/Minor/Patch release must not be started as issue-less work and must not reach `release/v<version>` without a relevant Issue that existed before implementation. If several independent product changes are bundled, each substantive work item should be represented by an Issue rather than hidden only in a changelog/PR.

The Hotfix exception exists to keep urgent, narrow corrections fast. Even when a Hotfix has no Issue, the root cause, scope, tests and release result must still be documented in the changelog/PR/release history.

### LBS Issue title and branch naming

**Mandatory Issue-Creation Completion Gate (all chats and development paths).**

`LBS` is this repository's project-specific prefix. Every newly created non-Epic Issue uses the **GitHub Issue number** as its numeric identity, including backlog-only, documentation/process, enhancement, bug and Epic-child Issues. This rule applies even if implementation is not authorized or no development path has been selected. Before any Issue creation, including a batch or planning-only request, use the current mandatory bootstrap in [Initial Prompt](INITIAL_PROMPT.md).

**Epic exception:** A genuine Epic is a parent planning/coordination container. Its title starts with `[Epic]` and must not contain an `[LBS-<number>]` identifier. Its GitHub-assigned Issue number still exists and is used for links. Every concrete child Issue extracted from an Epic follows the normal numbered LBS title rule. Do not use the Epic exception for ordinary scoped backlog items.

For every new Issue, complete this sequence before creating the next Issue (including in batches), reporting success, ending the task or beginning implementation:

1. Classify the Issue as regular or Epic and create it with the intended descriptive title, body, and labels. Never guess the next GitHub number.
2. Read the actual GitHub-assigned number from the creation response. If missing, resolve the existing Issue by its returned URL or verified repository state; do not guess or create a duplicate.
3. For a regular Issue, immediately update its title to `[LBS-<github-issue-number>] <descriptive title>`, preserving all other metadata. For an Epic, retain the intended unnumbered `[Epic]` title.
4. Independently fetch the persisted Issue from GitHub. For a regular Issue, verify the exact intended title and exact prefix matching its actual GitHub number (a bare `[LBS]` is never valid). For an Epic, verify the exact intended title starts with `[Epic]` and contains no numbered LBS identifier.
5. Mark creation complete only after the read-back passes. If the write or verification fails, reconcile the same Issue and retry safely; if unresolved, report creation as incomplete and do not claim success. On chat interruption, inspect and finish the existing Issue rather than creating a duplicate. For batches, report which actual Issues were independently verified and which remain incomplete.

If Work-Path is selected for a regular Issue, use the same number in:

`work/LBS-<github-issue-number>`

and later in:

`Work-Branch: work/LBS-<github-issue-number>`

Example: regular GitHub Issue `#90` -> `[LBS-90] ...` -> `work/LBS-90`; a genuine Epic at GitHub Issue `#91` -> `[Epic] ...` (no numbered LBS prefix).

Do not search for or allocate a separate free LBS number. Historical Issues with older independent LBS IDs remain unchanged as historical provenance. This title gate does not itself authorize implementation, require a development-path label, or trigger a product build/release.

### Issue-backed implementation lifecycle — best practice

When work is backed by an Issue, keep that Issue as the durable lifecycle record:

1. Read/reconcile the Issue against current `main` before changing code.
2. Keep/reopen the Issue while its implementation or a directly related corrective Hotfix is actively unresolved.
3. Preserve the Issue's type/status labels and maintain exactly one current `priority:*` label.
4. During implementation or corrective work, add concise comments for materially important findings such as confirmed root cause, changed scope, migration impact or the planned Hotfix version.
5. For executable release work, close the Issue as `completed` **only after** the implementing release is successfully published, post-release verification is complete, **and any explicit Issue-specific owner, native or physical acceptance criteria have been met and recorded**. A green release is not itself evidence of the user's acceptance; leave the Issue open while required acceptance is pending. Publish the release and make the update available as soon as the mandatory technical gates pass, without waiting for native owner-machine, physical or visual acceptance or requesting another release authorization. Owner acceptance follows availability and gates Issue closure only. This applies to all release levels, including corrective Hotfixes; automated native Windows PowerShell 5.1 and other mandatory technical gates are unchanged. Do not impose physical testing on Issues that do not require it.
6. Before closing, ensure the Issue contains a final implementation/release record with at least the released version and relevant release PR; include important migration/testing notes and recorded acceptance where applicable. For Work-Path work, the terminal `Agent-State: COMPLETED` update of the canonical rolling recovery comment is this final record; do not duplicate it with a second closure comment unless materially new information is added. Documentation-only Issues instead follow the verified direct-`main` completion rule below, without a product release.

If a released implementation later proves defective and the defect is a **direct regression or incomplete fulfillment of that same Issue**, reopen the original Issue instead of silently fixing around it. Add a comment with the confirmed failure/root cause and Hotfix plan, reassess its priority for the active incident, and keep it open until the corrective release is published and verified. Then add the Hotfix release result and close it again as `completed` only after all required post-publication acceptance is recorded.

Create a new Issue instead when the newly found problem is materially different in scope from the original Issue rather than a regression/incomplete implementation of it.

Before implementing an Issue:

- read the current Issue body and acceptance criteria;
- compare them with current `main`, because older Issue text may be partially obsolete;
- determine whether the Issue is already fully implemented, partially implemented or still open;
- update/implement only the remaining valid contract;
- do not resurrect a `wontfix` item without explicit user direction.

### Canonical Issue label taxonomy

Use labels as independent dimensions. Do not encode priority, development path, and work type into one label.

#### Primary type

For a newly created actionable LBS Issue, normally choose exactly one primary type:

- `bug` — existing/released behavior is incorrect, regressed, or fails its documented contract. A confirmed bug/regression is subject to the project's focused RED-before-fix rule.
- `enhancement` — new capability, refactoring, architecture work, release/process hardening, documentation/process improvement, or other planned change that is not a defect in existing behavior.

Historical closed Issues that predate this taxonomy do not need retroactive relabeling.

#### Priority

Every **open** Issue must carry exactly one current priority label:

- `priority: critical` — active severe defect or security/safety boundary violation requiring immediate attention; release-blocking when applicable.
- `priority: high` — high-impact correctness/security/architecture risk that should be addressed ahead of normal enhancements, but is not an active critical failure.
- `priority: medium` — meaningful product/release/process improvement with clear value but no immediate safety or availability impact.
- `priority: low` — parked, evidence-dependent, cosmetic, explicitly non-urgent or deliberately deferred work.

Priority is independent of type/status and development-path labels. Reassess it whenever evidence, scope, risk, or implementation status materially changes. Closed Issues may retain their final priority as historical provenance; old closed Issues are not required to be normalized.

#### Development path

The two development-path labels are mutually exclusive:

- `dev-path: fast` — the Issue will use the branchless atomic Patch/Hotfix path.
- `dev-path: work-branch` — the Issue will use `work/LBS-<github-issue-number>` with product checkpoints and the Work-Path rolling-comment recovery standard.

A backlog Issue may intentionally have **no** `dev-path:*` label while the implementation path is still undecided. For Issue-backed **executable/product release work**, choose the path during the required pre-implementation effort/risk analysis and set exactly one development-path label before implementation starts:

- Major/Minor work uses `dev-path: work-branch`;
- Patch/Hotfix defaults to `dev-path: fast`;
- a Patch/Hotfix uses `dev-path: work-branch` only when either the documented effort/risk escalation criteria are met **or** the user explicitly authorizes a process-validation/benchmark exercise of the complete Work-Path; record the exact exception reason durably.

A documentation-only/process-guidance Issue that changes no executable or package input is outside this development-path dimension and needs no `dev-path:*` label. In particular, documentation about Work-Path behavior does not itself justify `dev-path: work-branch`.

Preserve the selected development-path label after completion as useful implementation provenance. Do not apply both development-path labels at once. An Issue-less Hotfix has no Issue label to maintain; its path/provenance remains in the release history.

#### Status / special-case label

- `wontfix` — the item is deliberately not planned for implementation. Do not resume it without explicit user direction. It may coexist with a primary type label and may remain on a closed Issue as historical status.

GitHub Issue state reasons such as `completed`, `duplicate`, and `not_planned` are lifecycle state, not replacements for the label dimensions above while an Issue is open.

Do not invent new `priority:*` or `dev-path:*` values without updating this taxonomy and the corresponding process documentation in the same change.

After a successful product release that completes an Issue, close it as `completed`. For a documentation-only/process-guidance Issue that intentionally has no product release, close it as `completed` after the atomic documentation commit is verified on current `main`, and record that main SHA in the final Issue comment.

## Connector-specific operating notes

These notes describe the current ChatGPT GitHub connector, not a permanent repository property.

### ChatGPT runtime repository access: connector-first, clone-optional

For ChatGPT-managed repository work, the GitHub connector is the **primary and canonical repository transport**. A direct `git clone` from the execution/container runtime is only an optional convenience and must not be assumed to have outbound GitHub network access.

Use this procedure:

1. Read and pin current `main` SHA/tree through the GitHub connector before any implementation.
2. Read all required source, test, workflow and documentation files through the connector at that exact SHA.
3. Do **not** require a local clone in order to implement, validate or publish a change.
4. If a direct clone is attempted as an optimization and fails because runtime network access is unavailable, treat that as an environment limitation, not a repository failure:
   - do not repeatedly retry the clone;
   - do not change the canonical base;
   - do not fall back to stale local/source-ZIP state;
   - continue through the GitHub connector.
5. Prepare repository changes with GitHub Git objects:
   - create blobs for every intended changed file;
   - create one tree based on the pinned current `main` tree;
   - create one commit with the pinned current `main` commit as parent;
   - inspect the complete commit/diff before creating any visible Candidate ref.
6. Re-read `main` immediately before exposing the Candidate branch. If `main` advanced, stop and rebuild/reconcile the candidate from the new canonical `main`; never force the stale candidate onto the new base.
7. Use `candidate/v<version>` only after the exact candidate commit is complete and inspected. Its candidate-only history must carry exactly one `Work-Branch:` trailer as defined below so the release can safely clean durable work state. Candidate Preflight then performs the authoritative repository-wide Linux validation and GitHub-hosted Windows PowerShell 5.1 validation on that exact SHA.
8. For documentation-only changes that do not touch product/runtime/release inputs, use the same connector-first reads and lease check, then make one atomic documentation commit directly on current `main` as allowed by the documentation-only policy.

Local/container checks built from connector-fetched files may be used as focused prechecks, but they are **not** a substitute for the repository-wide Candidate/Release gates and must not be reported as such. Conversely, lack of a local clone must not block a valid implementation or release when the connector and GitHub workflows provide the required canonical reads, Git-object writes and authoritative tests.

This is the preferred recovery path for the recurring ChatGPT-runtime condition where direct GitHub cloning is unavailable.

### Repository archive / ZIP materialization limitation

The current connector may provide file/ref/Git-object operations without providing a general repository archive/zipball materialization action. This is an execution-tool limitation, **not a work-branch limitation**.

A `work/**` branch is a normal Git ref and is not inherently less cloneable/downloadable than `main`. The limitation becomes more visible during work-branch development only because the newest intermediate tree exists on GitHub and a local full worktree would be convenient for repository-wide build/validation.

If repository-archive materialization is unavailable and direct container GitHub access also fails:

- do not repeatedly try clone/ZIP/archive variants;
- do not interpret the failure as a repository or branch defect;
- do not fall back to a stale Source ZIP;
- stay connector-first for canonical reads/writes;
- prefer a GitHub-hosted workflow for operations that genuinely need a full worktree;
- record any resulting precheck limitation rather than compensating with increasingly elaborate ad-hoc reconstruction.

### GitHub Actions run discovery through the connected GitHub integration

For the GitHub connector capabilities observed in the LBS-94 and LBS-97 process benchmarks (2026-10-07/08), calling the connector's generic fetch operation on a workflow-specific runs collection such as `https://api.github.com/repos/SaschaP1980/LenovoBootSelector/actions/workflows/development-completion.yml/runs` returned HTTP 400 / `GitHub Fetch URL is not an allowed ... endpoint`. This is a **connector URL-allowlist/observation-path limitation**, not a GitHub Actions workflow failure. Avoid repeated trial calls to that endpoint when the connector offers no matching specific supported action.

Use the confirmed supported GitHub connector operations instead:

1. Fetch `https://api.github.com/repos/SaschaP1980/LenovoBootSelector/actions/runs` (the general run collection). Filter returned runs by exact `head_sha`, workflow name and creation time; do not rely only on result order.
2. Fetch an individual run with `https://api.github.com/repos/SaschaP1980/LenovoBootSelector/actions/runs/<run-id>`.
3. Fetch its hosted jobs/steps/logs using the connector's workflow-run-job and workflow-job-log operations; read exact-SHA statuses at `https://api.github.com/repos/SaschaP1980/LenovoBootSelector/commits/<sha>/status` when relevant.
4. Prefer machine-readable `DEVELOPMENT_COMPLETION_SUMMARY`, `CANDIDATE_TIMING_SUMMARY`, `RELEASE_PREACTIVATION_SUMMARY`, and `RELEASE_VERIFICATION_SUMMARY` for authoritative aggregates.

Connector capabilities can change; if future tool discovery explicitly exposes a supported workflow-specific run-lookup action, that action may be used. Never generalize this particular connected integration's rejected URL to all GitHub API clients. Record a repeated connector error as observed only when its current output or linked Issue evidence supports the claim, and keep connector observation failures separate from repository/build/release failures.

Evidence: [LBS-94](https://github.com/SaschaP1980/LenovoBootSelector/issues/94), [LBS-97](https://github.com/SaschaP1980/LenovoBootSelector/issues/97).

### Branch deletion and release-owned work-branch cleanup

The currently available ChatGPT GitHub connector can create/read/move branch refs but does not expose a general delete-branch/delete-ref action. **Normal release cleanup must therefore be owned by GitHub Actions, not by the interactive connector.**

Candidate provenance is mandatory:

- Major/Minor Candidates require exactly one unique `Work-Branch: work/LBS-<github-issue-number>` trailer;
- Patch/Hotfix Candidates default to exactly one `Work-Branch: none` trailer;
- a Patch/Hotfix may declare `Work-Branch: work/LBS-<github-issue-number>` only for a documented Work-Path exception (effort/risk escalation or explicit user-authorized process-validation/benchmark) and must then also contain exactly one unique `Work-Branch-Reason: <reason>` trailer;
- same-candidate correction commits may omit the trailers, but they must not introduce conflicting values;
- Candidate Preflight verifies the release-level policy, the declared branch, and exact Candidate/work-tree equality.

After successful publication/merge, the Release Orchestrator owns cleanup:

1. it re-reads the declared `work/LBS-*` branch;
2. it compares that branch's current tree with the released Candidate tree again;
3. only an exact tree match may be deleted;
4. if the branch advanced or diverged, deletion fails closed and the branch is preserved;
5. `tools/release_verification.py` requires the declared work branch to be absent before emitting `RELEASE_VERIFICATION_SUMMARY=... PASS`.

This makes a work branch durable recovery state **during development** and disposable state **only after its exact content has been published successfully**. Never force-delete an advanced work branch merely to satisfy cleanup.

Other consequences remain:

- Do not create throwaway documentation/feature branches unless a workflow/merge path owns their cleanup.
- Temporary `candidate/**` branches are deleted server-side after successful promotion.
- Temporary `release/**` branches are deleted by the publication merge path.
- A branch push made by a GitHub Actions job with `GITHUB_TOKEN` does not normally trigger another workflow. Cross-workflow promotion therefore uses explicit `workflow_dispatch`; do not rely on recursive push triggering.
- A stale branch must never be reused merely to avoid creating a new branch.

### Work-Path rolling recovery comment

The LBS-349 archive-first protocol is authoritative after installation on main. Keep the original owner-authored active comment ID. Archive segments and owner proposal comments are not active ledgers. Every shared writer preserves the exact prior revision, verifies the linked archive, checks the active source again, and independently reads back the new body. Do not edit archive segments or the machine-owned archive head. Direct concurrent owner edits are prohibited: GitHub REST comment updates are not atomic compare-and-swap. See the [rolling template](templates/WORK_PATH_ROLLING_COMMENT.md) for capacity and recovery details.

For interactive updates, prepare the complete proposed active body with its existing archive block unchanged, retain bounded current recovery facts, and use `python3 -B tools/recovery_ledger_cli.py --make-proposal <body-file> --issue <number> --ledger <comment-id> --version <version>`. Submit only the complete resulting owner command as a new comment on that same Issue. LBS-353 generates a V2 presentation envelope: a concise English summary projected exactly from the required `### Readable update` section in the proposed ledger, and the original three-line machine payload inside a default-collapsed Markdown details section. The visible summary is proposed information, not machine qualification or release authority. Existing V1 commands remain readable and accepted by the strict legacy parser. The command binds the exact source SHA-256 and updated timestamp. The owner-only `recovery-ledger-update.yml` workflow validates the event, owner, Issue status and source before archiving and updating; verify the exact command-linked run and independent active-comment readback. Do not retry a stale proposal; reread and reconcile. If unavailable, stop and preserve existing evidence; never bypass the archive writer. Initial creation of a bounded owner-authored ledger remains direct. Before the authority bootstrap release is installed, the previous main contract remains operative.

A narrowly scoped initial-ledger repair is available when an unarchived, owner-authored first revision has no live release intent but contains exactly the empty initial handoff state inside a blocked Candidate Entry block. Submit a fresh normal V2 owner proposal that removes the premature state without introducing intent or machine state. The writer requires the exact source lease, no Candidate or Release refs at both normalization and prepatch, archives the original bytes and independently verifies the same active comment ID. Normal reads and all noninitial, dispatched, duplicate, archived or ambiguous states remain fail-closed. This is not a release authorization or a general ledger repair bypass.

New archive comments use a compact identifying summary and collapsed technical payload; mixed V1/V2 chains retain each exact raw comment digest and are independently reconstructable. Never reformat existing technical comments, even after installation. Retry reconciliation recognizes both exact encodings of the same logical segment and blocks duplicates. The original proposal ceiling of 45,000 bytes, archive chunks of 28,000 bytes, active soft threshold of 40,000 bytes and hard comment bound of 65,536 bytes are unchanged; all UTF-8 presentation bytes count toward the bound. Read-only `--audit` and `--reconstruct <sequence> --output <file>` with `--issue` and `--ledger` verify and recover the chain. Archive loss, corruption, conflicting active edits or unsupported capacity block ledger writes, not previously verified publication. Report orphan segments; never delete or rewrite historical comments. Live migration of another Issue requires separately scoped owner authorization.

Work-Path development maintains exactly one bounded active recovery comment in the Issue, with cumulative history in verified linked archives.

Use [`docs/templates/WORK_PATH_ROLLING_COMMENT.md`](templates/WORK_PATH_ROLLING_COMMENT.md) as the canonical default structure. Historical Issue comments are evidence rather than templates; the tracked template must remain cumulative across implementation, Development Completion, Candidate, Release, and retrospective timing.

Operational contract:

1. Prefer the implementation-start comment and update that same comment in place.
2. While `Agent-State: ACTIVE`, update it often enough that `Last heartbeat` is never more than approximately **3 minutes old**.
3. Do not overwrite history with only the latest three-minute delta. The active comment and verified archive chain must cumulatively retain the complete Build & Release lifecycle: SHAs, checkpoints, decisions, successes, failures, test/gate results, timings, Actions runs, Candidate/Release history, open risks and exact next action.
4. If no new finding exists, a minimal liveness refresh is allowed; otherwise the latest engineering findings belong in the same update.
5. Use `WAITING_FOR_GITHUB` only with an exact run ID that is independently `queued` or `in_progress`; use `IDLE`/`STOPPED` when no interactive work is continuing; use `COMPLETED` only after the requested lifecycle is complete and final release verification is PASS.
6. Serialize comment writes and avoid redundant mutative GitHub calls.
7. Product/checkpoint commits remain source-history events. **Do not create Git commits solely for heartbeat timing.** Treat singleton template sections such as Candidate Entry and Release as canonical in-place state: replace their current status instead of appending duplicate stale sections.
8. Legacy `.chatgpt-work/LBS-<github-issue-number>.md` files on already-active branches must be absorbed into the rolling comment and removed **before the final Work tree is frozen for Development Completion**; do not create new ones. If the Work tree changes after exact-SHA qualification for any reason, Candidate-entry evidence is stale until rerun/recomputed.
9. After `Candidate-Entry: PASS`, do not mutate the Work branch before Candidate creation. After Candidate exposure, Candidate/Actions/Release state is the canonical recovery surface. Continue using the rolling Issue comment for cumulative supervision/timing, but do not mutate the work branch after the exact Candidate tree has been exposed.

A stale `ACTIVE` heartbeat older than roughly three minutes is a missed heartbeat. A heartbeat older than roughly five minutes indicates stopped interactive progress only after any referenced GitHub Actions run has been checked directly.

## Documentation-only changes

A documentation-only change that does not alter product/runtime/release inputs does not require a product version bump or release package.

Classify this scope **before** choosing a development path. If the complete repository diff is Markdown/process documentation only and does not change product source, tests, workflows, validators, build/release tooling, machine-consumed release inputs, or package contents:

- do not create `work/LBS-*`;
- do not create a Candidate or Release;
- do not modify `bin/version.json` or add a release `CHANGELOG.md` section;
- do not apply a `dev-path:*` label to the Issue;
- prefer one atomic docs commit directly on freshly re-read `main`;
- inspect the unreferenced commit/diff before moving `main`;
- close the Issue after the new main SHA is verified, with a final documentation-completion comment.

The document's subject does not change this classification. A tiny edit to Work-Branch, Candidate, or Release guidance is still documentation-only if it changes no executable contract.

**Hard rule: no executable source/code change → no `work/LBS-*` branch.** Here, source/code includes product source, tests, workflows, validators, tools/scripts, and other machine-enforced executable repository contracts. Markdown/documentation and GitHub Issue metadata do not qualify. When the intended diff is documentation/Issue metadata only, creating a Work-Branch is a process error and must be corrected before implementation continues.

Do not describe such a documentation update as a product release.

## Repository and GitHub documentation language

English is the canonical language for repository and durable GitHub documentation.

### Machine-consumed documentation markers

Release/build tooling must not depend on stale localized documentation markers.

If a README heading, marker, or other documentation string is consumed by tooling and that string is renamed or translated, the consuming tooling and its permanent regression coverage must be updated in the **same candidate**. A documentation-language migration is not complete while release tooling still searches for the previous localized marker.

The canonical README version marker is:

`**Current development version:**`

`tools/prepare_release.py` must use this English marker. The legacy German marker `Aktueller Entwicklungsstand` is forbidden in active release tooling and is protected by permanent Release/Regression gates.

This rule was established by the v0.6.8.0 / LBS-18 Candidate Preflight finding: the first candidate was correctly blocked because the README had already been translated while `prepare_release.py` still searched for the German marker. The correction was made on the same candidate branch before release promotion.


- Every tracked `*.md` file must use English prose, including files under `docs/**`, `tests/**`, `tests-history/**`, `README.md`, `CHANGELOG.md`, and `downloads/README.md`.
- New Markdown files must be written in English.
- GitHub Issue bodies/comments, Pull Request descriptions, release notes, workflow-facing explanations, and other durable project documentation must use English.
- Exact technical literals may remain unchanged where required: identifiers, function/type names, paths, commands, JSON/schema names, status contexts, task names, GUIDs, hashes, version numbers, event/error codes, and exact UI strings intentionally quoted as literals.
- When a German UI label must be referenced for compatibility/history, keep it as a clearly delimited literal while the surrounding prose remains English.
- Interactive chat with the user is separate from repository language policy and may remain in German with established English technical terminology.

The permanent Markdown-language validation is a practical guard against accidental reintroduction of German prose. It deliberately ignores fenced code, inline code, and clearly delimited literal UI text so that compatibility examples remain possible.

## GitHub-only continuity policy

Do not create or require cross-chat handover documents, knowledge-only ZIPs, or chat summaries as a project-continuity mechanism. They create a second, potentially stale state outside GitHub and are therefore outside the canonical project model.

A fresh engineering session starts from `docs/INITIAL_PROMPT.md` on current `main` and reconstructs the complete working state from the repository, current Issues/comments, executable workflows/tests, tags, release metadata, and other durable GitHub evidence.

If an external diagnostic file, native test result, or interactive discussion establishes a fact that matters beyond the current session, distill that fact into GitHub immediately: use an Issue/comment for backlog or acceptance evidence, documentation for durable operating/architecture rules, and code/tests/workflows for executable contracts. The external artifact may remain supporting evidence, but it must never be the only durable record.

Release ZIPs and Source ZIPs remain publication artifacts; they are not substitutes for the canonical GitHub development state.

## Final reporting

A release report should distinguish:

- what was implemented;
- which automated GitHub gates passed;
- exact version, PR, `main` SHA and source-tag commit;
- release ZIP size/SHA-256;
- whether candidate, release, and declared work branches were removed;
- whether the implementation Issue was closed, and whether any Issue-specific owner/native/physical acceptance remains outstanding;
- which native Windows tests were actually executed versus only represented by source/static contracts;
- the independently verified Diagnostics Worker result after a separate Worker dispatch, or an explicit pending / `NOT RUN` / unknown qualification when not verified. Do not equate source Release Verification with Worker health or deployment.

Prefer the verified `RELEASE_VERIFICATION_SUMMARY` as the single source for aggregated post-release facts instead of reconstructing them through multiple connector calls.

Never claim a test, branch deletion, release artifact, workflow state, connector failure, or environment limitation that was not directly verified. For Work-Path, the pre-closure Evidence audit in [`docs/templates/WORK_PATH_ROLLING_COMMENT.md`](templates/WORK_PATH_ROLLING_COMMENT.md) must retain exact validator totals, link every error/failure to actual evidence, and distinguish Candidate gate GREEN from Candidate promotion GREEN. Benchmark model/effort metadata must include its provenance; a user-reported thinking-effort selection is not an independently observed model setting.
