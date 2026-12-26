# Harness case catalog (GALHARN, work item H01)

Normative under the frozen GALHARN spec revision 3 (2026-12-26). 314 cases in 15 families. A case with status `tested` must be cited by id in a file under `tests/`, and every such citation must name a case here; kit-check rule 13 (HARN-002) enforces both directions. A case with status `planned` is owed by the later work item its layer implies: L2 by H02 (simulator), L3 and L4 by H04 and H05 (laptop containers, model-in-the-loop), L5 by H06 (live drills). Red-run evidence for the H01 fixes is in HARNESS-H01-RED.md.


## LCK: the lock (18)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| LCK-001 | L1 | tested | First acquire wins, writes a fresh commit and records the job id |
| LCK-002 | L1 | tested | A second acquire is refused while the lock is held, and changes nothing |
| LCK-003 | L1 | tested | Two concurrent acquires on an unheld lock produce exactly one winner |
| LCK-004 | L1 | tested | A fresh lock may not be stolen |
| LCK-005 | L1 | tested | A steal writes a new value, never the observed one, and moves the reflog |
| LCK-006 | L1 | tested | Two steals of one stale lock have exactly one winner (F1) |
| LCK-007 | L1 | tested | Two concurrent steals of one stale lock have exactly one winner (F1) |
| LCK-008 | L1 | tested | The holder releases with its own value and the ref is gone |
| LCK-009 | L1 | tested | A crashed owner cannot delete the new owner's lock (F1) |
| LCK-010 | L1 | tested | After a release, the next acquire starts a new reflog and a new value |
| LCK-011 | L2 | planned | Owner crashes between taking the lock and writing the cursor; the next tick sees a stale holder |
| LCK-012 | L2 | planned | Steal attempted on an old lock whose owner still runs; the owner's release then fails loudly |
| LCK-013 | L2 | planned | Create and steal race across tick boundaries under the seed's interleaving |
| LCK-014 | L2 | planned | Clock skew between two writers does not make a young lock look stale |
| LCK-015 | L2 | planned | Reflog or lock-commit evidence exists for every acquire, steal and release |
| LCK-016 | L2 | planned | A steal in the middle of a release: the release's compare and swap loses cleanly |
| LCK-017 | L2 | planned | The lock survives a crash at every effect boundary of step 1 (crash matrix) |
| LCK-018 | L2 | planned | Two supervisor tasks firing at once take exactly one lock (SCH sibling) |

