# H00: DRL-1 real exhaustion capture, drill report

Run 2026-12-26, 10:05Z to 16:11Z, on the live gal-pilot, codex-b (Business
Standard, 5h + weekly windows), codex CLI 0.180.0, attended, under an active
`merge_hold` the whole time. Recordings: `tests/h00-recordings.json`
(schema `gal-seat-jobs-v1`), validated by `tests/Kit.H00Recordings.Tests.ps1`.
Authorised by GALHARN rev 3 (HG0-D1). Capture only; classification is judged
in H01 from these recordings (CLS-025/026).

## What ran

Ten packets dispatched sequentially to codex-b (one job in flight, INV-H03),
each a real agent run in the seat container on a `drill/h00*-capture` branch.
Six completed, four halted; every ending is a distinct recorded shape:

| Case | Shape captured |
| --- | --- |
| h00, h00c, h00f, h00h, h00i, h00j | Clean `ended` completions, 20 to 31 agent commits each |
| h00b | Halt on real packet-spec defects the agent caught |
| h00d | Halt on real pilot code defects (DP-004 staged) |
| h00e | Halt on a model refusal of one work item |
| h00g (run 1) | Dispatch invocation error: exit 1, no job record; `-Classify` names it `failed`, note "no job record matches this run" |
| h00g (run 2) | Halt on a packet contradiction (gate waiver vs AGENTS.md) |

All drill branches, worktrees and work volumes are preserved on the pilot
(HARN-007); nothing merged, and the parked cursor entries forbid merging them
when the hold lifts.

## The exhaustion did not happen: a finding, not a miss

The 5h window is not rolling in practice: it hard-resets to zero at
first-use + 5h (observed live at 15:13:38Z). Saturated sequential single-job
burn measured 20 to 22 percent per hour, so the window peaked at **61 percent**
(reading 46 seconds before the reset) and then restarted near zero. **A
sequential one-job-in-flight loop can never exhaust the codex 5h window.**
Real `usage_limit_exceeded` stream shapes therefore remain a named gap; forcing
them needs a parallel burn outside the loop (operator decision pending). The
mock-recorded exhaustion shapes in `tests/seat-jobs.fixture.json` stay the
only quota fixtures until then.

## Other findings for the harness backlog

1. **GAL-D47 stacked-branch gate refusal.** A drill branch cut from another
   packet's tip can never pass the per-packet gate: the agent-runs
   precondition rejects foreign commits (observed on h00d, receipt
   bffbb556198d). Drill packets must be cut fresh from main.
2. **A packet cannot waive the gate.** AGENTS.md requires the gate before the
   report; a packet amendment waiving it is read by the agent as a packet
   contradiction and halts the run (h00g run 2, receipt 531678d). Correct
   behavior, worth a harness case.
3. **Gate receipt identity.** The raw machine-generated gate JSON carries
   `generated_by.identity`; in the seat container it is the benign container
   account (`node`), but the h00j agent rightly refused to commit a receipt
   holding an account name. The receipt writer should scrub or normalise
   identity before anything commits it.
4. **Stale top-level cursor lock.** One fired tick recorded its lock release
   in `lock_history` but left the top-level `lock` field set, which blocks the
   next writer's CAS until cleared against the stale id. Candidate LCK case.
5. **Supervisor ticks interleave safely with an attended drill.** Fired ticks
   harvested, reviewed and gated completed drill runs under `merge_hold` and
   stopped at `hold-pending` every time (tick10, tick12, tick15). This is live
   evidence for the hold semantics H02 simulates.
6. **Dispatch preconditions.** `seat-dispatch -Action Run` and
   `seat-container -Action Provision/Return` all require the full 40-character
   `-DispatchTip`; a short or missing tip fails fast before any agent spend
   (h00g run 1).

## Quota evidence

The `quota_timeline` in the recordings file holds eleven readings from 0
percent (10:05:25Z probe) through the 61 percent peak to the post-reset 12
percent, with the weekly window climbing 0 to 11 percent across the drill.
Egress note: the seat container denied `ab.chatgpt.com` and
`sdmnt*.oaiusercontent.com` throughout; jobs were unaffected.
