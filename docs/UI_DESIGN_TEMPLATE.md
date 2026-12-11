# UI Design Template

## Action interaction colors

Owner-approved reference, 2026-11-26. The reference image shows a two-arrow refresh icon in four visual states on a black header surface. The following palette is the target design for action controls in the normal dark theme.

| State | Hex | RGB | Meaning |
| --- | --- | --- | --- |
| Disabled | `#777777` | 119, 119, 119 | Visible, unavailable |
| Normal | `#B8B8B8` | 184, 184, 184 | Available, idle |
| Hover | `#FF6E66` | 255, 110, 102 | Pointer over an available action |
| Active operation | `#E1251B` | 225, 37, 27 | An operation is actually running, where applicable |

The reference uses a black (`#000000`) background. Use the colors as semantic action-ink/accent tokens, with consistent optical size, alignment and stroke weight for icons. Preserve legibility on other surfaces. All actionable controls should share the hover accent; where hover is currently expressed by a surface fill, use an appropriate pale-red accent without sacrificing text contrast. The exact control-specific treatment is part of the migration inventory.

Disabled controls remain visibly subdued and cannot dispatch actions. Hover is not focus, press, selection, checked state, warning, error or success. Keep those independent semantics and system High Contrast accessibility intact. A running operation must not be inferred from a pointer hover. Do not use these action colors to recolor unrelated static text or status signals indiscriminately.

## Rollout status

This document records the approved **target design**, not an assertion that the current application already implements it.

