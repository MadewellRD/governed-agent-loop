# Operator quickstart

This is the plain-language guide for the person who runs a Governed Agent Loop:
what it is, what you need before you start, how the first install goes step by
step, what a normal day looks like, and how to stop it or recover it. It does not
explain why the loop is shaped the way it is. For that, read the eleven rules in
`README.md` and then `docs/METHOD.md`.

If anything here disagrees with `skill/governed-agent-loop-setup/SKILL.md` or
`protocol/pm-tick.md`, those two win. This page is a map, not the protocol.

## What GAL is, in one paragraph

GAL is a kit, not a program. It is a set of Markdown instructions, JSON schemas,
PowerShell scripts and stored prompts that you copy into a project you already
have. Once installed, a few scheduled Claude tasks run the project on their own:
a supervisor wakes up on a schedule, checks whether the last coding agent
finished, re-runs your test suite on exactly what the agent delivered, merges it
only if that run passed, and hands the agent the next piece of work. You are not
in that loop. You set the direction, answer the questions it parks for you, and
watch the alerts. Nothing reaches your main branch without a passing gate run
bound to that exact commit.

## Words you will see

| Word | Meaning |
|---|---|
| Kit | This repository. You never install into it; you copy out of it. |
| Target | The project repository you are installing the loop into. |
| Packet | One small unit of work for the agent: scope, acceptance criteria, tests, branch. |
| Tick | One run of the supervisor. |
| Cursor | `loop-state.json`, the one file that says where the loop is. It lives on its own branch. |
| Gate | Your project's test and lint suite, run by `scripts/gate.ps1`. Pass or fail, no override. |
| Receipt | The JSON record a gate run writes, bound by hash to the exact tree it tested. |
| Ledger | `docs/DECISIONS.md` in the target. The only place a decision becomes real. |
| Decision queue | `DEC-PENDING.md`. Where the loop parks anything that needs you. |
| Hold | A flag you set in the cursor that lets the loop test work but stops it before merging. |
| Pin | A SHA-256 of the supervisor's stored prompt. A tick refuses to run if its prompt does not match the pin on main (GAL-D45). |

## The pieces once installed

Six scheduled tasks and a handful of files.

| Task | What it does | Default cadence |
|---|---|---|
| Supervisor (tick) | Harvests, reviews, gates, merges, dispatches the next packet. | Hourly at first; later a sparse backstop |
| Gatekeeper | Cheap hourly check that fires the supervisor only when there is work. | Hourly |
| Decision digest | Summarizes what is waiting on you, with a recommendation for each. | Daily |
| Device watchdog | Alerts if the supervisor has gone quiet, checked from your machine. | Every 4h |
| Cloud watchdog | The same alert, checked from the cloud, so a sleeping machine is still caught. | Every 6h |
| Status | Republishes the build-status page from a fresh, validated snapshot. | Every 2h |

In the target repository, everything lives under the loop home (default
`ops/pm/`) on main, except the cursor, which lives alone on the loop branch
(default `ops/pm-loop`) in its own worktree (GAL-D05).

## Before you start

You need all of these. Most first installs stall on the third and fourth.

1. **A target repository** with commits, a main branch, and a remote. For the
   first install, use a small throwaway repository, not a real product. The goal
   of the first run is to prove the loop works, not to ship a feature.
2. **A gate that passes on main today.** A command that runs your tests and lint
   from a clean checkout and exits 0 or non-zero. If the suite is red on main,
   fix that first; the loop will refuse every merge otherwise.
3. **An execution substrate.** Something the supervisor can use to start a long
   command on the machine that holds the repository and poll it until it ends.
   The reference uses nMCP (`execute_start`) running as a Windows service
   account. It must be able to run `git`, `pwsh` and your gate unattended, as
   that account, with no prompt.
4. **A credential reference, not a value,** that the supervisor uses to push
   (GAL-D18). It is a name like `nmcp://secret/<name>` that the substrate
   resolves. A raw token never goes into a prompt, script, cursor or chat.
5. **At least one coding seat, and Docker.** A seat is a paid login to Codex or
   Antigravity (Gemini) that the loop hands packets to. It runs in a locked-down
   container on the machine that holds the repository, and you log it in once,
   inside that container. A second seat from the same vendor needs its own account,
   and is used only when you record that the vendor's terms permit it (GAL-D52).
6. **Claude scheduled tasks** on your account, and a decision about which model
   each of the six tasks uses. You name the models; the setup never picks them.
7. **PowerShell 7 and git** on the machine that holds the repository.
8. **A supervisor commit identity**, a name and email different from yours, so
   the history shows which commits the loop made.

## The first install, step by step

You do not run these steps by hand. You open a Claude session that can reach
your machine, give it the setup skill, and it walks you through them. This list
is so you know what it is doing and where you will be asked something.

### 1. Load the setup skill

Make `skill/governed-agent-loop-setup/SKILL.md` available to the Claude session
that will do the install. Then ask it to "set up the loop" for your target
repository. It finds this kit and the target, and checks the target has commits.