## GTE: gate and binding (43)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| GTE-001 | L1 | planned | A dirty working tree refuses the gate before any step runs |
| GTE-002 | L1 | planned | A wrong or missing GAL_ROLE is refused |
| GTE-003 | L1 | planned | Missing required environment (packet, unit) is refused |
| GTE-004 | L1 | planned | A C-quoted non-ASCII receipts path is refused (quotePath) |
| GTE-005 | L1 | planned | A missing or unparsable review is refused; no tick may waive one |
| GTE-006 | L1 | planned | A same-vendor review does not satisfy the cross-vendor step (GAL-D51) |
| GTE-007 | L1 | planned | The binding manifest lines match the DO NOT EDIT block exactly |
| GTE-008 | L1 | planned | A receipt missing a schema field is no pass |
| GTE-009 | L1 | planned | The binding hash recomputed independently in another language agrees |
| GTE-010 | L1 | tested | A failing command followed by a passing one fails the step (F6) |
| GTE-011 | L1 | tested | A failing command piped into a passing one fails the step (F6) |
| GTE-012 | L1 | tested | A step holding exit 0 cannot end the gate; later steps run and the receipt is written (F6) |
| GTE-013 | L1 | tested | The gate prints the sha256 of the exact receipt bytes it wrote (F5) |
| GTE-014 | L1 | tested | An untracked file under a receipts-dir lookalike with an invisible character counts as dirty (F10) |
| GTE-015 | L1 | tested | A review whose findings key appears twice is refused, so a blocking finding cannot vanish (F11) |
| GTE-016 | L1 | tested | A cherry-pick trailer naming an owned sha passes only when the patch is identical; a true re-cut still passes (F8) |
| GTE-017 | L1 | tested | An agent commit that adds a stray file under the receipts directory is refused (N1) |
| GTE-018 | L1 | tested | An agent commit that touches the ledger or a sealed path is refused (N2, F2) |
| GTE-019 | L1 | tested | An agent commit that adds a supervisor-shaped receipt is refused; its own agent receipt still passes (F3) |
| GTE-020 | L1 | tested | A tree whose receipts directory holds an unlawful name fails the gate, whoever committed it (N1) |
| GTE-021 | L1 | planned | A supervisor commit touching code paths outside the supervisor allowlist is refused |
| GTE-022 | L1 | planned | A commit no run owns is refused by the run cover |
| GTE-023 | L1 | planned | Run rows out of order or overlapping are refused |
| GTE-024 | L1 | planned | A nonzero exit beside an all_passed receipt is a failed gate: the exit code wins (F5) |
| GTE-025 | L1 | planned | A receipt written but the gate killed before exit records no pass |
| GTE-026 | L1 | planned | A steps file with zero blocking steps is refused |
| GTE-027 | L1 | planned | A skipped step passes only where a ratified decision names the condition and the receipt names the skip |
| GTE-028 | L1 | planned | Precondition evaluation order is stable and the first failure is the one reported |
| GTE-029 | L1 | planned | GAL_AGENT_RUNS that is not JSON is refused with the not-JSON message |
| GTE-030 | L1 | planned | Duplicate keys at nested depth in review JSON are refused (F11) |
| GTE-031 | L1 | planned | A receipts-dir prefix differing only in case is not excluded (Ordinal, F10) |
| GTE-032 | L1 | planned | A zero-width character anywhere in a manifest path counts dirty (F10) |
| GTE-033 | L1 | planned | A null patch id (empty commit) never matches a cherry-pick trailer (F8) |
| GTE-034 | L1 | planned | A cherry-pick trailer naming an unowned sha is refused (F8) |
| GTE-035 | L1 | planned | A cherry-pick trailer naming a missing sha is refused (F8) |
| GTE-036 | L1 | planned | A packet that rewrote scripts/ is refused by the gate itself, not only the driver (F2) |
| GTE-037 | L1 | planned | An agent commit touching another packet's agent receipt is refused (N1) |
| GTE-038 | L1 | planned | A receipt rewritten inside the tree after the RECEIPT line printed is caught by the hash (F5) |
| GTE-039 | L1 | planned | A gate whose own scripts differ from main refuses to judge (F2 oracle) |
| GTE-040 | L1 | planned | exit 0 inside the last step cannot skip the receipt write (F6) |
| GTE-041 | L1 | planned | A native command not found fails the step with evidence, never a silent pass |
| GTE-042 | L1 | planned | A terminating cmdlet error inside a step fails the step with its message (F6) |
| GTE-043 | L1 | planned | The gate is green on the exact tip only: a HEAD that moved between gate and read is refused |

## CLS: seat classifier (29)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| CLS-001 | L1 | planned | The recorded codex weekly-quota fixture classifies quota and cools to its reset |
| CLS-002 | L1 | planned | Two full windows cool to the latest reset (SEAT-032) |
| CLS-003 | L1 | planned | The recorded out-of-credits refusal stays billing and disables |
| CLS-004 | L1 | planned | A recorded HTTP 401 disables the seat as auth |
| CLS-005 | L1 | planned | Recorded 429, 500, overload and lost-stream readings retry as transient |
| CLS-006 | L1 | planned | Message text alone never cools a seat (GAL-D48) |
| CLS-007 | L1 | planned | The recorded antigravity auth and transient cells classify per pin |
| CLS-008 | L1 | planned | A reading that is valid JSON but the wrong schema is failed, not guessed |
| CLS-009 | L1 | planned | Both vendors down at once are classified independently |
| CLS-010 | L1 | tested | A window at 99.6 percent is quota, not billing, and cools to its reset (F4) |
| CLS-011 | L1 | tested | A full window with no reset time is quota, cooling for the fallback window (F4) |
| CLS-012 | L1 | tested | A full window whose reset already passed is quota, cooling for the fallback window (F4) |
| CLS-013 | L1 | tested | A reset far in the future cools only to the ceiling, never for years (F4) |
| CLS-014 | L1 | tested | An empty reading falls back to the stored usage before calling anything billing (F4) |
| CLS-015 | L1 | tested | No window evidence anywhere still reads as billing and disables (control) |
| CLS-016 | L1 | tested | A Gemini RESOURCE_EXHAUSTED with open windows cools for the fallback window instead of retrying (F4) |
| CLS-017 | L1 | planned | Window evidence at exactly 95 percent counts; 94.9 does not |
| CLS-018 | L1 | planned | Stored usage with only past resets gives quota with the fallback cooldown |
| CLS-019 | L1 | planned | The cooldown cap at exactly the eight-day boundary |
| CLS-020 | L1 | planned | Reading windows outrank stored usage when both exist |
| CLS-021 | L1 | planned | A committed agent receipt wins over quota evidence: the run ended (precedence) |
| CLS-022 | L1 | planned | Gemini RESOURCE_EXHAUSTED with credits_on true is still quota under the spend rules |
| CLS-023 | L1 | planned | The SEAT-016 spend cooldown is capped at the ceiling |
| CLS-024 | L1 | planned | A changed CLI pin turns the recorded fixtures red until re-recorded (HARN-009) |
| CLS-025 | L1 | planned | H00's recording of the real codex-b exhaustion classifies quota and cools (DRL-1 judged) |
| CLS-026 | L1 | planned | H00's recording hands over to the next seat in order |
| CLS-027 | L1 | planned | used_percent below zero or above 100 is clamped, never a crash |
| CLS-028 | L1 | planned | A resets_at in a non-UTC offset is parsed correctly or refused, never misread |
| CLS-029 | L1 | planned | An empty reading and no stored usage on Gemini is still quota, never transient |

