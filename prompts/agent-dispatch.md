# Agent dispatch contract

How the supervisor starts one headless agent: the profile that launches it, the
prompt it carries, the capability grant, and the rules it is told. The supervisor
reads this file at step 8 of `protocol/pm-tick.md`.

---

## Profiles and seats

An agent vendor is a **profile** in `{{SP:1:LOOP_HOME}}/agent-profiles.json`. A
login that a profile runs under is a **seat** in `{{SP:1:LOOP_HOME}}/seats.json`.
Both files are read from `{{SP:1:MAIN}}`, are attended-only (GAL-D13), and change
only on a branch that merges under the gate.

Both profiles carry the same fields: binary, pinned version, arguments, rules
file, grant mapping, deny mapping, credential kind, exhaustion evidence and reset
source (GAL-D46). A vendor is added by adding a profile, never by editing a step of
the protocol, so nothing below names one.

A seat pins an exact model and effort for normal and for hard packets. Dispatch
passes both on the command line and never relies on a CLI's default. A model or
effort the profile does not list is refused, which keeps out settings that hand
work to other agents or models, or that spend the allowance faster.

---

## The invocation

Through `{{SP:4:EXEC_START}}`, as a durable job, never a synchronous call:

```
program:      pwsh
cwd:          {{SP:1:REPO_ROOT}}\.worktrees\agent-PKT-{{NNN}}
timeout_ms:   {{SP:5:AGENT_TIMEOUT_MS}}
args:
  -NoProfile
  -Command
  "& ./scripts/seat-dispatch.ps1 -Action Run -Packet PKT-{{NNN}} -Seat <seat>
     -DispatchTip <tip> -RunNumber <run> -JobTimeoutMs {{SP:5:AGENT_TIMEOUT_MS}}
     -PreviousAttempt <none or rejected>"
```

A run that carries on after a seat ran out adds `-ContinuesRun <run it continues>`.

`seat-dispatch.ps1` builds the agent's command from the packet, the seat and the
profile, and runs it through `seat-container.ps1` (GAL-D53). The supervisor never
writes an agent's arguments itself. `-Action Plan` prints the same plan without
running it. `<run>` is the number this run gets in the cursor's `runs`. The job's
output is kept under that number for `seats.ps1 -Classify`, and a number that was
used once is refused, so one run never starts twice.

**Working directory is a detached worktree.** The agent never sees it. It works
on the packet's volume, which `seat-container.ps1 -Action Provision` clones from
the packet branch, so the packet file is already in the agent's folder. The agent
discovers nothing; it is handed everything.

**No credential is passed.** A seat's login lives in its own home volume, which is
mounted only into that seat's container. `seats.json` names the volume, never a
value.

**The setting.** A packet runs at the hard setting when its **Setting** line says
`hard`, or when its previous reviewed attempt was rejected. A run that continues
another one keeps that run's setting, which `-ContinuesRun` reads from the earlier
run's own record.

**Streaming output.** Every profile streams its events, so a killed agent leaves a
partial trail. Buffered output writes nothing until exit and left two zero-byte
logs on the reference's first orphaned run.

**Standard input is closed.** The container is started without it, because an
agent CLI may wait for it to close before the first turn.

**Timeout.** Four hours is generous for a well-bounded packet; the reference's
packets completed in 16 to 33 minutes. The timeout is the ceiling after which the
supervisor treats a non-terminal job as indeterminate (GAL-D09), not an estimate.
The container stops five minutes before it, so no agent outlives its job.

**Exit codes.** 90 means dispatch was refused before anything ran, and 93 means it
was refused inside the container, before the agent started. Park either with its
message; never retry it by another route. 91 means the container engine failed.
124 means the time ran out. Any other code is the agent's own.

---

## The prompt

One string. `seat-dispatch.ps1` takes the quoted text below as it stands on
`{{SP:1:MAIN}}` and fills in the packet id. For a run that continues another, it adds
the quoted text of the next section.

