# Lenovo Boot Selector – Security Boundary

This document defines the security boundary for privileged boot operations. It is a product architecture contract, not an implementation suggestion.

## Trust model

The normal Lenovo Boot Selector tray process is **unelevated**.

The only privileged firmware mutations are fixed Windows Scheduled Tasks that run as SYSTEM and are created by the explicit elevated setup/repair flow. The tray receives Read+Execute access to those exact task objects only.

The updater is a separate unelevated path and is not allowed to become a privileged boot-control channel.

## Allowed privileged operations

The unelevated runtime may request only these logical operations:

- `ManagerRefresh`
- `FirmwareRefresh`
- `BootNext`
- `DefaultSet`
- `DefaultClear`

No runtime API accepts a free Scheduled Task name.

`DefaultRestore` exists as the fixed startup task `LenovoBootSelector-Default-Restore`, but it is not exposed as an unelevated runtime operation. It is driven only by its fixed AtStartup trigger.

Since v0.10.0.0, the canonical privileged installation uses the `LenovoBootSelector-*` task family and `%ProgramData%\Lenovo Boot Selector\TaskBroker`. Exact pre-v0.10 `LenovoBootMenu-*` tasks and `%ProgramData%\Lenovo Boot Menu\TaskBroker` are recognized only by the elevated migration/cleanup path and are never accepted as runtime authorization. See [IDENTIFIER_COMPATIBILITY.md](IDENTIFIER_COMPATIBILITY.md).

## Verified restart admission (LBS-287)

The existing unelevated Windows restart route uses an immutable expected next-boot intent and two independent forced readbacks: before confirmation and after consent. Explicit targets require exact normalized GUID equality and availability in fresh firmware entries and the installed allowlist. Normal firmware order requires confirmed absence of a one-shot target, valid manager evidence and identical observed order in both phases. Unknown or ambiguous evidence cannot authorize restart.

The read-only worker binds its observations to newly written protected snapshots using exact UTC timestamps and content hashes. It observes the existing exact installed reader/writer task states and writer provenance before and after the read; the parent rechecks provenance and bounded evidence age before dispatch. The existing SYSTEM-only writer lock and privileged operations are unchanged. The tray interlock rejects competing LBS actions; independent external writers and a late startup trigger cannot be made atomic with the unelevated restart request. A successful shutdown request is not proof of subsequent firmware or OS boot success.

A ready session may reserve restart admission during an existing ordinary Popup, Background or Manual read-only refresh, provided no queued escalation is pending. This reservation retains the original verified intent, rejects competing LBS actions and waits up to 45 seconds. The exact ordinary process must complete successfully and its result must be applied and retired before handing off to the two independent restart readbacks. Changed or unknown intent, a failed/expired refresh, startup readiness or conflicting work cannot authorize restart. Expiring or stopping the reservation never cancels the existing ordinary reader merely to accelerate restart, and a late completion cannot revive it.

Protected firmware text produced by the installer or scheduled command is decoded consistently by the worker and parent through the shared TaskBroker reader. Explicit Unicode BOMs are authoritative; BOM-less text uses strict UTF-8 with strict Windows system OEM-codepage fallback only for decoding failure. The fixed OEM codepage lookup is read-only and independent of application language. The actual German firmware-manager heading is recognized; all strict record, identity, freshness, provenance and two-readback requirements remain mandatory. No change to the installed tasks or privilege boundary is required.

## Fixed task naming

Static tasks have exact names:

- `LenovoBootSelector-RefreshManager`
- `LenovoBootSelector-RefreshFirmware`
- `LenovoBootSelector-Default-Clear`
- `LenovoBootSelector-Default-Restore`

Target-specific task names are deterministically derived from a strictly validated firmware GUID:

- BootNext: `LenovoBootSelector-Set-<32 hex characters>`
- DefaultSet: `LenovoBootSelector-Default-Set-<32 hex characters>`

The runtime never accepts a task name supplied by UI state, user input or arbitrary metadata.

## Metadata contract

TaskBroker schema 0.2.15 introduces the explicit boundary marker:

`boundaryContract = fixed-task-v2`

Runtime metadata is accepted only when all of the following are true:

- protected boot provenance path is fixed within the TaskBroker Default directory;

- schema version is explicitly supported;
- boundary marker is exact;
- current Windows user SID matches the installed SID;
- static task names are exact;
- manager, firmware and default-state paths resolve to the fixed TaskBroker ProgramData directory;
- every target GUID has the canonical braced GUID form;
- BootNext and DefaultSet task names exactly match the names derived from that GUID;
- GUIDs and derived task names are unique.

Any mismatch is fail-closed and makes the System Functions state require repair/reinitialization.

## ProgramData state integrity

The elevated installer protects `%ProgramData%\Lenovo Boot Selector\TaskBroker` with a non-inheriting ACL:

- SYSTEM: FullControl
- Administrators: FullControl
- Users: ReadAndExecute

The metadata file is explicitly protected with the same write boundary.

ACL verification must distinguish concrete mutation rights from composite convenience rights. In particular, `FileSystemRights::Modify` must **not** be used as a forbidden bit mask because it includes read/execute components and therefore overlaps the allowed `ReadAndExecute` set. The verifier checks concrete mutation-capable bits (write/create/append/delete/ACL/ownership changes) instead.

This prevents the normal unelevated user from rewriting task names, target GUIDs or trusted state paths after setup while still accepting the intended Users=ReadAndExecute ACL.

### v0.10 migration rule