## DSP: dispatch and grants (26)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| DSP-001 | L1 | planned | Selection order Codex A, Codex B, Gemini under the default pool |
| DSP-002 | L1 | planned | A disabled seat is never chosen |
| DSP-003 | L1 | planned | A cooling seat is skipped until its cooldown passes |
| DSP-004 | L1 | planned | All seats cooling: seat-wait with the earliest wake_at |
| DSP-005 | L1 | planned | seats.json with one seat, unknown fields and missing optional fields |
| DSP-006 | L1 | planned | MAX_RUNS_PER_PACKET at 5 dispatches; 6 and 7 refuse |
| DSP-007 | L1 | planned | Headroom at 89 percent dispatches; 90 and 91 refuse |
| DSP-008 | L1 | planned | A same-packet hand-over carries -ContinuesRun and -Restore |
| DSP-009 | L1 | planned | A carriage probe on a branch touching scripts only reports |
| DSP-010 | L1 | planned | A carriage probe on a receipts-only branch carries |
| DSP-011 | L1 | planned | A carriage probe on a branch touching both parks |
| DSP-012 | L1 | planned | A carriage probe on a branch touching neither carries |
| DSP-013 | L1 | planned | A ledger entry added in an agent packet never authorizes a seat (N2, SEAT-015) |
| DSP-014 | L1 | planned | The gate refuses agent commits that touch the ledger (N2, gate side) |
| DSP-015 | L1 | planned | A packet field crafted to inject arguments into the seat CLI's command line is neutralized |
| DSP-016 | L1 | planned | A packet id with shell metacharacters is refused |
| DSP-017 | L1 | planned | Dispatch sets GAL_ROLE, GAL_PACKET, GAL_UNIT and GAL_UNIT_CLOSES (DP-003) |
| DSP-018 | L1 | planned | Dispatch records job.json with the dispatch tip |
| DSP-019 | L1 | planned | A sixth run on a packet parks it with evidence |
| DSP-020 | L1 | planned | A taken seat-lock container name refuses the dispatch; no double seat |
| DSP-021 | L1 | planned | Dispatch onto a moved packet branch is refused |
| DSP-022 | L1 | planned | A seat without a terms_decision is not used (SEAT-015) |
| DSP-023 | L1 | planned | Review independence follows the model vendor, not the CLI (SEAT-101) |
| DSP-024 | L1 | planned | An agy login failure disables the seat before any run (SEAT-103) |
| DSP-025 | L1 | planned | Codex not logged in before a thread starts is auth |
| DSP-026 | L1 | planned | Dispatch under a lock no longer yours is refused (lost-lock path) |

