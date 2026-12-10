# Input focus ownership (LBS-262)

## LBS-355 — application-local modality policy

The owner-approved successor policy separates native focus, logical identity and the visibility of the keyboard-only adornment. The latest genuine input in the application determines ordinary-theme cue visibility, not how the currently focused control was created. A mouse press (including the same focused control) or wheel interaction hides the keyboard-only cue; native focus stays with the existing focus owner, and an eligible click moves it to the clicked control or its logical row. Hover alone neither changes modality nor moves focus. The first genuine keyboard key-down, including navigation/modifiers, reveals the cue without an additional Tab. A committed mouse reorder retains the moved GUID for the next keyboard action. Refresh/rebuild/owner restoration do not invent input modality or change the logical target.

The implementation uses one transient UI-thread WinForms message observer, scoped to application windows, with no global hook, input consumption/replay, persisted preference or system-wide UI-state override. Preserve all seven Adaptive Satin geometries, one silver ink and existing action, selection, hover, pressed, checked, validation and status semantics. Existing historical regular-theme exceptions for always-visible F04, symbol radio and other focused adornments are superseded in the installed application policy. Native caret/text selection, menu selection, Windows High Contrast and OS-controlled native dialogs retain their own accessibility contracts. Initial application mode is keyboard-visible until actual pointer input; shell tray pointer entry uses the existing mouse event provenance. This is not a change to action admission or boot, power, firmware, persistence or privilege behavior.