### 2. Answer the swap-point questions

The skill asks the questions in `SWAP-POINTS.md`, in at most three rounds. The
defaults are fine for a first loop. The ones only you can answer:

- the name of your main branch;
- the exact gate commands, and which are blocking versus advisory;
- the execution substrate, the account it runs as, and the credential reference
  name;
- the coding seats and their order, the model and effort each one uses for normal
  and for hard packets, the commands your packets usually need, and the timeout;
- your time zone and the model for each of the six tasks;
- anything the gate needs exactly one of, such as a test database or a port;
- your project's hard invariants. They go into `AGENTS.md`, the one rules file that
  Claude and every coding agent read.

### 3. The skill resolves the prompts

The skill copies the whole kit to a scratch folder outside your repository and
replaces every `{{...}}` placeholder with your answers. The kit itself is never
edited. It then searches the copy for leftover placeholders. Only a short list of
per-packet ones may survive; anything else stops the install.

### 4. setup-loop creates two branches

From your target repository, on a branch other than main, the skill runs
`setup-loop` from the resolved copy, as the account the supervisor will use. It:

- creates the loop branch with the initial cursor as its only commit, checked
  out in `.worktrees/pm-setup`;
- creates the arming branch `ops/arm-gal` holding every loop file the target
  needs on main, including the pinned supervisor prompt
  (`ops/pm/prompts/tick.prompt.md`) and its pins file (`ops/pm/prompt-pins.json`).

It does not merge anything and does not create any scheduled task. If a
precondition fails it stops before creating anything and prints the line.
Running it twice changes nothing.

It also stops if your project already has a `CLAUDE.md` with rules in it. Two rules
files would tell Claude and the coding agents different things. Move the text to
`AGENTS.md`, delete `CLAUDE.md`, merge that, and run it again. Setup then writes a
`CLAUDE.md` that only points at `AGENTS.md`.

**Your step:** review `ops/arm-gal` and merge it into main through your normal
pull request and gate. The loop reads everything except the cursor from main, so
nothing works until this lands. Then bring your own checkout up to date: with nothing
uncommitted there, run `git merge --ff-only main` on the branch it is on. A tick runs
its scripts from that checkout and refuses while they differ from main (GAL-D54).

### 5. Log your coding seats in

**Your step:** the skill gives you one `docker run` command for each seat. Run it in
your own terminal and sign in with that seat's account. Never paste a sign-in code
into the chat. For a Gemini seat you also answer Google's data-use question yourself,
and check that telemetry and AI credits are off.

The skill then checks that each login works and that no other container can reach it.
This starts no model run, so it uses none of your allowance.

### 6. Create the supervisor and verify its pin

The skill creates the supervisor task on an hourly schedule, with automatic
approval, not bound to your computer where the substrate allows it (GAL-D33).
Its prompt is the text of `ops/pm/prompts/tick.prompt.md` as merged on main,
including the `PROMPT PIN:` line at the end. Never use the kit's unresolved
`prompts/tick.prompt.md`.

Then it reads the stored prompt back from the scheduler into a file and runs,
from the target repository:

    pwsh -NoProfile -Command "& ./scripts/prompt-pin.ps1 -Verify -File <read-back file>"

Exit 0 and a line `PIN tick <hex>` means the stored prompt is the pinned one.
Anything else means the task holds the wrong text; fix the task before going on.
Without a matching pin, every tick refuses at step 0.

### 7. Create the other five tasks

Decision digest, both watchdogs and status first, then the gatekeeper last. The
skill reads back each task's schedule, model, approval mode and device binding
from the scheduler and shows you a table. It does not fire the supervisor by
hand; the first scheduled tick starts the loop.

The supervisor stays hourly at install. Moving it to the sparse backstop is a
later step, allowed only after the gatekeeper has been seen to skip correctly,
runs with automatic approval and is not device-bound, all checked against the
scheduler (GAL-D35).

### 8. Write and queue the first packet

You and the session write `ops/pm/packets/PKT-001.md` from the template, on a
branch cut from main, and merge it through the gate. Keep it tiny: one module,
criteria the gate can prove, no new shared resources. Then, in the cursor
worktree, add `PKT-001` as the first `queued` entry of `loop-state.json` and
commit it on the loop branch. That is the last manual write.

### 9. Verification

The skill checks every item in step 6 of the setup skill and reports the
evidence: every referenced path exists, the gate writes a receipt whose hash
matches an independent recomputation, the cursor validates, all six tasks are
configured as intended, the gatekeeper's logic gives the right verdict on the
live cursor and three synthetic ones, no placeholder or credential value
survives anywhere. If any item fails, the loop is not armed.

It then tells you when the first tick will run. Its result appears on the loop
branch as a commit titled `cursor: tick <tick-id> <class>` (GAL-D41).

## A normal day

Most days you do three things, and none of them is watching the loop work.

**Read the digest.** Once a day the decision digest lists what is parked in
`DEC-PENDING.md`, re-checks each claim against current main (GAL-D37), and
recommends an answer. Nothing inside a run waits on you (rule 9), so the loop
keeps working on whatever is not blocked.