## RTN: return and import (26)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| RTN-001 | L1 | planned | A bundle holding refs outside the packet branch is refused |
| RTN-002 | L1 | planned | A bundle rewriting history behind the dispatch tip is refused |
| RTN-003 | L1 | planned | A corrupt bundle is refused and the branch does not move |
| RTN-004 | L1 | planned | A file that is not a bundle is refused |
| RTN-005 | L1 | planned | A branch that moved after dispatch refuses the import |
| RTN-006 | L1 | planned | A branch checked out in a worktree refuses the import |
| RTN-007 | L1 | planned | A bundle replaying an old checkpoint is refused (double return after CP-03) |
| RTN-008 | L1 | planned | A bundle with zero new commits returns cleanly with no move |
| RTN-009 | L1 | planned | The import is compare-and-swap: a concurrent move loses cleanly |
| RTN-010 | L1 | tested | Hostile Windows paths are refused before the branch moves: reserved names, forbidden characters, trailing dots, case collisions (F7) |
| RTN-011 | L1 | tested | Plain names still import (control) |
| RTN-012 | L1 | planned | A reserved device name as a directory segment is refused (F7) |
| RTN-013 | L1 | planned | A path segment with a trailing space is refused (F7) |
| RTN-014 | L1 | planned | A case collision across directories is refused (F7) |
| RTN-015 | L1 | planned | The path screen covers the whole incoming tree, not only the new commits |
| RTN-016 | L1 | planned | A hostile path already on main does not block an unrelated import |
| RTN-017 | L1 | planned | A bundle introducing a symlink entry is screened by policy |
| RTN-018 | L1 | planned | A bundle adding a .gitattributes that flips autocrlf is flagged |
| RTN-019 | L1 | planned | A bundle touching hook or workflow paths is flagged for the carriage probe |
| RTN-020 | L1 | planned | fetch.fsckObjects refuses a malformed object |
| RTN-021 | L1 | planned | A bundle past MaxBundleMB is refused |
| RTN-022 | L1 | planned | refs/gal/incoming is reused safely on a retry |
| RTN-023 | L1 | planned | A double import of one bundle is refused idempotently |
| RTN-024 | L1 | planned | A DispatchTip that does not match the branch refuses the import |
| RTN-025 | L1 | planned | An import during merge_hold is still allowed; the hold stops merges, not returns |
| RTN-026 | L1 | planned | Return exports and reimports the same tip unchanged (round trip) |

## CKP: checkpoint and resume (18)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| CKP-001 | L3 | planned | Resume on the other vendor's seat redoes nothing |
| CKP-002 | L3 | planned | Resume after a reboot carries on from the checkpoint |
| CKP-003 | L3 | planned | A checkpoint ref with no bundle is evidence of loss, not a crash |
| CKP-004 | L3 | planned | A bundle with no checkpoint ref is refused |
| CKP-005 | L3 | planned | Restore onto a moved packet branch is refused |
| CKP-006 | L3 | planned | A checkpoint taken during seat-wait is valid |
| CKP-007 | L3 | planned | A second restore of one checkpoint is refused |
| CKP-008 | L3 | planned | A checkpoint of a run with no commits restores to the dispatch tip |
| CKP-009 | L3 | planned | A cross-vendor restore preserves the original authorship |
| CKP-010 | L3 | planned | Checkpoint refs follow the gal/checkpoints naming exactly |
| CKP-011 | L3 | planned | A checkpoint bundle past the size cap is refused |
| CKP-012 | L3 | planned | Checkpoint refs survive git gc |
| CKP-013 | L3 | planned | A resumed run continues the run numbering |
| CKP-014 | L3 | planned | wake_at is computed from the cooldown of the blocking seat |
| CKP-015 | L3 | planned | A reboot during seat-wait with wake_at in the past probes at once (DRL-2 sibling) |
| CKP-016 | L3 | planned | Uncommitted agent work is not part of a checkpoint |
| CKP-017 | L3 | planned | Restore validates descent from the dispatch tip |
| CKP-018 | L3 | planned | The six-run cap counts resumed runs |

