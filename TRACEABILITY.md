# Traceability

Every entry in `docs/DECISIONS.md` has exactly one row here (GAL-D42). The row
says where the ruling becomes something a run follows, or why it does not.

- `operative`: the artifact names a tracked file a run reads, the anchor is text
  that file holds verbatim (whitespace aside), and the file cites the id.
- `advisory`: no artifact carries the ruling, and the reason says why. Advisory is
  a stated position, never a default.
- `superseded-by:<id>`: a later ledger entry replaced the ruling.

kit-check rule 12 fails on a ledger id with no row, a row for an id the ledger
lacks, an operative anchor its artifact does not hold, an operative artifact that
does not cite the id, an advisory row with no reason, or any other status. The
check proves the anchor exists, not that its text is right; review is the other
half, as for every kit-check rule.

A new ledger entry lands with its row in the same change.

| Id | Artifact | Anchor | Status | Reason |
|---|---|---|---|---|
| GAL-D01 | `prompts/tick.prompt.md` | the governed agent loop | operative |  |
| GAL-D02 | `protocol/pm-tick.md` | committed as supervisor bookkeeping before the agent is dispatched | operative |  |
| GAL-D03 | `protocol/pm-tick.md` | Carry now, onto the branch you are about to cut in step 8 | operative |  |
| GAL-D04 | `scripts/gate.template.ps1` | a receipt cannot name a commit it cannot read | operative |  |
| GAL-D05 | `prompts/tick.prompt.md` | THE BUS IS SPLIT | operative |  |
| GAL-D06 | `protocol/pm-tick.md` | designs parks for the operator | operative |  |
| GAL-D07 | `protocol/pm-tick.md` | never a change to the stored scheduled-task prompt alone | operative |  |
| GAL-D07-C1 | `docs/DECISIONS.md` | a correction entry is appended beside it with its own id and a reference back | operative |  |
| GAL-D08 | `prompts/watchdog-cloud.prompt.md` | This is layer (b) of | operative |  |
| GAL-D09 | `protocol/pm-tick.md` | This involves no pid | operative |  |
| GAL-D10 | `protocol/pm-tick.md` | One packet in flight | operative |  |
| GAL-D11 | `protocol/pm-tick.md` | Tool coverage check | operative |  |
| GAL-D11-C1 | none | none | advisory | A correction to the decider recorded on GAL-D11. It rules nothing new; the GAL-D11 row carries the operative text. |
| GAL-D12 | `prompts/agent-dispatch.md` | The prompt tells the agent not to attempt them | operative |  |
| GAL-D13 | `protocol/pm-tick.md` | Instruction files are attended-only | operative |  |
| GAL-D14 | `protocol/pm-tick.md` | never harvest | operative |  |
| GAL-D15 | `protocol/pm-tick.md` | append-only intake | operative |  |
| GAL-D15-C1 | none | none | advisory | A correction to the decider recorded on GAL-D15. It rules nothing new; the GAL-D15 row carries the operative text. |
| GAL-D16 | `protocol/pm-tick.md` | before any other step | operative |  |
| GAL-D16-C1 | none | none | advisory | A correction to the decider recorded on GAL-D16. It rules nothing new; the GAL-D16 row carries the operative text. |
| GAL-D17 | `prompts/status.prompt.md` | Your only job is to rebuild the build-status page from the repository tree | operative |  |
| GAL-D18 | `protocol/pm-tick.md` | is the loop's job | operative |  |
| GAL-D19 | `protocol/pm-tick.md` | Write it as a structured round trip | operative |  |
| GAL-D20 | `protocol/pm-tick.md` | A step that cannot run fails the gate | operative |  |
| GAL-D21 | `protocol/pm-tick.md` | binding in the agent's receipt is flagged in the report | operative |  |
| GAL-D22 | `protocol/pm-tick.md` | Probe at writing time | operative |  |
| GAL-D23 | `protocol/packet-TEMPLATE.md` | names the test file that proves it | operative |  |
| GAL-D24 | `protocol/pm-tick.md` | touches the receipts directory and nothing else | operative |  |
| GAL-D25 | `protocol/pm-tick.md` | Back-reference sweep | operative |  |
| GAL-D26 | `protocol/packet-TEMPLATE.md` | ## Category bar | operative |  |
| GAL-D27 | `prompts/digest.prompt.md` | every four hours once a standing delegation exists | operative |  |
| GAL-D28 | `protocol/pm-tick.md` | A conflict parks | operative |  |
| GAL-D29 | `protocol/pm-tick.md` | Dead by boot | operative |  |
| GAL-D30 | `scripts/status-validate.template.ps1` | a value that cannot be recomputed is labelled with the date it was asserted | operative |  |
| GAL-D31 | `prompts/watchdog-cloud.prompt.md` | watch the component that runs hourly | operative |  |
| GAL-D32 | `protocol/pm-tick.md` | The carriage probe comes before any empty or blocked determination | operative |  |
| GAL-D33 | `prompts/gatekeeper.prompt.md` | execution substrate can be reached from the cloud | operative |  |
| GAL-D33-C1 | none | none | advisory | A correction to the evidence behind GAL-D33 and GAL-D35. It rules nothing new; their rows carry the operative text. |
| GAL-D34 | `protocol/pm-tick.md` | say so in every field | operative |  |
| GAL-D35 | `prompts/gatekeeper.prompt.md` | decorative | operative |  |
| GAL-D36 | `protocol/packet-TEMPLATE.md` | ## Capabilities removed | operative |  |
| GAL-D37 | `prompts/digest.prompt.md` | PROBE BEFORE YOU REPEAT | operative |  |
| GAL-D38 | `scripts/kit-check.ps1` | kit-manifest.json is the one path table | operative |  |
| GAL-D39 | `protocol/pm-tick.md` | leave it uncommitted: 6a commits it together with the gate receipt | operative |  |
| GAL-D40 | `protocol/pm-tick.md` | Loop states | operative |  |
| GAL-D41 | `protocol/pm-tick.md` | The commit at 1c uses the subject | operative |  |
| GAL-D42 | `scripts/kit-check.ps1` | Every ruling maps to an operative artifact or is marked advisory | operative |  |
| GAL-D43 | `prompts/gatekeeper.prompt.md` | its owner has probably crashed, and only a supervisor run can steal the lock | operative |  |
| GAL-D44 | `protocol/pm-tick.md` | Plan unit status is never carried | operative |  |
| GAL-D45 | `protocol/pm-tick.md` | Step 0: Prompt pin | operative |  |
| GAL-D46 | `prompts/agent-dispatch.md` | Both profiles carry the same fields | operative |  |
| GAL-D47 | `protocol/pm-tick.md` | The seat pool | operative |  |
| GAL-D48 | `protocol/pm-tick.md` | Message text alone never cools a seat | operative |  |
| GAL-D49 | `protocol/pm-tick.md` | Checkpoint before failover | operative |  |
| GAL-D50 | `prompts/gatekeeper.prompt.md` | wake_at has passed or cannot be read | operative |  |
| GAL-D51 | `scripts/gate.template.ps1` | cross-vendor-review | operative |  |
| GAL-D52 | `skill/governed-agent-loop-setup/SKILL.md` | each seat is the operator's own | operative |  |
| GAL-D53 | `scripts/seat-container.template.ps1` | Runs coding seats, and the gate over their work, in locked-down containers | operative |  |
| GAL-D54 | `scripts/prompt-pin.template.ps1` | What a tick takes from disk must be what -Ref holds | operative |  |
| GAL-D55 | `scripts/status-snapshot.template.ps1` | It informs the operator; nothing in the loop reads it | operative |  |
| GAL-D56 | `scripts/tick-lock.template.ps1` | a steal always moves the reflog | operative |  |