> You are a coding agent for {{PROJECT_NAME}}. Read
> `{{SP:1:LOOP_HOME}}/packets/PKT-{{NNN}}.md` in this working directory and
> execute it exactly; it is your complete task specification. Read
> `{{AGENT_RULES_FILE}}` first for ground rules. Run every command in the
> foreground: never launch a background task, a monitor, or a scheduled wakeup,
> so that your final result and your process exit coincide. Run one command at a
> time, from this directory, and use only the commands the packet grants; a
> refused command is not a reason to look for another way to run it.
>
> Commit every green micro-step as you go. A previous agent run on this loop
> died before it could report, and its commits were the only evidence that
> survived. Work that is not committed does not exist.
>
> If you hit a halt condition named in the packet, or anything that would
> require touching a path outside the packet's scope, write the halted receipt
> the packet describes, commit it, and stop. Do not end your run with a
> question. A question is not a receipt and leaves the supervisor nothing to
> harvest.
>
> Do not push. Do not merge. Do not modify the supervisor's files under
> `{{SP:1:LOOP_HOME}}`. Write the receipt the packet asks for in
> `{{SP:3:RECEIPTS_DIR}}` and nowhere else. Your final message
> is a report: what you did, what you did not do and why, every deviation from
> the packet with its reason, and the receipt id.

---

## The continuation

Added to the prompt when a seat or its vendor stopped the last run (GAL-D49). It is
the same for every profile and leans on no vendor's own session resume, because the
next seat may be another vendor's.

> This packet is already under way. The last run stopped on an account limit or a
> vendor fault. Its work was not rejected, and nothing in it is known to be wrong.
> The folder is as that run left it, with its commits on the branch and its
> unfinished files in place.
>
> Before you change anything, read in this order: the packet, the branch log with
> `git log`, then the unfinished work with `git status` and `git diff`. Then finish
> the packet from there. Do not redo work that is committed, and do not throw away
> unfinished work without a reason you can name in the receipt.

---

## The capability grant

The packet's **Grant** line lists the commands this packet needs, each in
backticks, or `none`. The project's usual grant is `{{SP:5:AGENT_TOOL_GRANT}}`.
Three things are added to every grant: the base commands in
`agent-profiles.json`, git by verb, and the exact gate command. The profile
translates the result into its CLI's own rules, so one line in a packet means the
same thing on every seat.

- Git is granted by verb, never as a whole program.
- `pwsh` is granted only as the exact gate command, unless the packet's line names
  it. The gate must know who runs it, for which packet and which plan unit. The
  dispatch sets `GAL_ROLE=agent`, `GAL_PACKET`, `GAL_UNIT` and `GAL_UNIT_CLOSES` in
  the container from the packet, so a packet never writes them before the command.
- A grant is a command prefix: `cargo` covers every `cargo` command, and
  `npm run lint` covers only that script.

Scope it to the packet. A packet that needs one more program gets it for that
dispatch, and the supervisor verifies that the seat image holds the program before
dispatching, because a granted tool can still be missing or refused with no human
present (GAL-D11). A packet that does not need it does not get it.

The grant is also what the supervisor's tool-coverage check compares the
packet's required criteria against. If a criterion is not achievable with the
grant, the packet is defective, not the environment.

**Profiles differ in what an ungranted command does**, and each states it in
`grant_mapping.ungranted`. One refuses it and carries on. The other has no closed
grant, so the command runs. The grant is therefore a promise to the agent about
what will work, and not a boundary. The boundary is the container.

**Denied by the harness, not by instruction:** `git checkout`, `restore`,
`reset`, `clean`, `stash`, and `push`. A packet that grants one is refused. The
profile's rules deny them, and a guard in front of git in the seat image refuses
them again, because instructions can be reasoned around and permission
layers cannot (GAL-D12). The prompt tells the agent not to attempt them so it does
not waste a turn finding out.

---

## What the agent is not told

The agent is not told the supervisor's protocol, the ledger, the cursor, or any
decision beyond the ones cited in its packet. It does not need them and they are
not its concern. An agent that knows how the merge works will eventually reason
about whether its work "really needs" the gate. The division of labour is the
design: the agent does the work, the supervisor decides whether the work is
allowed to exist.

---

## Harvest expectations

When the job reaches terminal status, the supervisor brings the commits back with
`seat-container.ps1 -Action Return` and expects to find on the branch: one or more commits, a receipt at
`{{SP:3:RECEIPTS_DIR}}/PKT-{{NNN}}.agent.json` as its own commit after the code,
and optionally a gate receipt in `{{SP:3:RECEIPTS_DIR}}` (GAL-D39). The supervisor will
re-gate the delivered tip regardless of whether the agent's receipt binds it. An
agent run that ends with no commits and no receipt is harvested as a halt without
a receipt, which is a packet-template defect to fix, not an agent failure to
punish.