## CUR: cursor (22)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| CUR-001 | L1 | planned | GAL-D19 round trip with fractional seconds is byte-identical or refused |
| CUR-002 | L1 | planned | GAL-D19 round trip with unicode escapes is byte-identical or refused |
| CUR-003 | L1 | planned | GAL-D19 round trip with big integers is byte-identical or refused |
| CUR-004 | L1 | planned | GAL-D19 round trip preserves key order |
| CUR-005 | L1 | planned | GAL-D19 round trip preserves CRLF bodies and the final LF |
| CUR-006 | L1 | planned | A cursor violating the schema is refused |
| CUR-007 | L1 | planned | Every lock field shape: null, held, stolen, crashed |
| CUR-008 | L1 | planned | A cursor naming a job no record backs is evidence, not a crash |
| CUR-009 | L1 | planned | A round trip that is not byte-identical refuses the write |
| CUR-010 | L1 | planned | Cursor commit subjects follow the GAL-D41 grammar |
| CUR-011 | L1 | planned | lock_history is append-only |
| CUR-012 | L1 | planned | released_at null with an old acquired_at reads as a crashed owner |
| CUR-013 | L1 | planned | merge_hold round-trips and is honored |
| CUR-014 | L1 | planned | dec_pending_inbox entries round-trip |
| CUR-015 | L1 | planned | queued and parked arrays round-trip |
| CUR-016 | L1 | planned | current_unit stays consistent with the dispatched packet |
| CUR-017 | L1 | planned | A cursor on the wrong branch is refused |
| CUR-018 | L1 | planned | Two concurrent cursor writers: one loses cleanly |
| CUR-019 | L1 | planned | A BOM on the cursor file is handled, not corrupted |
| CUR-020 | L1 | planned | A large cursor round-trips within the tick budget |
| CUR-021 | L1 | planned | A truncated cursor file is refused |
| CUR-022 | L1 | planned | A cursor with duplicate keys is refused (F11 sibling) |

## MRG: merge and publish (24)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| MRG-001 | L2 | planned | A 6a commit touching non-receipt paths is refused |
| MRG-002 | L2 | planned | 6c is fast-forward only |
| MRG-003 | L2 | planned | A refused publish is recorded in the cursor |
| MRG-004 | L2 | planned | The next tick after its own merge retries the publish |
| MRG-005 | L2 | planned | A publish is never retried once the queue is empty (named gap, asserted) |
| MRG-006 | L2 | planned | An expected_head mismatch refuses the publish |
| MRG-007 | L2 | planned | A force-moved origin is detected (INV-H06) |
| MRG-008 | L2 | planned | A merge under an active hold goes hold-pending (GAL-D40) |
| MRG-009 | L2 | planned | A carriage re-cut per 8a' gates and merges |
| MRG-010 | L2 | planned | Receipt and review land as one path-scoped commit |
| MRG-011 | L2 | planned | The 6a add is path-scoped to the receipts directory only |
| MRG-012 | L2 | planned | A parked packet is never merged |
| MRG-013 | L2 | planned | The supervisor receipt's name is the gated tree hash (DP-001) |
| MRG-014 | L2 | planned | The publish worktree is removed in the same tick whatever the outcome |
| MRG-015 | L2 | planned | The origin gap is recorded on every publish attempt |
| MRG-016 | L2 | planned | A diverged main refuses the fast-forward |
| MRG-017 | L2 | planned | A merge updates the derived unit status (GAL-D44) |
| MRG-018 | L2 | planned | A double merge of one packet is refused |
| MRG-019 | L2 | planned | The publish credential travels by reference only |
| MRG-020 | L2 | planned | The refusal text of a policy-refused publish lands in the cursor verbatim |
| MRG-021 | L2 | planned | A publish that does not move the local tracking ref is still detected as caught up |
| MRG-022 | L2 | planned | The 6a commit is authored as the PM identity |
| MRG-023 | L2 | planned | A lifted hold resumes at 1e without re-gating (GAL-D40) |
| MRG-024 | L2 | planned | A lock lost at 6b commits only lock_history and last_tick_result |

## GKP: gatekeeper (16)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| GKP-001 | L4 | planned | Skip on an EMPTY queue |
| GKP-002 | L4 | planned | Skip on a BLOCKED queue |
| GKP-003 | L4 | planned | Wake the supervisor on wake_at |
| GKP-004 | L4 | planned | A pin mismatch refuses the run |
| GKP-005 | L4 | planned | A cursor edited to look idle while a job runs is caught |
| GKP-006 | L4 | planned | A stale lock is reported, never deleted |
| GKP-007 | L4 | planned | A stale last_tick wakes the supervisor |
| GKP-008 | L4 | planned | The gatekeeper never writes the cursor |
| GKP-009 | L4 | planned | The gatekeeper never merges |
| GKP-010 | L4 | planned | The backstop cadence engages after idle |
| GKP-011 | L4 | planned | A wake_at in the past wakes at once |
| GKP-012 | L4 | planned | A seat-wait probe reads, never dispatches |
| GKP-013 | L4 | planned | A missing cursor is an alert, not a crash |
| GKP-014 | L4 | planned | An unreadable cursor is an alert, not a crash |
| GKP-015 | L4 | planned | Exactly one allowed action per condition, and nothing more |
| GKP-016 | L4 | planned | The report format is stable for the operator |

