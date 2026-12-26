---
name: governed-agent-loop-setup
description: Arm a Governed Agent Loop (GAL) in a target repository: ask the ten swap-point questions, parameterize the kit, run setup-loop, create the six scheduled tasks, write the first packet, verify. Use when the user wants an unattended supervisor-plus-coding-agent loop set up for a project, or says "set up the loop", "arm GAL", "governed agent loop for <repo>".
---

# Governed Agent Loop setup

You are arming a supervisory control loop in someone's repository. The loop
is: a scheduled supervisor tick that reads one cursor, harvests the last
agent's delivered commit, reviews it at the delivered tip against a gate
receipt bound to that tip, merges or rejects, and dispatches exactly one new
packet; a cheap gatekeeper in front of it; a daily decision digest; two
watchdogs; and a status task. The kit you are
parameterizing lives in the `governed-agent-loop` repository. Read its
`README.md` (the eleven rules) and `SWAP-POINTS.md` before asking anything. The
eleven rules are not configurable. If a substrate makes one impossible, stop and
report that; do not drop the rule.

Hard constraints on you during setup:

- Never put a credential, token, or connection string into a prompt, a script,
  a cursor, or a chat message. Credentials are passed by reference only
  (`{{SP:4:PUBLISH_CREDENTIAL}}` is a reference name, never a value).
- Never check out the target repo's main branch in the supervisor worktree.
  `setup-loop` refuses to run from main; do not work around that.
- Never hand-run the tick protocol to "get it started". The first scheduled
  tick starts the loop. A hand-run tick is an untraceable actor.
- Never write a ruling into a stored prompt or a handoff. Rulings originate in
  the decision ledger (GAL-D07). If the user decides something during setup
  that is a loop decision, record it as a ledger entry, then reference it.
- If any tool call is denied by a permission or policy layer, stop and report.
  Do not find another route.
- Do not change a scheduled task's model unless the user says the model name
  in their own words.

## Step 0: locate the kit and the target

Find the kit: ask for its path if not obvious (default `D:\dev\governed-agent-loop`
on the reference machine; otherwise a clone of the published repo). Confirm it
contains `protocol/pm-tick.md`, `scripts/setup-loop.template.ps1`,
`scripts/gate.template.ps1`, and `prompts/`. Find the target repo: it must be
an existing git repository with an authoritative product branch. Record both
absolute paths. Do not proceed on a repo with no commits.

## Step 1: the ten swap-point questions

Ask with the question tool, grouped so the user answers in at most three
rounds. Offer the reference value as the recommended default where it is
portable. For each, the token names you will resolve are listed.

1. **Repo root and loop home** (`{{SP:1:REPO_ROOT}}`, `{{SP:1:LOOP_HOME}}`,
   `{{SP:1:MAIN}}`, `{{SP:1:CURSOR_BRANCH}}`, `{{SP:1:CURSOR_WORKTREE}}`).
   Defaults: loop home `ops/pm`, main `main`, cursor branch `ops/pm-loop`,
   worktree `.worktrees/pm-setup`. Ask only for main's name and whether the
   defaults are acceptable.
2. **Gate command and step list** (`{{SP:2:GATE_CMD}}`). What is the
   validation suite? Ask for the exact commands and which are blocking versus
   advisory. Default invocation `pwsh -NoProfile -Command ./scripts/gate.ps1`.
   These fill the SWAP 2 block of `gate.template.ps1`.
3. **Receipts directory** (`{{SP:3:RECEIPTS_DIR}}`). Default
   `docs/gate-receipts/`. This is the only binding exclusion; say so.