The historical inventories below describe prior releases and isolated native fixtures; they are retained as evidence, not alternative current application policy. Implementation and cross-surface qualification are tracked in [LBS-355](https://github.com/SaschaP1980/LenovoBootSelector/issues/355). No complete native acceptance is implied by this specification.


The application distinguishes actual native focus (which control receives keyboard input), the logical target GUID, and presentation of the keyboard cue. Focus changes alone must not invoke a boot, default-target, settings-write or privileged action. No global input hook, synthetic keystroke or system-wide keyboard-cue policy is introduced.

| Surface | Real focus owner | Pointer policy | Keyboard / restoration policy |
| --- | --- | --- | --- |
| Main normal boot rows | Shared selectable LenovoNormalBootKeyboardRow | Left press on a row or its display children transfers native focus, hides custom outline/tint; existing Click alone dispatches selection | Up/Down/Home/End navigation, explicit Enter/Space selection; keyboard input restores cue; GUID and cue survive keyed reconstruction |
| Customize rows, eye and grip | Same native row, logical GUID, existing draft action owners | Left press transfers row focus without keyboard adornment; eye Click toggles; grip retains existing drag path. Hover never focuses. | One roving Tab anchor; arrows/Home/End and page navigation; Ctrl variants reorder. Focused keyboard input restores cue. Hidden rows are navigable. |
| Customize alias editor | Native TextBox and existing Apply/Cancel buttons | Pencil opens and focuses the native TextBox; caret and editor underline remain native/explicit. Pointer Apply/Cancel return to the row without keyboard cue. | Editor retains normal input and shortcuts; Enter/Escape and keyboard Apply/Cancel restore logical row with cue. |
| Customize action area | Native Undo, Cancel, Save buttons | Native button focus and native cues; disabled controls cannot take focus | Tab from list to first enabled action; reverse traversal uses the roving anchor; no implicit action on focus. |
| Main Further Settings / Default navigation | Shared selectable row for full hit surface | Left press on row/label transfers focus before existing modal action; custom cue hidden | Native tab/Enter/Space; owned modal lifetime and owner restoration unchanged. |
| Default-target picker | Shared selectable row per target | Pointer focus before existing selection action; no hover focus | Retain initial focused row and existing native modal keyboard navigation, scrolling and explicit selection. |
| Configuration settings and action buttons | Native Button/CheckBox controls | Native focus and cues; nonselectable autostart label delegates to its actual toggle | Existing native tab order, keyboard activation, availability and modal owner rules. F04 autostart's initial focus outline intentionally remains visible when enabled and focused, even after mouse-open. |
| Header, refresh, restart, update, maintenance and other native dialog controls | Existing native controls | Native button/text focus and activation, existing hover and disabled semantics; no custom global suppression | Retain native tab/dialog focus, default/cancel behavior and owner restoration; existing header actionable status accent and F04/F10 initial focus contracts are intentional exceptions. |
| Scrollbar / wheel | Nonselectable scroll presentation | Mouse wheel or scrollbar changes viewport only, not focus | Existing row-sized SmallChange; form hit-test routes list wheel if focus elsewhere, handled native wheel events cannot scroll twice. |

## Page and Tab behavior

A page is the number of complete row-sized wheel units that fit the current viewport: max(1, floor(LargeChange / SmallChange)). The size adapts to DPI and viewport; it is not a fixed hard-coded number. Page Up/Down move the logical focus by that count and scroll/reveal the target without touching the draft. Ctrl+Page Up/Down and Ctrl+Home/End use one existing Move-ManageEntry call and one Undo checkpoint per actual completed move. Boundaries clamp; reorder no-ops do not add history. Save and Cancel retain their existing meanings.

Explicit Customize entry gives the initial eligible row native focus after reconciliation. Pointer activation hides the initial custom cue; keyboard activation shows it. An empty list has no row target; refresh does not repeat entry focus transfer.

The Manage list is one Tab zone when the inline editor is closed. A roving native TabStop identifies the latest row while all selectable rows remain focusable by arrow/page/explicit focus navigation. Forward Tab from a row targets Undo when enabled, otherwise the next enabled action. Reverse native traversal re-enters the anchor. Native editor child traversal is not globally intercepted. A replaced/removed row restores the surviving GUID or bounded fallback only when focus belonged to that list; background refresh must not steal focus from the action area. No second reorder path or independent icon Tab system is added (LBS-183 remains separate).

## Contextual editing cues (LBS-265)

Ctrl on an admitted focused Customize row reveals the existing hover ink of the grip and pencil and independent up/down chevrons accompanying the four focus corners where reorder is possible. The cue is presentation-only, never a synthetic pointer hover or tooltip. Direction availability follows the existing draft order (including hidden targets); one item has no arrows. The cue is cleared on Ctrl release, pointer focus acquisition, lost focus, disabled/hidden rows, alias entry or drag. Reconciliation restores it only for the same eligible GUID; native alias text input and other focus zones retain their prior behavior. No new persisted state, layout space or command owner.

## Side-popup owner click dismissal (LBS-267)

The main owner remains natively disabled during the two side popups. A separate nonactivating layered hit surface covers the main client area, including the highlighted trigger; it excludes any child overlap and consumes the entire left press/release before invoking the existing CancelButton. The existing dimmer and connector stay visual-only. It is created inside the side-popup modal lifetime and disposed with the dimmer. Native nested modal ownership and the child's enabled state prevent dismissal through a nested dialog. No global hooks, input replay or underlying action dispatch.

## Validation boundaries

LBS-262's defect-specific focused native RED/GREEN test observes real WinForms focus after pointer input, subsequent keyboard reorder and draft ownership; the row-paint test observes the actual custom OnPaint output in an isolated bitmap, not a screen-capture substitute for LBS-247 F04. Retain LBS-178, LBS-179, LBS-197, LBS-229, LBS-247, alias, drag, refresh, language and DPI suites. Hosted WinForms qualification does not imply physical owner acceptance or screen-reader certification.

## Historical focus presentation inventory (LBS-310, v2.0.5.0)

Gold baseline: v2.0.4.0, commit c75737ec89c982e704a48be052fb87f5c75193e8. This update changes the regular-theme focus adornment, not the input owner or activation contract.

| Surface / owner | Regular-theme cue | Modality and exceptions |
| --- | --- | --- |
| Boot and Manage rows, configuration navigation, default target picker (LenovoNormalBootKeyboardRow) | Existing continuous cool contour, tint, contextual chevrons | Retain GUID, roving Tab, pointer suppression and keyboard restoration; no new eye/grip focus target |
| Native flat actions (LenovoFocusButton / LenovoActionButton), Manage actions, dialog confirmations, portable preferences, restart/update, maintenance | Shared rounded inner perimeter, role-aware for selected and primary action controls | Native UI-state policy, no change to default/cancel, keyboard or mouse activation; focus alone never dispatches |
| Header status, information, refresh, auxiliary close, inline glyph buttons | Shared neutral perimeter after existing glyph/hover paint | Retain native UI-state policy, disabled and modal ownership guards |
| Customize button | Shared neutral perimeter | Existing keyboard-cue and pointer activation provenance |
| Settings action tiles and language/startup choices | Shared neutral or selected perimeter | Existing keyboard cue visibility; selection and hover remain independent |
| Settings autostart switch | Shared neutral or selected perimeter | F04 real focus is visible even with hidden native keyboard cues; preserve F10 initial focus policy |
| Scene view tabs, scene actions, target selector and dropdown choice rows | Shared role-aware perimeter | Retain previous real-focus visibility policy, selection and list navigation |
| Scene editor symbol and power choices | Shared neutral/selected perimeter over native radio painting | Native radio group exclusivity and key handling; symbol's existing always-visible focused cue retained; power choice native UI-state policy |
| Scene name field | Shared neutral perimeter on surrounding field | Native edit focus, caret, selection, text input and shortcuts remain owned by TextBox |
| Inline alias editor | Existing underline and native caret | Retain contextual editing focus and restore logical row on Apply/Cancel |
| Tray menus and submenus | Existing selected-item highlight and native menu keyboard handling | Menu selection and pointer hover remain separate; no button perimeter imposed on ToolStrip items |
| Native file chooser and system dialogs | OS-owned cue | No replacement |
| Startup recovery | Shared perimeter when embedded type is available | Existing native Button fallback remains usable without the embedded types |
| Scrollbars, passive cards, labels, status and preview values | No new keyboard target or cue | Retain existing nonselectable/disabled policy |

High Contrast retains system/native cues and existing custom system-color branches. The scoped flat-button and radio paint overrides suppress the legacy focus adornment only during regular-theme base painting; actual HWND focus, UI state and accessible roles remain native. No global interception, input replay, new persisted state or change to action admission is introduced. Existing row contours and native caret/underline are intentional distinct focus owners, not omitted migrations.


## Current focus presentation inventory (LBS-310, Adaptive Satin v2.0.6.0)

The following supersedes only the regular-theme visual cues in the historical inventory. All input ownership and admission rules above remain authoritative. LenovoFocusInk owns the single regular-theme silver token. Independently compiled LenovoNormalBootKeyboardRow binds that token when the application renderer is loaded; its standalone native-test fallback is the same RGB value. Row corner and chevron paint stays with that row owner.

| Existing focus owner | Adaptive Satin cue |
| --- | --- |
| Boot/Manage/default target/navigation row | Four short corners, existing tint, independent directional chevrons |
| Native framed button, scene action, segmented language/startup/power choice | Rounded contour |
| Header information/refresh, auxiliary close, scene glyph buttons and symbol radio | Circle |
| Header actionable status, Customize and inline text action | Short brackets |
| Settings action tiles, scene dropdown choices | Four short corners |
| Settings autostart toggle | Capsule around actual switch track; F04 retained |
| Scene navigation tabs | Curved upper edge and shoulders; no lower seam |
| Closed scene target selector | Rounded contour |
| Scene name / inline alias edit | Lower line; native TextBox caret, text selection and editing remain unchanged |
| Startup recovery button | Shared framed cue when renderer available; existing native fallback |
| Tray menu, OS file chooser / dialogs | Existing native selected-item / OS cues |
| Passive content, nonselectable scrollbars, disabled controls | No new cue or focus target |

High Contrast uses the existing native/system-color branches, including the independent row and alias field. No input replay, new keyboard target, global cue override or change to boot, settings, modal, default/cancel, persistence or privileged action admission. Owner acceptance remains separate from hosted raster qualification.

### Final Adaptive Satin geometry refinement (v2.0.8.0)

The shared LenovoFocusInk visible-surface provider is bound to the independently compiled normal boot row owner; row-only isolated fixtures retain its existing local fallback. Real visible ancestor client bounds and known overlay owner footprints define the corner reference, including default picker and configuration tile owners. The existing scene choice viewport already excludes its scrollbar gutter. The dedicated viewport invalidation registration repaints only the actual focused descendant on layout/overlay change. It neither claims focus nor alters scroll/selection/reveal behavior. Normal-theme framed actions prefer an additional unit of optical separation only with centered content clearance; inline bracket span is shorter with rounded ends. Existing native focus admission, High Contrast, hover, default/cancel, contextual reorder cues and all input/safety contracts remain authoritative.