An upgraded pre-v0.10 installation is treated as present-but-incompatible and therefore requires the explicit elevated Repair/Migrate path. The installer builds and verifies the complete canonical state, task definitions, SYSTEM principals, task ACLs, metadata, state ACLs and enabled Default Restore before deleting any exact legacy TaskBroker task or legacy ProgramData state. If canonical setup fails before that verification point, the old TaskBroker installation is left intact. Cleanup recognizes only exact static names or the two project-owned per-GUID name patterns with a 32-hex suffix; no generic Lenovo wildcard deletion is allowed.

## Scheduled Task DACL contract

The authorized user receives **Read+Execute only** on the fixed SYSTEM tasks.

Task ACL validation treats this as an exact least-privilege contract, not a minimum-permission check. In particular, GENERIC_ALL, GENERIC_WRITE, DELETE, WRITE_DAC and WRITE_OWNER are rejected.

If an existing user allow-ACE is broader than the contract, the elevated installer removes the user's allow-ACEs and writes one GR+GX ACE, then verifies the persisted Task Scheduler ACL.

## Boot mutation semantics

Boot selection remains **One-Shot Next Boot** only.

The fixed BootNext task runs Microsoft `bcdedit.exe` with the prebuilt action equivalent to:

`/set {fwbootmgr} bootsequence <fixed installed target GUID>`

The application must never permanently mutate UEFI `BootOrder` or `{fwbootmgr}` `displayorder`.

No arbitrary command text, arbitrary Scheduled Task name, raw Boot#### identifier, device path or free privileged GUID parameter may cross the unelevated-to-SYSTEM boundary.

## Verification

Security-sensitive changes to TaskBroker, BootService or the installer must be accompanied by Boundary/Core/Regression contracts.

The canonical gates must continue to verify at least:

- operation-only runtime invocation;
- fixed/derived task-name resolution;
- strict metadata contract;
- least-privilege task ACL behavior;
- protected ProgramData metadata/state;
- One-Shot `bootsequence` semantics;
- absence of permanent `displayorder` mutation;
- absence of a custom SYSTEM executable/broker;
- updater isolation from TaskBroker.

Native Windows testing remains required before claiming actual Task Scheduler ACL behavior as natively proven.

## LBS-143 — coordinated LBS writer priority

From schema 0.2.15, the fixed SYSTEM tasks for `BootNext`, `DefaultSet`, `DefaultClear`, and startup-triggered `DefaultRestore` coordinate within a **single exclusive file lock** under the protected TaskBroker `Default` directory. The elevated installer pre-creates `bootnext-writer.lock` with only SYSTEM and Administrators FullControl. The writer uses `FileMode.Open` with `FileShare.None`, never `OpenOrCreate`, and a bounded 8-second contention wait; missing, malformed, unopenable, or incorrectly protected lock state fails closed. The lock handle is released when its process terminates. All writer task registrations explicitly use Task Scheduler `MultipleInstances = Queue`; reconfiguration requires elevated Repair, not runtime task mutation. The installed task specifications independently verify both exact encoded actions and Queue policy.

SYSTEM-owned boot provenance persists a protected, real-boot-cycle-bound increasing sequence through `pending-manual` and successful `manual` records. A manual BootNext caller requires a new verified manual sequence for the requested allowlisted GUID plus a fresh firmware readback before reporting success; it cannot trust an older Scheduled Task `LastTaskResult` alone. The later completed manual state takes priority over delayed LBS automatic Default Restore. Default synchronization is permitted only when both current LBS-auto origin and a fresh firmware GUID match the old default while the privileged lock is held. The authority boundary and task names remain unchanged. The writer lock is not an externally enforced transaction against unrelated privileged firmware tools.

This is **LBS-owned writer precedence**, not a claim of controlling independent privileged firmware writers. External writes are neither synchronized by this lock nor intrinsically attributable when they reuse the same target GUID. Observable external mismatch is preserved where the current state reveals it. Where provenance is unknown or stale, no silent automatic default-change synchronization is permitted. Failed/partial actions are not reported as atomic success. The existing runtime operation whitelist, deterministic task names, SYSTEM/no-admin-UI boundary and one-shot `bootsequence` limit remain mandatory.

Upgrading older 0.2.14 SYSTEM task installations to 0.2.15 requires the explicit elevated Repair system functions flow. No unelevated automatic task reconfiguration is allowed; old metadata fails compatibility checks.

## LBS-3 — Default Restore without configured startup delay (TaskBroker 0.2.16)

Starting with v1.5.0.0, the canonical fixed SYSTEM Default Restore retains precisely one `AtStartup` BootTrigger **without any Delay element**. Windows Task Scheduler chooses actual launch time; a zero-latency, pre-Windows or universally reliable early execution is **not** claimed. The protected metadata records `defaultRestoreDelaySeconds = 0` as no additional configured wait. Source schema 0.2.16 and exact installed task XML are required for readiness. Existing installations must explicitly run the **elevated Repair privileged tasks** operation to replace, verify and enable the fixed task and refresh protected metadata. No unelevated runtime task reconfiguration is permitted.

The existing #143 SYSTEM-owned writer lock, current-boot provenance, manual BootNext precedence, exact GUID allowlist and verified one-shot `bootsequence` write/readback remain unchanged. The standard tray runtime-diagnostic ZIP reports TaskBroker metadata and only its own session; it does not independently prove each SYSTEM startup write. The optional read-only LBS-3 boot snapshot instead checks the current-boot protected provenance alongside a fresh firmware read after each restart. This evidence must be collected physically and reviewed before Issue #3 owner acceptance.