**Rule in the ledger.** When you decide something, it becomes real only when it
lands in `docs/DECISIONS.md` on main through a gated branch (GAL-D03, GAL-D07).
Telling a session, editing a prompt, or writing in the queue does not count. The
queue is intake only; the ledger is where an item closes (GAL-D15).

**Glance at the alerts and the status page.** The watchdogs say one quiet line
when the loop is alive and push an alert when the supervisor has been silent
longer than its threshold. The status page shows the plan, what is in flight and
the last merges, and for each coding seat whether it is ready, when it is back and what
it had used when last checked, computed fresh from the tree each run.

When you want to know what the loop did, read the loop branch's commit history:
one `cursor: tick` commit per run, with the result class in the subject
(`merged`, `dispatched`, `held`, `parked`, and so on).

Things you never do while it runs: push to main yourself (GAL-D18), run a tick by
hand, edit `pm-tick.md`, the agent rules file or a stored prompt outside an
attended session (rule 11, GAL-D13), or change the cursor except to set or lift a
hold or queue the first packet.

## Stopping and recovering

**Pause merging but keep testing.** In the cursor worktree, set
`merge_hold.active` to `true` in `loop-state.json`, with `set_at`, `set_by` and a
`reason`, and commit on the loop branch. Each tick still harvests, reviews and
gates, then stops before merging (`state: hold-pending`). To resume, set
`active` to `false` with `lifted_at` and `lifted_by` and commit. The next tick
resumes the merge, re-gating first if the branch or main moved while it was held
(GAL-D40). Only you lift a hold.

**Every coding seat is used up.** The cursor says `state: seat-wait`, and `wake_at`
is when the first seat should be back. There is nothing to do: the loop carries on by
itself within about an hour of that time (GAL-D50). If `wake_at` is `null` and no
merge hold is active, every seat needs you. The report and the decision queue say
which login or payment to fix. Then, in the cursor worktree, delete that seat's entry
under `seats` and commit.

**Stop the loop entirely.** Disable the gatekeeper and supervisor tasks in the
scheduler. Leave the watchdogs running if you want to be reminded it is off;
disable them too if the stop is deliberate and long. Nothing in the repository
needs to change. Re-enable the supervisor first, then the gatekeeper.

**The loop went quiet.** Look at the scheduler's task list first, before the
repository. A disabled task leaves no trace in the tree: the reference once
lost every device-bound task in eleven minutes while the tree looked healthy
(LOOP-21). Then read the cursor's `last_tick` and
`last_tick_result` on the loop branch.

**Every tick says PROMPT PIN MISMATCH.** The supervisor's stored prompt does not
match `ops/pm/prompt-pins.json` on main. Either someone edited the task, or the
pin changed on main and the task was not updated. Re-sign it (below). This is the
check working, not a fault.

**A job is indeterminate.** The agent's job passed its timeout without the
substrate reporting it finished. The loop parks it, keeps the job id, and will
not dispatch a second agent onto that packet (GAL-D09). Look at the job yourself.
When you know what happened, record it in the ledger, naming the job id as
resolved; the next tick harvests what is there and moves on.

**A stale lock.** If a tick crashed holding `refs/pm/tick-lock`, the next tick
steals it after the stale window (50 minutes by default) by compare-and-swap and
records the steal. The gatekeeper fires on an old lock for this reason
(GAL-D43). You do not delete the ref by hand.

**The setup changes.** Anything about the substrate, models or cadence is a
change to scheduled tasks, made in an attended session. The supervisor's model
and schedule stay as they are unless you name a change.

## Re-signing the supervisor prompt

Do this whenever the kit's `prompts/tick.prompt.md` or `protocol/pm-tick.md`
changes and you pull that change into your target. Never edit the stored prompt
on its own (GAL-D07, GAL-D45).

1. Resolve the new kit `prompts/tick.prompt.md` with your swap-point values.
2. On a branch of the target, run:

       pwsh -NoProfile -Command "& ./scripts/prompt-pin.ps1 -Pin -Source <resolved>/prompts/tick.prompt.md -Root ."

   It rewrites `ops/pm/prompts/tick.prompt.md` and the pins file and prints
   `PINNED tick <hex>`. Commit both and merge through your gate. From that merge
   until step 3 is done, ticks refuse; keep the gap short. If the protocol or a seat
   script changed too, bring your checkout up to main as in step 4 of the setup.
3. Replace the supervisor task's prompt with the merged file's text. Leave its
   model and schedule alone.
4. Read the stored prompt back and run `prompt-pin.ps1 -Verify -File <read-back>`.
   Exit 0 is the new signature.

## Where to go next

- `SWAP-POINTS.md`: every value that differs per project, with the failure each
  one caused in the reference.
- `skill/governed-agent-loop-setup/SKILL.md`: the full install procedure this
  page summarizes.
- `protocol/pm-tick.md`: what the supervisor does each tick, step by step.
- `docs/FAILURE-LOG.md`: the incidents behind each rule.