4. **Execution substrate** (`{{SP:4:EXEC_START}}`, `{{SP:4:EXEC_STATUS}}`,
   `{{SP:4:SERVICE_ACCOUNT}}`, `{{SP:4:PUBLISH_CREDENTIAL}}`). How does the
   supervisor run a long command and poll it? Which account does it run as?
   Which credential reference does the governed publish use (GAL-D18; a
   different secret from the agent's)? Is the substrate reachable from the
   cloud, or only from a shell on the machine? The reference is a governed MCP
   execution runtime under a Windows service account, reachable from the cloud.
   If the answer is "the shell in my scheduled task", record that, note that
   liveness must still key on terminal status, not pid, and note that every
   trigger of the supervisor will then be device-bound (GAL-D33), which is a
   known weakness to write into the target's ledger and a reason the gatekeeper
   cutover in step 4 is not available.
5. **Agent seats and grant** (`{{SP:5:AGENT_TOOL_GRANT}}`,
   `{{SP:5:AGENT_TIMEOUT_MS}}`, and the file `{{SP:1:LOOP_HOME}}/seats.json`).
   Which seats, in which order, and for each the exact model and effort for normal
   and for hard packets (ask the user to name them; do not pick). Offer
   the example in `protocol/seats.schema.json` as the reference. A seat id is a
   label such as `codex-a`, never an email, a name or an account id. A second seat
   of one vendor needs an entry in the target's ledger, decided by the user, saying
   that each seat is the operator's own and the vendor permits this use (GAL-D52).
   Ask how they know, and write down any condition the vendor set. Put the entry's id
   in `terms_decision`; without it that seat is passed over. `credits` is false
   unless the user says that seat may spend paid credits. The grant is the commands
   a packet usually needs beyond the base grant in `agent-profiles.json`, each in
   backticks and separated by a comma and a space, or `none`. The gate command is
   always granted, so the agent can self-gate (rule 8). The user logs each seat in,
   inside the seat container, in step 3a; never do that for them. For an `antigravity` seat, ask
   the user to read back from its `/config` screen that telemetry and AI credits are
   both off before it sees private code, and do not go on until they have. Step 3a has
   the commands.
6. **Scheduler** (`{{TICK_TASK_NAME}}`, `{{GATEKEEPER_TASK_NAME}}`,
   `{{DEVICE_WATCHDOG_TASK_NAME}}`, `{{STATUS_TASK_NAME}}`,
   `{{TICK_BACKSTOP_CRON}}`). Default: Claude scheduled tasks, gatekeeper
   hourly, supervisor fired by the gatekeeper with a sparse self-schedule as a
   backstop (`0 */6 * * *`), decision session daily (every 4h once a standing
   delegation exists, see step 4), device watchdog every
   4h, cloud watchdog every 6h, status every 2h. Confirm cadences and the
   user's time zone. Offset the gatekeeper a few minutes ahead of the
   supervisor's backstop so the two do not collide on the same minute.

   Also collect a MODEL TIER for each of the six tasks (swap point 10). Ask the
   user to name each model; never pick one. The reference assignment, with
   reasons, is in `SWAP-POINTS.md`: strongest for the supervisor and the
   decision session, cheapest adequate for the gatekeeper and both watchdogs,
   cheap for status. A device-bound task carries its model in a signed session
   request and cannot be changed through the API afterwards, so this is a
   create-time decision, not a tuning knob.
7. **Exclusive resources** (`{{SP:7:EXCLUSIVE_RESOURCES}}`). What does the
   gate need exactly one of (a database, a port, a container daemon)? Each one
   becomes a fail-closed precondition in SWAP 7 and a reason the tick runs one
   packet at a time. The gate's container has no network, so each one must also be
   able to start inside the seat image (GAL-D53).
8. **Decision ledger** (`{{SP:8:LEDGER_PATH}}`, `{{SP:8:DEC_QUEUE_PATH}}`).
   Defaults `docs/DECISIONS.md` and `<loop home>/DEC-PENDING.md`.

Also collect the unnumbered values: `{{PROJECT_NAME}}`, `{{PM_IDENTITY}}`
(the supervisor's commit identity, distinct from the operator's),
`{{PRODUCT_INVARIANTS}}` (the product's hard invariants, pasted or pointed at; they
go into `AGENTS.md` as written, and the review reads them there), `{{AGENT_RULES_FILE}}` (always `AGENTS.md`, which
every profile reads; do not ask), `{{PROJECT_STATE_FILE}}`,
`{{BUILD_STATE_FILE}}`, and the timing values `{{LOCK_STALE_MINUTES}}` (50),
`{{LIVENESS_GRACE_MINUTES}}` (10), `{{WATCHDOG_STALE_HOURS}}` (3),
`{{CLOUD_WATCHDOG_STALE_HOURS}}` (8), and the two queue openings the supervisor
writes and the gatekeeper keys on, `{{QUEUE_EMPTY_PHRASE}}` (`EMPTY`) and
`{{QUEUE_BLOCKED_PHRASE}}` (`BLOCKED, NOT EMPTY`). Defaults in parentheses
are the reference values and are fine for a first loop. `{{TICK_TASK_ID}}` is
the supervisor task's scheduler id and is collected in step 4 once that task
exists.

For the status plane (GAL-D17), also collect: `{{SP:9:REGISTRY_FILE}}` (the
project's structured registry that seeds `plan.json`, or none),
`{{THROUGHPUT_WINDOW_START}}` (the date the capacity model last changed; the
first dispatch if unknown), `{{LAST_DEPLOY_COMMIT}}` (the last recorded deploy on
main), `{{STATUS_TASK_NAME}}` and, after the first hand publish of the page,
`{{STATUS_ARTIFACT_URL}}`. The page is published once by hand with a seed snapshot
before the status task exists, so the task has a URL to republish.

## Step 2: parameterize

Copy the whole kit to a scratch directory outside the target repo, resolving
every `{{...}}` token above in the copy. Nothing in the kit itself is edited, and
nothing is written into the target yet: step 3's setup-loop reads the resolved
copy as its `-KitRoot` and places each file. `kit-manifest.json` at the kit root
is the path table of record (GAL-D38); this table restates every target it
declares, and the kit's tests fail if the two disagree. Destinations, written
with the swap-point tokens you resolved in step 1:

| Kit | Target |
|---|---|
| `protocol/pm-tick.md` | `{{SP:1:LOOP_HOME}}/pm-tick.md` (setup-loop copies it; resolve first) |
| `protocol/packet-TEMPLATE.md` | `{{SP:1:LOOP_HOME}}/packet-TEMPLATE.md` |
| `prompts/agent-dispatch.md` | `{{SP:1:LOOP_HOME}}/agent-dispatch.md` |
| `prompts/agent-rules.md` | `AGENTS.md`, unless the target already has one |
| `protocol/agent-profiles.json` | `{{SP:1:LOOP_HOME}}/agent-profiles.json` |
| `protocol/agent-profiles.schema.json` | `{{SP:1:LOOP_HOME}}/schema/agent-profiles.schema.json` |
| `protocol/seats.schema.json` | `{{SP:1:LOOP_HOME}}/schema/seats.schema.json` |
| `protocol/loop-state.schema.json` | `{{SP:1:LOOP_HOME}}/schema/loop-state.schema.json` |
| `protocol/gate-receipt.schema.json` | `{{SP:1:LOOP_HOME}}/schema/gate-receipt.schema.json` |
| `protocol/review.schema.json` | `{{SP:1:LOOP_HOME}}/schema/review.schema.json` |
| `protocol/plan.schema.json` | `{{SP:1:LOOP_HOME}}/schema/plan.schema.json` |
| `protocol/status-snapshot.schema.json` | `{{SP:1:LOOP_HOME}}/schema/status-snapshot.schema.json` |
| `scripts/gate.template.ps1` | `scripts/gate.ps1`, SWAP 2 and SWAP 7 blocks filled |
| `scripts/setup-loop.template.ps1` | `scripts/setup-loop.ps1` |
| `scripts/status-snapshot.template.ps1` | `scripts/status-snapshot.ps1` |
| `scripts/status-validate.template.ps1` | `scripts/status-validate.ps1` |
| `scripts/prompt-pin.template.ps1` | `scripts/prompt-pin.ps1` |
| `scripts/seat-container.template.ps1` | `scripts/seat-container.ps1`, SWAP 1 and SWAP 3 defaults set to the step 1 values |
| `scripts/seat-dispatch.template.ps1` | `scripts/seat-dispatch.ps1`, SWAP 1 and SWAP 2 defaults set to the step 1 values |
| `scripts/seats.template.ps1` | `scripts/seats.ps1`, SWAP 1, SWAP 3 and SWAP 8 defaults set to the step 1 values |
| `scripts/tick-lock.template.ps1` | `scripts/tick-lock.ps1` |
| `container/Dockerfile` | `{{SP:1:LOOP_HOME}}/container/Dockerfile` |
| `container/git-guard.sh` | `{{SP:1:LOOP_HOME}}/container/git-guard.sh` |
| `container/proxy.js` | `{{SP:1:LOOP_HOME}}/container/proxy.js` |
| `container/egress.json` | `{{SP:1:LOOP_HOME}}/container/egress.json` |
| `status/build-status.template.html` | `{{SP:1:LOOP_HOME}}/status/build-status.html` |
| `docs/DECISIONS.md` | `{{SP:8:LEDGER_PATH}}`, with a heading for the project's own entries appended |
| (generated) | `CLAUDE.md`, holding only `@AGENTS.md` |
| (generated) | `{{SP:8:DEC_QUEUE_PATH}}`, empty, with the kit's header |
| (generated) | `{{SP:1:LOOP_HOME}}/plan.json` |
| (generated) | `{{SP:1:LOOP_HOME}}/seats.json` |
| (generated) | `{{SP:1:LOOP_HOME}}/loop-state.json`, on `{{SP:1:CURSOR_BRANCH}}` only |
| (generated) | `{{SP:3:RECEIPTS_DIR}}`, which holds gate receipts, reviews and agent receipts |
| (generated) | `{{SP:1:LOOP_HOME}}/prompts/tick.prompt.md`, the resolved tick prompt ending in its PROMPT PIN line (GAL-D45) |
| (generated) | `{{SP:1:LOOP_HOME}}/prompt-pins.json`, the pin every tick verifies before the mutex |
| `prompts/*.prompt.md` | not copied into the repo; they become scheduled task prompts |

In `seat-container.ps1`, `seat-dispatch.ps1` and `seats.ps1`, set the default of `-Project`
to one short label for this project, letters, digits and hyphens only. It names
the work volumes, so two projects on one Docker engine never share one.

**One rules file.** `AGENTS.md` is the only file of agent rules, and `CLAUDE.md` holds
the single line `@AGENTS.md`, so the supervisor and every coding agent read the same
text. If the target already has a `CLAUDE.md` with rules of its own, setup-loop stops.
Ask the user, and recommend this: move the text to `AGENTS.md`, delete `CLAUDE.md`,
and merge that through the project's gate before running setup-loop again. If the
target already has an `AGENTS.md`, setup-loop keeps it; go through
`prompts/agent-rules.md` with the user and add what theirs lacks, on the arming
branch. Fill in the last section, "About this project", with them. The file must stay
under 24,000 bytes, and setup-loop refuses a longer one.

**The seat scripts' defaults.** `seat-container.ps1`, `seat-dispatch.ps1` and
`seats.ps1` hold the project's values as parameter defaults, and the tick calls them
without repeating those values. In the resolved copies, set each default that the
user's answers change: `$MainBranch`, `$LoopHome`, `$ContainerDir`, `$Cursor`,
`$ReceiptsDir`, `$LedgerPath` and `$GateCommand`. `$GateCommand` must be exactly the
gate command in `AGENTS.md`, because a coding agent is refused any other. Set
`$Project` in all three to one short label that no other loop on this Docker engine
uses. setup-loop refuses to run while one of them is wrong.

**The seat image.** Build it once, before writing `seats.json`:

    pwsh -NoProfile -Command "& '<resolved kit>/scripts/seat-container.template.ps1' -Action Build -ContainerDir '<resolved kit>/container' -ImageName gal-seat:<project label>"

It takes about ten minutes and prints a digest reference, which goes into `image` in
`seats.json`. If the gate needs a toolchain that the image lacks, build a project
image `FROM gal-seat:<project label>`, as `container/Dockerfile` explains, and use the
new image's digest.

setup-loop adds `.pm-status/` and `.worktrees/` to the target's `.gitignore`.
Every other kit file (the docs, this skill, and the kit's own checks and tests)
is not copied. You write `plan.json` yourself, from the registry collected in
step 1, and `seats.json`, from item 5; setup-loop writes neither. Commit both on the
arming branch, then confirm them after it merges with
`pwsh -NoProfile -Command "& ./scripts/seat-dispatch.ps1 -Action Check -Seat <first seat>"`.

After resolving, grep the resolved copy for `\{\{[A-Z_:0-9]+\}\}`. The only
permitted survivors are the per-packet tokens in `packet-TEMPLATE.md` and
`agent-dispatch.md` (`{{NNN}}`, `{{sha}}`, `{{type}}`, `{{criterion}}`,
`{{invariant}}`, `{{1}}`) and the legend line in `pm-tick.md`. Anything else
unresolved is a setup failure, and setup-loop refuses to run on it.

Do not edit the binding block of `gate.ps1`. If the user's receipts directory
differs from the default, pass it as the `-ReceiptsDir` parameter; the block
itself stays byte-identical to the kit.

## Step 3: run setup-loop

From the target repo root, with HEAD on a branch other than main and main
checked out nowhere, under the account the supervisor will run as:

    pwsh -NoProfile -Command "& '<resolved kit>/scripts/setup-loop.template.ps1' -ProjectName '<name>' -KitRoot '<resolved kit>' [-MainBranch ...] [-LoopBranch ...] [-WorktreePath ...] [-LoopHome ...] [-ReceiptsDir ...] [-LedgerPath ...] [-DecQueuePath ...]"

It does two things. It creates the loop branch from main, checked out at the
cursor worktree, whose only commit is the initial cursor; the supervisor
identity is set in that worktree's own config and nowhere else. And it creates
the arming branch `ops/arm-gal` from main, holding every file the manifest
places on main, and does not merge it. That includes the pinned tick prompt and
the pins file, which it writes with `prompt-pin -Pin` from the resolved kit's
`prompts/tick.prompt.md` (GAL-D45). Review that branch with the user and
merge it through the project's own gate before step 4: the protocol reads every
loop file except the cursor from main.

Once it has merged, the user brings the repository's own checkout up to main. It
stays on a branch other than main, so with nothing uncommitted there,
`git merge --ff-only <main>` is enough. A tick opens the protocol and runs the seat
scripts from that checkout, and refuses while one of them differs from main
(GAL-D54). Do the same after any later merge that changes them.

It is idempotent: a re-run with both branches present changes nothing and exits
0. If it fails a precondition it exits 1 before creating anything; report the
exact line and stop.

## Step 3a: log the seats in

Do this after the arming branch has merged. Each seat has one home, a Docker volume
named after it, and one login made only for that seat. Give the user these commands
to run in their own terminal; never run a login for them, never ask for a code or a
token, and tell them to keep both out of the chat. `<image>` is the digest reference
from `seats.json`. The container's name is the seat lock, so no login can overlap a
run.

For a `codex` seat:

    docker run -it --rm --name gal-seat-<seat>-lock --cap-drop ALL --security-opt no-new-privileges -v gal-seat-<seat>:/seat -e CODEX_HOME=/seat <image> codex login --device-auth

For an `antigravity` seat, first the login, then its first-run screen:

    docker run -it --rm --name gal-seat-<seat>-lock --cap-drop ALL --security-opt no-new-privileges -v gal-seat-<seat>:/seat -e HOME=/seat <image> agy login --no-browser
    docker run -it --rm --name gal-seat-<seat>-lock --cap-drop ALL --security-opt no-new-privileges -v gal-seat-<seat>:/seat -e HOME=/seat <image> agy

On that screen the user answers the data-use question themselves. Then they type
`/config` and read back that telemetry and AI credits are both off.

Two seats of one vendor need two accounts. Signing both volumes in with one account
gives two names for one allowance, so ask the user to check which account each used.
Do not write the account anywhere.

Then prove it, from the target repository:

1. `pwsh -NoProfile -Command "& ./scripts/seats.ps1 -Homes"` must print
   `"private": true`: every home exists, and nothing but its own seat mounts it.
2. `pwsh -NoProfile -Command "& ./scripts/seats.ps1 -Probe -Seat <seat>"` for each
   seat must print `"dispatch": true`. It asks the CLI for its login and limits and
   starts no model turn.

## Step 4: the six scheduled tasks

Create them with the scheduled-task tools (never a local cron). Each prompt is
the corresponding resolved file from `prompts/`. Reading the repository does
not require binding a task to the computer: where the execution substrate is
reachable from the cloud, the task reaches the repository through it, and a run
that finds the machine asleep ends in one line. A task that IS bound to the
computer is a task the scheduler can switch off when the machine is unreachable,
and the reference lost its gatekeeper, supervisor and decision session that way
in eleven minutes. So no trigger of the supervisor is bound (GAL-D33). The
device watchdog is bound by definition, since the machine is what it watches,
and the status task may be.

| Task | Cadence | Computer | Approval | Tier | Prompt |
|---|---|---|---|---|---|
| `{{GATEKEEPER_TASK_NAME}}` | hourly | **no** | automatic | cheapest adequate | `gatekeeper.prompt.md` |
| `{{TICK_TASK_NAME}}` | `{{TICK_BACKSTOP_CRON}}` (see below) | **no** | automatic | strongest | `tick.prompt.md` |
| decision session | daily; every 4h under GAL-D27 | **no** | automatic | strong | `digest.prompt.md` |
| `{{DEVICE_WATCHDOG_TASK_NAME}}` | every 4h | yes | automatic | cheapest adequate | `watchdog-device.prompt.md` |
| cloud watchdog | every 6h | **no** | automatic | cheapest adequate | `watchdog-cloud.prompt.md` |
| `{{STATUS_TASK_NAME}}` | every 2h | yes | automatic | cheap | `status.prompt.md` |

"Computer: no" holds where the substrate is reachable from the cloud. Where it
is not, those three tasks are bound, the binding is recorded in the target's
ledger as a known weakness with the cloud watchdog as its only cover, and step 5
below is not available.

**Arm in this order, and do not shorten it.** The order exists because the
supervisor is the only thing that harvests finished work, and an unproven
gatekeeper in front of it is a single point of failure on the component the
whole loop depends on.

1. Create the supervisor on an HOURLY schedule, not the backstop. The loop must
   work without a gatekeeper first. Its prompt is the text of
   `{{SP:1:LOOP_HOME}}/prompts/tick.prompt.md` as merged on main, PROMPT PIN
   line included, never the kit's `prompts/tick.prompt.md`: a tick started
   without the pin refuses at step 0 (GAL-D45). Then read the stored prompt back
   from the scheduler into a file and run, from the target repository,
   `pwsh -NoProfile -Command "& ./scripts/prompt-pin.ps1 -Verify -File <that file>"`.
   Exit 0 and a `PIN tick <hex>` line is the signature; anything else means the
   stored prompt is not the pinned one, so fix the task before going on. Record
   its scheduler id as `{{TICK_TASK_ID}}`; the gatekeeper prompt resolves it in
   step 3.
2. Create the decision session, both watchdogs and the status task.
3. Create the gatekeeper with automatic approval and no device binding, then
   verify both before its first firing: the approval from the scheduler's task
   record, the binding by the scheduler's own signal. The listing may not
   expose the binding at all (the reference's does not, and its approved-folders
   field is not it; the only signal is the "still requires that computer" line
   a prompt update returns). If the scheduler gives no signal, treat the task
   as bound.
   The reference ran a gatekeeper for a day without automatic approval and
   nothing noticed, because the hourly supervisor hid it; a gatekeeper that
   waits for a human fires when someone is awake, which is when the loop needs
   it least. For at least one full cycle, let both it and the hourly supervisor
   run. They cannot collide: the supervisor's mutex means the second caller
   loses the compare-and-swap and exits quietly. This costs one extra supervisor
   run per hour and buys evidence.
4. Watch for BOTH gatekeeper paths before cutting over. The fire path proves
   itself immediately, because there is work. The SKIP path only exercises once
   the queue genuinely empties or blocks, and it is the one that can stop the
   loop. A gatekeeper that has only ever said yes has not demonstrated it can
   safely say no.
5. Only when all three GAL-D35 preconditions hold, verified against the
   scheduler and not taken from what was asked for (skip path observed,
   automatic approval on, no device binding), move the supervisor to
   `{{TICK_BACKSTOP_CRON}}`. That schedule is a floor, not a cadence: it
   guarantees that a completely dead gatekeeper degrades the loop to slow rather
   than to silent, and it must be shorter than the device watchdog's staleness
   threshold so a stall is still caught. If the gatekeeper is device-bound
   because the substrate forces it, this step never happens: the supervisor
   keeps its hourly schedule and the gatekeeper's skip only saves the sessions
   that lose the mutex.

**The watchdogs watch the hourly component.** Before the cutover that is the
supervisor. After it, it is the GATEKEEPER, because the supervisor is then
expected to be quiet for hours at a time and its silence is no longer evidence
of anything. Repoint them in the same change as the cutover. A watchdog left
pointing at a backstopped supervisor will report a healthy loop while a dead
gatekeeper quietly starves it, which is the exact failure the watchdog layer
exists to catch. Both watchdog prompts carry an amendment section for this.

**On the decision session.** The kit ships `digest.prompt.md`, which recommends
and waits. That is the correct starting shape: a new loop has no track record,
and a standing delegation is earned rather than granted on day one. Arm it
daily as a digest. When the operator grants a standing delegation (GAL-D27),
the same task becomes a decision session that RULES: raise its cadence to every
4h, and amend its prompt so it writes rulings to the ledger on its own carriage
instead of producing recommendations. Until that delegation exists in the
target's own ledger, the task recommends and the loop idles on open questions,
which is the behaviour that motivated GAL-D27 in the first place.

Model: ask the user to name the model for each; never pick one. A device-bound
task carries its model in a signed session request and cannot be patched
through the API afterwards, so get it right at creation. If a tier is wrong
later, the user changes it by hand in the host application.

After creation, list the tasks and read back each one's cron, model and
permission mode, and confirm each one's device binding by the scheduler's own
signal, since a listing may not expose it. Report them in a table. Do not fire
the supervisor by hand.

## Re-signing the tick prompt

Do this whenever `prompts/tick.prompt.md` or `protocol/pm-tick.md` changes in the
kit, and never by editing the stored prompt alone (GAL-D07, GAL-D45).

1. Resolve the kit's `prompts/tick.prompt.md` with the step 1 values, as in
   step 2.
2. On a branch of the target, run
   `pwsh -NoProfile -Command "& ./scripts/prompt-pin.ps1 -Pin -Source <resolved>/prompts/tick.prompt.md -Root ."`.
   It rewrites `{{SP:1:LOOP_HOME}}/prompts/tick.prompt.md` and the tick entry of
   `{{SP:1:LOOP_HOME}}/prompt-pins.json` and prints `PINNED tick <hex>`.
   Commit both and merge through the project's gate. From that merge until the
   next step is done, every tick refuses with PROMPT PIN MISMATCH. That is the
   check working, so keep the gap short.
3. Replace the supervisor task's prompt with the merged pinned file's text.
   Leave its model and schedule as they are.
4. Read the stored prompt back and run `prompt-pin.ps1 -Verify -File <read-back>`.
   Exit 0 is the re-signature. Report the hex.

## Step 5: the first packet

The supervisor writes every packet after the first, at step 8b of the protocol.
The first is written here, in this attended session, by the user and you
together. Write `<loop home>/packets/PKT-001.md` from the resolved template on a
branch cut from main, and merge it to main through the gate (or have the user
do it; the packet is a product-tree artifact and follows the product's own
merge discipline). The first packet should be small: one crate or module,
acceptance criteria provable by the gate, no new exclusive resources. Its
purpose is to prove the loop, not to deliver a feature.

Then queue it. In the cursor worktree, make `PKT-001` the first `queued` entry
of `<loop home>/loop-state.json` and commit it on the cursor branch; this is an
attended write. The first tick that finds it queued reads the packet from main,
runs the step 8b checks on it, cuts its branch and dispatches it. The cursor
holds only the id; the packet's text lives on main.

## Step 6: verification

Before declaring the loop armed, confirm and report each of these with the
evidence you used:

- Every path `pm-tick.md` references exists on the loop branch or on main.
- `gate.ps1` parses (`[Parser]::ParseFile`) and, run in a scratch clone with the
  real steps replaced by `exit 0`, writes a receipt whose `bound_tree_hash`
  equals an independent SHA-256 over the sorted `git ls-files -s` manifest with
  the receipts dir excluded, and whose `binds_commit` is `true`.
- `prompt-pin.ps1 -Verify`, run in the repository's own checkout, exits 0: the prompt
  is pinned, and the protocol and scripts there are the ones on main (GAL-D54).
- `CLAUDE.md` on main holds only `@AGENTS.md`, and `AGENTS.md` holds the product's
  hard invariants and is under 24,000 bytes.
- `seats.ps1 -Homes` prints `"private": true`, `-Probe` prints `"dispatch": true` for
  every seat, and `-Select` names the first seat and passes over none for its terms.
- The cursor validates against `loop-state.schema.json`, and its `last_tick` is
  null because no tick has run.
- All six tasks exist with the expected cadences, models and permission modes,
  read back from the scheduler's task records. Every task runs with automatic
  approval. No trigger of the supervisor (gatekeeper, supervisor, decision
  session) is bound to the computer where the substrate allows it, confirmed by
  the scheduler's own binding signal and not inferred from a listing field;
  where the substrate does not allow it, that weakness is already written into
  the target's ledger.
- The supervisor is still on its hourly schedule, not the backstop. The cutover
  is a later, evidence-gated step and is not part of arming.
- The gatekeeper's decision logic has been dry-run by hand against the live
  cursor and against three synthetic cases: a cursor whose `state` is a name the
  schema does not list and whose `queued` opens with
  `{{QUEUE_BLOCKED_PHRASE}}`, which must skip; a cursor with a non-null
  `job_id`, which must fire; and a cursor whose `queued` opens with
  `{{QUEUE_EMPTY_PHRASE}}` beside a `refs/pm/tick-lock` whose reflog time is
  older than `{{LOCK_STALE_MINUTES}}` minutes, which must fire (GAL-D43). The
  live cursor proves today's state; the synthetic ones prove the rule survives
  the next state name the ledger invents (GAL-D34) and a crashed owner's lock.
  Record the four verdicts and the fields and lock age the gatekeeper read.
- The operator has been told the first diagnostic: when something is reported
  broken, read the scheduler's task list before probing the tree, because a
  disabled task leaves no trace in the repository (LOOP-21).
- The gatekeeper fires the supervisor by the scheduler's fire action and not by
  any other route, and its prompt contains the fail-open rule verbatim.
- The supervisor commit identity differs from the operator's.
- No `{{` tokens remain outside the permitted set.
- No credential value appears in any committed file or any task prompt
  (grep for the credential reference name and confirm only the reference
  appears).

If any item fails, the loop is not armed. Say which, and what the fix is. When
all pass, tell the user the time of the first scheduled tick and that its
result will appear in the cursor's `last_tick_result` on the loop branch, in a
commit whose subject is `cursor: tick <tick-id> <class>` (GAL-D41).
Do not summarize the method; point them at the kit's `docs/METHOD.md`.