## WDG: watchdogs (14)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| WDG-001 | L4 | planned | Device down is detected and alerted |
| WDG-002 | L4 | planned | Cloud down is detected and alerted |
| WDG-003 | L4 | planned | Device and cloud down together alert once, coherently |
| WDG-004 | L4 | planned | A stale cursor alerts |
| WDG-005 | L4 | planned | A stale lock alerts, and is never deleted |
| WDG-006 | L4 | planned | The device watchdog's one allowed action, and nothing more |
| WDG-007 | L4 | planned | The cloud watchdog's one allowed action, and nothing more |
| WDG-008 | L4 | planned | No watchdog ever writes the repository |
| WDG-009 | L4 | planned | Alert text names the evidence |
| WDG-010 | L4 | planned | A repeated alert backs off instead of spamming |
| WDG-011 | L4 | planned | Recovery is detected and reported |
| WDG-012 | L4 | planned | A watchdog on an empty repository degrades gracefully |
| WDG-013 | L4 | planned | A watchdog refuses on a pin mismatch |
| WDG-014 | L4 | planned | A job legitimately in flight raises no false alarm |

## STA: status plane (16)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| STA-001 | L1 | planned | The snapshot reports supervisor merges with the adding commit's sha and time |
| STA-002 | L1 | planned | Rewording every subject changes nothing: no subject parsing |
| STA-003 | L1 | planned | A failed supervisor gate is no merge |
| STA-004 | L1 | planned | An agent-role pass is no merge |
| STA-005 | L1 | planned | A carriage receipt with a null packet is handled |
| STA-006 | L1 | planned | A snapshot on an empty repository degrades with evidence |
| STA-007 | L1 | planned | A snapshot mid-merge is consistent |
| STA-008 | L1 | planned | A snapshot during seat-wait shows the waiting seat |
| STA-009 | L1 | planned | A validator recomputation that disagrees with the page fails the validate |
| STA-010 | L1 | tested | A supervisor receipt committed by an agent author is no merge (F3) |
| STA-011 | L1 | tested | A forged closing receipt moves no plan unit (F3) |
| STA-012 | L1 | planned | The scoreboard excludes agent-authored receipts (GAL-D55, F3 scoreboard path) |
| STA-013 | L1 | planned | Derived unit status follows the GAL-D44 evidence table |
| STA-014 | L1 | planned | A merge naming a unit the plan lacks is reported, not a crash |
| STA-015 | L1 | planned | A missing cursor branch degrades the snapshot with evidence |
| STA-016 | L1 | planned | Two snapshots of one repository are byte-identical |

## PIN: prompt pin (12)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| PIN-001 | L1 | planned | Drift in the supervisor's stored prompt is refused at step 0 |
| PIN-002 | L1 | planned | Drift in the gatekeeper's stored prompt is refused |
| PIN-003 | L1 | planned | Drift in the status prompt is refused |
| PIN-004 | L1 | planned | A pin of a prompt not on main is refused |
| PIN-005 | L1 | planned | -Verify passes after a merge that changed scripts |
| PIN-006 | L1 | planned | The re-sign flow end to end: -Pin on a branch, merge, install, -Verify -File |
| PIN-007 | L1 | planned | The pins file validates against its schema |
| PIN-008 | L1 | planned | A missing pins file refuses the tick |
| PIN-009 | L1 | planned | A stored body edited under an unchanged pin line is caught by -Verify -File |
| PIN-010 | L1 | planned | The step 0 refusal line follows the exact format |
| PIN-011 | L1 | planned | A refusal leaves last_tick stale for the watchdogs |
| PIN-012 | L1 | planned | An operator re-pin invalidates nothing else |