- [LBS-182](https://github.com/SaschaP1980/LenovoBootSelector/issues/182): introduce the System Status and redesigned Refresh header controls, retaining the existing `#E1251B` hover convention for this issue. The Refresh icon is visible even when disabled at initial startup.
- [LBS-270](https://github.com/SaschaP1980/LenovoBootSelector/issues/270): low-priority application-wide migration to `#FF6E66` hover, including the new LBS-182 controls. Inventory all action surfaces, preserve actual operation and accessibility semantics, and verify native rendering and action admission at 100%/250% DPI in DE/EN.

No runtime, build, release or dependency change is implied by this documentation.

## LBS-270 rollout inventory (v1.10.2.0 historical implementation)

Normal-theme hover uses `#FF6E66` in action ink, or a contrasting edge when preserving an existing filled button is necessary. `#E1251B` stays the active-operation/relationship accent; checked and selected indicators keep their own meaning.

| Surface / owner | Previous presentation | Migration decision |
| --- | --- | --- |
| Tray root, language, portable preferences and maintenance submenus (`LenovoMenuRenderer`) | Selected/hot background; native text | Pale-red enabled pointer-hot text; keep full-width selected background, check, flags and arrows. Applies to Open, Autostart, languages, Export/Import, setup/remove, update check/install, diagnostic save/upload, Restart, Exit. |
| Main header Info and Refresh (`PopupComposition`, `RefreshPresentation`) | Lenovo red hover | Pale-red hover; active refresh and active Info relationship red; initial disabled glyph remains visible. |
| Header update notification | Pale-red hover and focus | Pale-red pointer hover only; native focus cue remains independent. Non-action status has no hover. |
| Normal boot targets and Manage rows (`BootEntryList`, `BootEntryRows`) | Dark row hover; selected/pending marker | Pale-red title on available hover; preserve selected/pending and hidden state backgrounds; no extra readiness probes on pointer movement. |
| Manage eye, reorder grip, pencil and alias clear | Red/gray/bright gray glyphs | Pale-red pointer hover, independently of existing Ctrl editing cue, hidden slash and drag cue. |
| Customize, Apply/Cancel alias, Undo/Cancel/Save, Restart and Use Default Once | Dark/red button surface hover | Pale-red ink or shared hover edge; retain native pressed/focus/disabled gates and contrast-safe fills. |
| Main navigation: Default Startup Target and Further Settings | Brighter row surface | Pale-red action title, preserve modal owner highlight and default-target disabled/pending ink. |
| Default picker rows including clear default | Dark hover and selected marker | Pale-red action title; selection marker, default state and action guards remain separate. |
| Further Settings: Autostart label/switch, language choices, setup/remove, update, diagnostics, preferences actions | Dark tile/selected fill, semantic destructive accent | Pale-red action title/icon or switch track outline; retain checked fill, selected language, destructive meaning, real focus perimeter and action dispatch. |
| All auxiliary Close controls, main/auxiliary custom scrollbars | Red close, bright red thumb | Pale-red close and thumb hover; preserve close ownership, scroll drag and track. |
| System Status read-only content | Semantic status and timestamps | No hover recoloring of read-only status labels or icons. Close/scroll covered above. LBS-274 status-symbol design excluded. |
| Regular notice, language, removal/restart confirmations, maintenance primary action (`Dialogs`, `MaintenancePresentation`) | Native flat dark/red surface | Shared pale-red hover edge, preserve contrast, focus, DialogResult and action ownership. |
| Portable preference view/actions and confirmation forms | Native flat gray/red surface | Shared pale-red hover edge; retain mode, selection and confirmation semantics. |
| Startup Recovery: Close, Open Diagnostics, Retry | Native flat buttons | Pale-red text hover with fallback literal if embedded C# failed to initialize; no new startup dependency. |
| All three active auxiliary connectors | System Status red; others child surface | Shared Lenovo red fill independent of pointer hover. Existing geometry, outline, dimmer and invalid-placement suppression unchanged. |
| Native Open/Save file choosers, fallback Windows MessageBox, native text caret/selection and OS title bar | System-controlled | Exception: retain operating-system interaction/accessibility rendering. No custom recolor of OS-owned UI. |
| High Contrast | Existing Windows system colors/contrast policy | Exception: suppress new pale-red custom hover overlay and preserve existing system-controlled branches. |

This inventory describes source migration decisions, not a completed native acceptance record. Verify DE/EN, 96/240 DPI, native pointer/keyboard, disabled/selected/pressed/active, High Contrast and all three connectors in the final frozen revision; owner-native visual acceptance is recorded separately.

## Owner-approved corrective Soft Accent Hover (v1.10.2.1)

The owner observed that the shared lower edge in v1.10.2.0 is awkward on neutral framed buttons and barely visible on red confirmation buttons. The approved visual concept differentiates control roles without changing action admission or semantic state. All values below are normal-theme presentation tokens; no OS-owned High Contrast override.

| Role | Normal / hover contract |
| --- | --- |
| Neutral framed action | Configured idle fill/ink; hover surface blends 12% #FF6E66 into idle fill, full 1-design-pixel pale-red frame; no lone bottom edge. |
| Filled primary action | Existing #E1251B; hover #E12920 and full #FF6E66 frame, retain configured white/off-white ink. The proposed #F03A30 was rejected for small white-text contrast; #E12920 retains >=4.5:1 for #FCFCFC. |
| Inline action/link | Idle ink, pale-red pointer ink and 2-design-pixel text-width underline, no framed button. Applies to alias Apply/Cancel, Customize and available-update header link. |
| Row / menu / navigation | 12% hover tint and pale-red action title; existing selection, pending, hidden and keyboard focus remain distinct. No added row stripe because existing selection markers already own that position. Tray keyboard-selected background and active modal navigation highlight remain unchanged. |
| Icon | Pale-red pointer glyph plus 31/255-alpha circular halo within existing hit target; no halo for disabled, active-operation/modal relationship, drag or keyboard-only cue. |
| Segmented selection | Unselected hover tint and frame; selected fill and existing selection border remain, inner hover frame distinct. |
| Switch | Existing on/off fill and pale-red track contour; shared label/toggle tint, separate focus perimeter. |
| Startup recovery | Native framed tint with independent fallback tokens, even if embedded WinForms types cannot initialize. |

Pressed states, actual focus cues, action guards, status dots, existing active side-popup connectors (#E1251B), native ownership and all product safety boundaries are retained. The corrected visual contract requires native qualification and physical owner acceptance before Issue closure.

## Owner-approved semantic status family (LBS-274, 2026-11-27)

The owner approved the six-symbol visual proposal and explicitly authorized implementation. This semantic palette is separate from LBS-270 action, selection and connector ink.

| State | Ink | Geometry (32-unit reference) |
| --- | --- | --- |
| Success | `#81B895` | Circle centered at (16,16), radius 13; check (9.5,16), (14,20.5), (22.5,11.5). |
| Warning | `#EAB65E` | Rounded outlined triangle; vertical exclamation and round dot. |
| Error | `#F05D55` | Same circle; diagonal cross (11,11) to (21,21) and converse. |
| Information | `#78A9E3` | Same circle; lowercase i, vertical stem and round dot. |
| Busy | `#B8C2CE` | Same circle, 22% alpha track and 270-degree open arc with round caps; static, no animation/timer. |
| Unknown | `#999999` | Same circle; curved question mark and round dot. |

Size classes at 96 DPI: Small 16 x 16 / 1.5 px stroke, Medium 24 x 24 / 2 px, Large 40 x 40 / 3 px. Scale once with the layout owner's physical bounds; never multiply font points by DPI. Use anti-aliased GDI+ geometry, rounded caps/joins, centered square, proportional strokes and bounded drawing. In High Contrast use system WindowText on Window, omit the low-opacity Busy track, and retain every distinct shape. The accompanying localized status text and accessible name/description remain authoritative. No new status claims or active operations are inferred from the icon.

Design approval is not native rendering acceptance. Qualification and complete rollout remain separate from this reference.

### Status-symbol inventory and migration boundaries

| Owner / surface | Previous symbol / state | LBS-274 mapping |
| --- | --- | --- |
| Dialogs: regular notice, including update, diagnostics, preference and maintenance results | check, X, exclamation, i | Success, Error, Warning, Info according to existing Kind; Medium. Never infer success from a button or title. |
| Dialogs: inline diagnostic copy feedback | Localized Copied check and colored success/failure text | Small Success or Warning within the existing native copy button; reserve the icon slot in dialog layout, retain repeat-copy action and existing two-second restoration timer. No new timer or image cache. |
| Dialogs: restart confirmation and removal | exclamation | Warning, Medium; decisions unchanged. |
| Dialogs: setup, repair, migration, reinitialize confirmation | i or plus | Info, Medium; preserve confirmation severity and admission. |
| System Status: summary, readiness, drift | check, exclamation, ellipsis, question mark | Success / Warning / Busy / Unknown according to existing state projection; Small. Unknown is neutral gray, not confirmed attention or error. Align to first value line, not wrapped secondary details. Other target/time rows remain text. |
| Maintenance state panel | gear, exclamation, plus, ellipsis | SetupRequired and RepairRequired Warning; Unknown Unknown; ReinitializeRequired Info; ongoing maintenance Busy. Large. Existing visibility/readiness and button decisions remain unchanged. |
| Normal boot row | pending ellipsis, selected check, idle empty | Pending Busy Small, existing pending caption, marker and accessible hint retained. Selected check remains a selection mark (not verified global success), idle remains empty. |
| Startup recovery | red exclamation badge | Error or Info for already-running notice, Medium, when native assembly available. If assembly initialization failed, retain independent legacy native badge and final Windows MessageBox fallback: recovery cannot depend on the failing assembly. |
| Main header refresh/info/update, tray navigation, management eye/grip/pencil/clear, close, switches | action/interaction marks | Excluded. Refresh animation/operation ink belongs to action control, header Info is not the semantic Info icon, update link and status captions retain their existing behavior. |
| Boot type dots, default picker selection/clear, normal and Manage selection/visibility marks, language flags, OS window/application icons | identity, selection, navigation, application branding | Excluded. Keep existing color, selection and tooltips. |
| Plain localized status text (header, footer, pending/default/readiness captions, diagnostics/update/refresh, timestamps) | text without a status symbol | Retain authoritative text; no fabricated status or new icon-dependent action. |
| Native file choosers, OS error dialogs and shell notifications | OS-controlled | Excluded from custom rendering; preserve system accessibility and recovery. |

Implementation uses one non-selectable Label-derived native status control. Existing localized message, value, heading and tooltip content supplies accessible semantics. The opt-in copy action draws the same Small renderer in a reserved right-hand slot without replacing its native Button. No polling, animation, firmware reads/writes or new dependencies. This source inventory is subject to final ownership/contract sweep and native qualification.

## LBS-338 Premium Satin — work-in-progress material contract

Owner decision (2026-12-09): Premium Satin replaces the regular dark design; no user-selectable legacy theme, theme preference, persistence schema, migration or live switch. Windows High Contrast and OS/native recovery fallbacks remain separate accessibility and robustness contracts. This section records proposed implementation tokens for owner review, not final visual approval or native acceptance.

The first material checkpoint introduces `LenovoSatinMaterial` in the canonical embedded WinForms types. Surface colors remain the caller's semantic base; the renderer applies an opaque vertical lift only (RGB channel offsets capped at 255), with stops at 0, 36% of depth, depth and 100%. The last two stops are the identical base color. Card: +22, depth 24%; tab: +14, depth 82%; neutral tactile action: +18, depth 88%, base lift +5; chrome/header: +22, depth 10%. Material edges interpolate from +36 to the configured existing border color. Pressed, primary red, disabled and High Contrast paths retain flat semantic treatments where the caller requires them. The active tab's final device-pixel row remains exactly the content base. Existing LBS-337 card geometry, native button dispatch and passive configuration roles are unchanged; header glyphs retain native geometry and the satin header depth ends before their opaque surface. No new timer, bitmap cache or persistent GDI resource.

The second source checkpoint extends the chrome renderer to the main configuration heading and restart panel, shared auxiliary header, regular-dialog header/footer (including portable preferences consumers), and scene-editor header/footer. The native neutral idle framed action keeps its existing body and receives a one-device-pixel inner highlight (+24 RGB) only when no focus, default, pointer, selection or status feedback cue owns it. Menu background gets a narrow six-design-pixel satin band before the selection pass; menu body remains matte. Idle unselected settings choices and the enabled off switch get the shared action material. The selected, checked, focused-choice, pressed, hover, disabled and High Contrast paths retain their existing semantic rendering. Type-availability fallback retains the native panel for isolated or recovery environments. These changes remain unqualified.

The third source checkpoint applies the neutral action material to the closed, enabled, idle scene target selector field only. Open, pointer-hot, pressed, focused, disabled and High Contrast paths retain flat treatments; the dropdown rows, text ink, category symbols and existing rounded perimeter are unchanged. The main and Manage version footers share the chrome panel with native-panel fallback. The Manage inline reset action retains its existing flat semantic treatment. Rounded-field rendering checks cover the idle and flat brush paths at 1.0 and 2.5 design scales on a normal-contrast Windows session; these are additional focused probes, not native High Contrast qualification.

The fifth source checkpoint applies the shared passive Card material to portable-preferences summary/entry blocks and the Chrome material to the startup-recovery button bar only when the embedded renderer exists. A shared panel base defers to native background painting in High Contrast, for transparency and for background images. The main settings/default navigation rows use a shallow Chrome band only on their normal idle surface; existing hover, keyboard focus, disabled/maintenance and modal-owner treatments remain authoritative. Plain preference layout blocks stay transparent. The optional recovery footer falls back to the original native Panel if the embedded assembly failed. No recovery command, startup dependency, dispatch or preference data is changed.

### Application-owned surface inventory (source review, not acceptance)

| Rendering owner / surface | Material decision |
| --- | --- |
| Main popup and section roots, both views, list/scene viewports, empty states | Matte graphite canvas; existing background, section hierarchy and empty-state ink remain. |
| Main header/status/footer and configuration/restart chrome (`PopupComposition`) | Chrome band; text, update/refresh/status glyphs and semantic feedback remain independently owned. |
| Settings and default-target navigation rows (`PopupComposition`) | Shallow idle Chrome; existing native pointer/focus/owner cues and accessible actions unchanged. |
| Curved main-view tabs (`LenovoSceneNavigationTab`) | Tab material; preserve curved geometry, selected contour and seam-free lower row. |
| Saved, draft and preview scene cards (`LenovoScenePreviewCard`) | Card material and illuminated edge; passive target/power glyphs and labels remain non-actions. |
| Scene Execute and neutral footer controls (`LenovoSceneActionButton`) | Tactile neutral action surface; primary red, disabled and pressed retain existing semantics. Frameless icon actions remain frameless. |
| Boot Targets, Manage and default picker rows (`BootEntryRows`, `BootEntryList`, `DefaultTargetMenu`) | Matte list roles; preserve selected/pending/hidden, reorder/drag and keyboard feedback; no faux card or additional action stripe. |
| General framed and inline buttons (`LenovoActionButton`) | Neutral idle inner edge; no extra treatment for inline, semantic primary or disabled states. |
| Settings choices and switches (`LenovoSettingsActionButton`, `LenovoSettingsToggle`) | Unselected idle choice / enabled off-switch satin; selected/on and interaction feedback retain their contracts. Other settings rows remain matte. |
| Scene editor, auxiliary and regular dialogs (`ScenePresentation`, `PopupComposition`, `Dialogs`, `SceneExecutionPresentation`) | Shared chrome where headers/footers own it; matte read-only/status/progress content; semantic confirmation and warning treatments unchanged. |
| Scene target selector (`LenovoSceneTargetSelector`) | Closed idle field satin; open list rows and hot/focus/pressed/disabled paths matte. |
| Portable preference confirmation (`PortablePreferencesPresentation`) | Shared dialog chrome, passive summary Card material, existing native button states and transparent layout blocks. |
| Tray and submenu backgrounds (`LenovoMenuRenderer`) | Narrow satin band; matte menu body, canonical selection, flags, arrows and disabled states. |
| Inputs/alias editor and native text caret, selection, editing | Matte editable fields; keep native caret/selection and existing outline; no material on text. |
| Custom scrollbar tracks/thumbs (`LenovoVerticalScrollBar`) | Matte track and existing semantic accent thumb; preserve drag and hover colors and exact geometry. |
| Maintenance/error/recovery surfaces (`MaintenancePresentation`, `StartupRecoveryDialog`) | Matte semantic content; recovery footer uses Chrome only if type available, independent native fallback otherwise. |
| OS dialogs/file pickers, title bar, shell/tooltip fallback and High Contrast | OS/native-owned exceptions; preserve existing native rendering and suppress decorative satin in High Contrast. |

This inventory records intended role decisions at source level. It does not establish that every native state, DPI/localization case or visual seam has been qualified.

This is not a completed application-wide rollout. The mostly matte boot-target rows, text/selector fields, passive content and scrollbar tracks are intentional candidate roles, not a second selectable theme; they still require owner-by-owner review, native state/contrast and cross-surface checks. Remaining qualification includes menu raster and input tests, auxiliary/default picker, modal and portable-preference bodies, native recovery/fallback, and the complete High Contrast, localization, DPI and action-state matrix. Compare isolated native popup-open, paint/rebuild and GDI resource measurements against pinned v2.0.2.0 on the same runner before final qualification; exact tokens and native appearance remain subject to owner review. Existing semantic palettes and the separate owner-acceptance requirement remain authoritative.

## LBS-343 — Premium Satin refinement (v2.0.4.0)

Owner-machine feedback on v2.0.3.0 identified the detached black header and prominent scene contours. Use the existing footer graphite base RGB 25/25/25 for the shared header, with a shallower +14 Chrome highlight over the existing 10% depth. Keep the matte canvas and semantic row colors unchanged. Main brand ink RGB 246/92/82 preserves red identity and exceeds 4.5:1 against the brightest nominal header RGB 39/39/39; this is display-only ink, not a change to the interaction accent.

Scene cards retain the original +22 material and rounded geometry, with edge base RGB 62 and +24 lift (formerly 80/+36), divider RGB 49 (formerly 65). The normal idle Execute outline uses RGB 62/+12 rather than 82/+36; hover, pressed, disabled, primary, focus and other neutral-action paths retain their existing contract. The visible separator and outline remain independently legible.

The independently compiled shared tooltip owner uses warm graphite RGB 32/31/30 to 38/37/36, edge RGB 60/59/58, existing light ink and 9pt Segoe UI. Keep native measurement/placement, lifetime, existing popup/manual timings and native High Contrast fallback. Route the scene editor through the same owner with its actual native defaults (timing, animation, visibility and ampersands) captured rather than applying the main popup timing policy. Existing text registrations and disposal ownership remain unchanged.

No layout, action semantics, focus policy, firmware or persistence change. Owner review remains separate; physical High Contrast/DPI appearance is not established by source changes alone.

## LBS-310 — continuous keyboard focus (v2.0.5.0; historical, superseded by Adaptive Satin)

The accepted Premium Satin v2.0.4.0 material is the visual baseline. Only the focus indicator changes: a thin continuous rounded inner perimeter, with the existing exterior selection/hover/pressed contours and surfaces preserved. The implementation uses the following concept-derived tokens for physical owner review:

| Focus role | Ink |
| --- | --- |
| Neutral | #C3CAD0 |
| Selected / checked | #FF9189 |
| Primary red action | #FFF0ED |

The shared renderer uses a 1.5 design-unit stroke (minimum 1.5 device pixels), a 3-unit nominal inset, and a 2-unit corner radius; the field container has its own existing geometry. The actual outline scales with the owning control's rendering scale. Focus does not recolor the underlying Satin material or change geometry, fonts, status roles or selection. Existing continuous row contours, alias underline and native caret are retained for their navigation and editing semantics. Keyboard focus visibility follows each existing input owner, including the F04 exception. System High Contrast keeps the existing system-color cue and OS-owned controls remain native. See the [focus ownership inventory](architecture/INPUT_FOCUS_POLICY.md). Physical owner acceptance of the implementation remains separate from automated native qualification.


## LBS-310 — Adaptive Satin keyboard focus (v2.0.6.0)

The owner-approved corrective direction supersedes the earlier three-color perimeter. Regular-theme focus ink is uniformly Satin Silver (#E4E6E9, RGB 228/230/233), independent of the action or selection role. Preserve v2.0.4.0 Premium Satin material, layout, typography, and existing semantic red selection, press and hover. No glow, shadow, animation or new focus target.

| Geometry family | Existing control surface |
| --- | --- |
| Circle | Header information/refresh, close, scene action glyphs, scene symbol choices |
| Capsule | Autostart switch, following its actual track rather than its host rectangle |
| Curved tab edge | Scene navigation, following the top and shoulders without crossing the lower seam |
| Four short corner marks | Boot/Manage/default rows, settings navigation and tiles, dropdown list rows; preserve tint and independent Ctrl chevrons |
| Rounded contour | Framed actions, confirmations, segmented choices and closed target selector |
| Underline | Actual scene name and alias edit field; native caret and selection stay native |
| Short brackets | Inline actions and actionable header status link |

Use nominal 1.25 design-unit stroke (minimum 1.25 device pixels) for thin contours and 1.5 design units (minimum 1.5 device pixels) for short cues, a nominal 2–3 unit inset where the existing surface permits, and geometry-dependent radii. Existing directional chevrons retain their crisp tip raster. Preserve separate semantic hover marks; silver is not painted over the red hover underline. Nominal silver contrast is approximately 14.06:1 against #191919, 10.55:1 against #303030, 3.75:1 against #E1251B and 3.70:1 against #E12920. Validate actual captured contrast, not merely nominal tokens. Preserve F04/F10 and native UI-state visibility rules, system-color High Contrast paths and OS-owned controls. See the [focus ownership inventory](architecture/INPUT_FOCUS_POLICY.md). Native hosted synthetic 100%/250% geometry is not proof of physical monitor or OS High Contrast switching; owner visual acceptance remains separate.

## LBS-345 — secondary Premium Satin surfaces

The owner selected the first four-column mockup documented in [LBS-345](https://github.com/SaschaP1980/LenovoBootSelector/issues/345) as a material/style reference, not a pixel-exact specification. The active development basis is v2.0.6.0; the Adaptive Satin focus contract above remains authoritative. The following scoped material choices supersede the earlier matte-list and settings-heading roles only in the explicitly designated surfaces. Native qualification is recorded in the Issue evidence; physical owner acceptance remains separate.

- Shared opt-in SecondaryRow material: neutral semantic base RGB 31/31/31, channel lift +10 over the first 30% of height, a single device-pixel upper edge at base +16. Apply to ordinary visible idle Classic/Manage boot rows and idle default picker rows. Preserve row heights, layout, glyphs, marker and action identities. Selected, pending, hidden, hover, drag-source, disabled, alias editing, and High Contrast paths retain existing flat treatments; focused idle rows retain the independent Adaptive Satin overlay. Isolated row-only fixtures without the shared typed painter retain native background painting.
- Passive Further Settings group headings: RGB 37/37/37 base with +10 lift over 88% of height, top corner radius 4 design units, display-only ink RGB 255/118/109, 8-design-unit text inset within the existing heading rectangle. Existing group heights, action controls, choice semantics, localization and Startup View remain. High Contrast or unavailable embedded type preserves the prior matte label. The heading is noninteractive.
- Classic/Manage section captions and the classic Configuration caption use the same display-only red ink without a filled surface; these captions are hidden in Boot Scenes. Settings language subheading uses its existing font, dimensions and fallback ink with the grouped heading material. In High Contrast the label also removes the decorative text inset.
- Settings operation rows retain intentional matte bodies and existing separators, with a 4-design-unit visual bottom radius only on the last row of each operation group. The actual native rectangle, semantic hover/pressed/disabled paints, action dispatch and focus geometry remain independent. Existing language/Startup View choice borders and the two-part Autostart hover/toggle surface are intentional exceptions; preserve their ownership and geometry.
- Manage bottom action area uses the existing shared Chrome panel, with native fallback; existing Undo/Cancel/Save/Reset controls, geometry and version footer are unchanged.
- Existing menu bands, scrollbars, native/OS-owned surfaces, read-only content and accepted scene/tab/header/footer/tooltip treatments remain unchanged. Other dialogs and comparative paint/GDI performance still require the documented audit before release.

## LBS-345 owner-acceptance Hotfix — Findings 01–08

The owner approved all eight refinements after reviewing the published v2.0.7.0. These scoped decisions supersede only the directly conflicting material tokens above; all other accepted surfaces are protected.

- The noninteractive brand title uses original Lenovo Red RGB 225/37/27 (#E1251B) at its existing font, placement and graphite header. This is a deliberate brand-identity color choice, not a new contrast target for action text. Other semantic and heading ink remains unchanged. At the nominal #191919 graphite base the contrast is approximately 3.75:1; do not claim a general 4.5:1 text contrast pass from this choice.
- All seven settings category headings use one composition owner, heading font, display ink, localized uppercase text, height 24 design units and inset 8. Normal-case menu labels and subordinate text are retained. The heading rectangles meet the existing action rows without dark gaps; the actual action geometry, window height and choice semantics remain unchanged.
- The Startup view sublabel uses the same graphite group body (RGB 37/37/37) as the adjacent choice surfaces. Its passive info glyph and label share the existing Premium Satin tooltip with both native choice buttons; F1 on either choice invokes the existing manual tooltip owner without adding a tab stop. The localized hint distinguishes application restart from reopening the window within the running process.
- Regular-theme enabled application-owned custom scrollbars share idle RGB 112/112/112 (#707070), existing hover RGB 255/110/102 (#FF6E66), and original Lenovo Red active drag; track, thumb geometry, wheel/page behavior, High Contrast and disabled fallback remain. No animation or polling. Capture loss/release restores the appropriate pointer state. Native OS scrollbars are not modified.
- SecondaryRow idle material remains scoped to the existing opt-in row owner: base RGB 31/31/31, channel lift +14 over 42% of height, one-device-pixel upper edge +20. Selected, pending, hidden, hover, drag, disabled, alias editing and High Contrast paths retain their existing semantic rendering.
- LBS-310 focus corner clipping is expressly excluded. No focus geometry, firmware, privilege, startup preference semantics, storage or power changes are authorized.


## LBS-310 — final Adaptive Satin refinements (v2.0.8.0)

Retain the seven approved geometries and Satin Silver (#E4E6E9). These adjustments supersede only the applicable previous focus geometry, not the current secondary Premium Satin materials or any input behavior.

- **Wide-row corners:** use the measured visible client surface, intersected with actual ancestor client clipping and the footprint of the visible front-layer overlay scrollbar for the known EntryList/EntryContent and AuxiliaryViewport/AuxiliaryBody owners. No fixed scrollbar reservation. Inset the four short marks relative to that surface at actual graphics DPI; no row/content/hit geometry change. A fully obscured row has no fabricated cue. Preserve original contextual reorder arrow geometry and focus tint. The settings tile shares the visible-surface calculation; navigation/default picker use the existing row owner. Scene dropdown row width already excludes its distinct gutter and rows are shown/revealed by its existing layout. Focused descendant invalidation follows real viewport/content/overlay changes; no polling or focus/scroll changes from paint.
- **Inline brackets:** retain text-relative placement, reduce nominal span to 65 percent of native font height (bounded by host), use smooth curved ends and 1.25-unit stroke. Existing hover underline and label/hit geometry stay independent; no animation or new control.
- **Framed actions:** prefer 4 design units instead of 3 for inner contour inset when the centered text/glyph dimensions permit complete stroke clearance. Compact actions retain the previous qualified inset, no forced change to text, control geometry, outer border, semantic colors or native default/cancel. High Contrast retains existing system-owned path. Preserve normal-theme single ink and actual contrast requirements.

Physical acceptance remains separate; see the native refinement tests and [focus policy](architecture/INPUT_FOCUS_POLICY.md).

### LBS-355 — input-method-aware Adaptive Satin visibility

The accepted geometry, stroke and Satin Silver ink remain unchanged. In the installed ordinary-theme application the shared transient input-modality owner supersedes the earlier per-control/F04/F10 always-visible presentation exceptions: pointer press and wheel interaction suppress the keyboard-only adornment, the first keyboard input restores it on the actual focused control, and hover does neither. The clicked focus owner (or logical row GUID) remains the native keyboard target. Native caret and selection, semantic feedback, system High Contrast, OS-controlled dialogs and native menu selection retain their respective ownership. See [Input Focus Policy](architecture/INPUT_FOCUS_POLICY.md#lbs-355--application-local-modality-policy). No geometry or action-admission change is intended.

### LBS-351 — Saved scene deletion confirmation

Use the shared regular dialog shell, warning glyph, integrated header/close affordance, scrollable content and existing semantic Cancel/Delete actions. The structured information block supports an optional non-focusable glyph alongside its measured value; blocks without a glyph retain their existing layout. Saved target and power intent icons are passive and use cached category presentation and existing scene glyph geometry. The summary wraps rather than eliding meaningful values. High Contrast follows system ink/surfaces and existing native action fallback; no additional input modality or action admission is introduced. Actual OS High Contrast and owner visual acceptance remain separate from synthetic DPI coverage.

### LBS-364 — Scene editor compact hierarchy

In v2.0.14.0 the scene editor used explicit baseline coordinates rather than a post-layout insertion offset: aligned secondary metadata, appearance and behavior grouping, two subtle separators, full-size saved-card preview and a status row above Cancel/Save within 390 × 742 design pixels. Scene target selectors alone use neutral RGB 50 selected, 58 hovered and 65 pressed surfaces, distinct neutral border tones and the persistent selected-row marker/check; the shared keyboard-only Adaptive Satin geometry, system High Contrast colors, category ink and existing scrollbar accent retain their owners. Disabled fields use neutral ink. Preview management glyphs retain native disabled controls and saved-card geometry but no tactile contour in ordinary contrast. The scene Restart renderer uses a round-capped circular arc and compact arrowhead in a shared 24-unit reference, scaled once by each scene glyph consumer; Shutdown and non-scene action geometry remain unchanged. Exact appearance is subject to owner acceptance.

### LBS-364 — Owner-approved Hotfix composition (v2.0.14.1)

The approved concept is a visual direction, not a literal pixel replacement. The 390 × 793 scene editor keeps exact card size and existing palette/materials; no Optional label, equal left/right metadata, regular power values, increased label/helper spacing and a distinct left-aligned semantic footer status. Draw canonical Lenovo red at one design pixel between appearance, behavior, preview and footer, plus a measured horizontal header accent. High Contrast uses system ControlText instead. At fractional DPI anchor the header accent to the measured lower edge so independent coordinate rounding cannot leave a seam. The shared scene Restart arrow follows a 305-degree arc and clear compact arrowhead; the power-choice optical size increases without changing Shutdown. No symbol remains a real exclusive choice and suppresses the preview glyph. No changes to native input, persisted theme IDs, card geometry or safety owners.

### LBS-364 — v2.0.14.2 scene editor polishing

Keep the 390 x 793 footprint and exact card dimensions. Closed selectors use fixed 36 design pixels while popup rows keep 42; typography and category slots scale independently of the shorter closed field. Enlarge swatches to 34 design pixels with rounded Satin sample contours and the same persistent red selection perimeter/check language as symbol and power choices. The preview uses explicit static Edit hover / Duplicate idle / Delete destructive hover paint only, never native hover or enabled state. Actual saved management behavior and High Contrast remain unchanged. Power choices share one optical scale; the scene Restart arc is centered against Shutdown. Footer status and actions have measured clearance.

Compact two-line closed selector typography uses the actual GDI text metrics to allocate non-overlapping line slots with an inset. Preserve the canonical font sizes when they fit; otherwise reduce only the compact two-line projection in half-point steps, no smaller than 8 points. Single-line and popup text retain their existing typography and popup geometry. Test measured fit rather than a fixed line-height assumption.

### LBS-364 — v2.0.14.3 selection cleanup

The approved final scene editor selection language uses the existing selected perimeters and surfaces, with the established glyph/theme cues, not decorative checkmarks in the three radio groups. Keep hover, press, focus, disabled and system High Contrast paths unchanged. Save and popup row checks retain their distinct meanings. No geometry or palette adjustment.