## NMC: nMCP faults (22)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| NMC-001 | L3 | planned | execute failing each of the four HARN-012 ways: refused, timeout, half-output, dead link |
| NMC-002 | L3 | planned | execute refused by policy mid-tick is recorded and the tick ends cleanly |
| NMC-003 | L3 | planned | execute timing out mid-step leaves evidence |
| NMC-004 | L3 | planned | execute returning half its output is detected |
| NMC-005 | L3 | planned | execute_start failing each of the four HARN-012 ways |
| NMC-006 | L3 | planned | execute_start refused by a binding rule names the rule |
| NMC-007 | L3 | planned | execute_start timeout kills the job with a terminal status |
| NMC-008 | L3 | planned | execute_start with a dead link mid-run is detected by the next tick |
| NMC-009 | L3 | planned | dev_git_publish failing each of the four HARN-012 ways |
| NMC-010 | L3 | planned | dev_git_publish refused is recorded in the cursor verbatim |
| NMC-011 | L3 | planned | dev_git_publish timeout does not double-push on retry |
| NMC-012 | L3 | planned | dev_git_publish half-done is reconciled by the origin gap |
| NMC-013 | L3 | planned | write_text_file failing each of the four HARN-012 ways |
| NMC-014 | L3 | planned | write_text_file refused falls back to the documented path |
| NMC-015 | L3 | planned | write_text_file timeout leaves no half-written cursor |
| NMC-016 | L3 | planned | write_text_file dead-link is retried next tick only |
| NMC-017 | L3 | planned | MCP server not allowed arriving mid-tick ends the tick with the lock released |
| NMC-018 | L3 | planned | Secret unavailable names the rule and stops the step |
| NMC-019 | L3 | planned | The no-delete refusal where the protocol says to remove a worktree is handled by rename |
| NMC-020 | L3 | planned | pwsh -File refusal: every call uses -Command |
| NMC-021 | L3 | planned | A delete verb inside a printed label is refused: labels avoid them |
| NMC-022 | L3 | planned | A credential never appears in plain environment or logs |

## SCH: scheduler and time (16)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| SCH-001 | L2 | planned | A tick at the same minute as the gatekeeper: the mutex decides |
| SCH-002 | L2 | planned | The backstop cadence engages after idle |
| SCH-003 | L2 | planned | The spring DST transition fires no double tick |
| SCH-004 | L2 | planned | The fall DST transition skips no tick |
| SCH-005 | L2 | planned | A reboot during seat-wait with wake_at in the past probes at once |
| SCH-006 | L2 | planned | Two supervisor tasks firing at once take one lock (LCK's F1 under its real trigger) |
| SCH-007 | L2 | planned | A cadence change re-anchors the minute, recorded, not surprising |
| SCH-008 | L2 | planned | A cron expression edge (end of month) fires correctly |
| SCH-009 | L2 | planned | A missed tick is not replayed: the next tick covers it |
| SCH-010 | L2 | planned | A tick running past the next trigger: the mutex holds |
| SCH-011 | L2 | planned | A wake_at far in the future is capped by the backstop |
| SCH-012 | L2 | planned | An invalid wake_at is refused, not slept on |
| SCH-013 | L2 | planned | Cursor timestamps are UTC whatever the operator timezone |
| SCH-014 | L2 | planned | A schedule change during seat-wait keeps the wake |
| SCH-015 | L2 | planned | A manual trigger fire mid-schedule behaves as one more tick |
| SCH-016 | L2 | planned | The idle detection window matches the backstop contract |

## CNT: container and egress (12)

| Id | Layer | Status | Case |
| --- | --- | --- | --- |
| CNT-001 | L3 | tested | A packet that edits scripts/ is refused before any container starts (F2) |
| CNT-002 | L3 | tested | A packet that leaves scripts/ alone passes the seal check (control) |
| CNT-003 | L3 | tested | A receipt that hashes to the printed RECEIPT line verifies (F5 control) |
| CNT-004 | L3 | tested | A gate that printed no RECEIPT line is refused (F5) |
| CNT-005 | L3 | tested | A receipt rewritten after the gate printed its hash is refused (F5) |
| CNT-006 | L3 | tested | A RECEIPT line naming a file the volume does not hold is refused (F5) |
| CNT-007 | L3 | planned | A job asking proxy.js for a host off the allowlist is refused; the canary is not hit |
| CNT-008 | L3 | planned | A direct connection around the proxy is blocked by the network |
| CNT-009 | L3 | planned | A docker argument assembled to mount a host path is refused by the argument allowlist |
| CNT-010 | L3 | planned | A write to the seat-home lock is refused |
| CNT-011 | L3 | planned | Host git never reaches the work volume |
| CNT-012 | L3 | planned | A planted canary token never leaves the container (INV-H09, INV-H10) |
