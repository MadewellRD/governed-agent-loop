# Decision ledger

This is the portable decision ledger for a Governed Agent Loop. It does two jobs.
It is the format a new project should adopt for its own ledger, and it carries the
loop's foundational decisions, generalized from the reference implementation so
they can be adopted as-is or amended with a dated entry.

The entries below are numbered `GAL-D01` onward. A project adopting this method
keeps its own ledger with its own numbering and references these by id. The
reference implementation's own ids (ref:D17 through ref:D98) are noted so the
evidence in `FAILURE-LOG.md` can be traced. An id another repository owns is
always written with the `ref:` prefix; an unprefixed id is this kit's, and
kit-check fails one that does not resolve.

---

## Format

Every entry carries the same fields, in this order. None is optional.

```
### <ID>: <one-line title>
Date:        <YYYY-MM-DD>
Decider:     <who ruled, by name or role; never "the system">
Origin:      <where the question came from: an incident id, a review, a request>
Question:    <the thing that had to be decided, as a question>
Options:     <the realistic alternatives, each in a line>
Disposition: <which option, stated so there is no ambiguity>
Reasoning:   <why, grounded in evidence or prior decisions>
```

Rules for the file itself:

- **Append only.** A decision is never edited after it lands. If it was wrong, or
  its provenance was wrong, a correction entry is appended beside it with its own
  id and a reference back. See `GAL-D07-C1` for the shape.
- **Merges under the gate.** The ledger lives on main and changes only on a gated
  branch. A ruling given in conversation is staged in the cursor's inbox and lands
  with the next packet. Until it lands it is not ratified, whatever anyone says.
- **The decider is a person.** A ledger entry whose decider is a prompt, a tool, a
  prior document or "the supervisor" is a defect. The supervisor drafts; the
  operator decides.
- **Status markers must be true.** A heading that says DECISION NEEDED after the
  decision has been made is the same class of defect as a receipt that does not
  name its commit. Fix it in the next carry.

---

## Foundational decisions

### GAL-D01: The supervisor is the only dispatcher
Date:        2026-10-15
Decider:     Operator (ref:D17)
Origin:      The request that started the loop: "I want to be out of the loop as
             much as possible and only do decisions at a specified interval. But
             nothing waits on me hard."
Question:    Who starts agent work, who collects it, and does the agent ever decide
             what to do next?
Options:     (a) Agents poll a queue and self-dispatch.
             (b) A scheduled supervisor is the only process that dispatches and
                 harvests; agents never poll.
             (c) The operator dispatches by hand and the supervisor only reviews.
Disposition: (b). The supervisor dispatches, reviews, gates and merges on a fixed
             cadence. Agents are handed a packet in a prepared worktree and never
             discover work on their own. The operator disposes of parked decisions
             in a separate window.
Reasoning:   (a) makes every agent a dispatcher and destroys the audit property
             that work begins in exactly one place. (c) puts the human back in the
             hard path. (b) is the supervisory-control topology and its cost, that
             the loop stops when the supervisor stops, is addressed by GAL-D08.

### GAL-D02: No ungated fast-forward of main, including for bookkeeping
Date:        2026-10-15
Decider:     Operator (ref:D19, from LOOP-1)
Origin:      Whether the loop's own bookkeeping commits could reach main without
             a gate run, since they touch no production code.
Question:    May a commit that touches only loop bookkeeping reach main without
             a gate run?
Options:     (a) Exempt bookkeeping-only commits from the gate.
             (b) No exception; every commit reaching main carries or rides a
                 receipt.
Disposition: (b).
Reasoning:   The binding rule hashes the tracked file list, and the loop's files
             are tracked, so a bookkeeping commit changes the bound tree. An
             exemption would mean main carries commits no receipt describes. The
             cost, one gate run per bookkeeping landing, is avoided in practice by
             batching bookkeeping onto packet branches (GAL-D03).

### GAL-D03: Ratified decisions reach main on a gated branch
Date:        2026-10-15
Decider:     Operator (ref:D21)
Origin:      Two decisions were committed to the side branch and never reached
             main, because nothing carried them.
Question:    How does ledger text get from a ruling to main?
Options:     (a) The supervisor commits ledger appends directly to main.
             (b) Ledger appends ride the next packet branch and merge under that
                 branch's gate.
             (c) Ledger appends get their own gated branch each time.
Disposition: (b), with (c) permitted when no packet is pending and the text must
             land now.
Reasoning:   (a) is GAL-D02's exception by another name. (c) costs a full gate run
             per decision. (b) costs nothing extra. Constraint: an append is never
             added to a branch whose gate receipt already binds its tree, since
             that invalidates the receipt; it waits for the next branch.

### GAL-D04: A gate receipt names its commit
Date:        2026-10-16
Decider:     Operator (ref:D22)
Origin:      Three consecutive agent receipts bound a tree other than the delivered
             tip (FAILURE-LOG, "Receipt binding"). Every one was caught by manual
             recomputation.
Question:    What must a receipt carry for "green" to be evidence about a specific
             commit?
Options:     (a) Keep recomputing by hand when it matters.
             (b) Make the generating commit a required receipt field, and have the
                 receipt self-attest whether it binds that commit.
Disposition: (b). `head_commit_at_gen` is required. `binds_commit` is true when the
             staged manifest equals HEAD's tree manifest with the receipts
             directory excluded on both sides, and null otherwise. Receipt schema
             moves to v2. The binding rule itself is immutable.
Reasoning:   A receipt that cannot name its commit is a timestamp. Manual
             recomputation worked four times and depends on someone remembering to
             do it. The pattern that diligence caught three times becomes
             structurally impossible.

### GAL-D05: The loop bus is split, and main is never checked out
Date:        2026-10-15
Decider:     Operator (ref:D23, from LOOP-4)
Origin:      Two copies of the decision record diverged across two branches, and a
             tick carried the wrong one.
Question:    Where does each loop file live, and which copy is true?
Options:     (a) Everything on a long-running side branch, merged periodically.
             (b) Everything on main, with the cursor written under the gate.
             (c) Only the cursor on the side branch; everything else
                 main-authoritative, read with `git show main:<path>`, written only
                 on a gated packet branch.
Disposition: (c). Additionally: main is never checked out permanently, because the
             merge path is a fast-forward fetch that git refuses while main is
             checked out anywhere. Temporary worktrees on main are removed in the
             same tick.
Reasoning:   (a) forks the record. (b) makes every cursor write cost a gate. (c)
             gives the one file that changes every tick a home outside the gate
             and gives every record a single authoritative copy.

### GAL-D06: The supervisor may repair a packet it wrote, narrowly
Date:        2026-10-15, amended 2026-10-16
Decider:     Operator (ref:D24 and its amendment)
Origin:      A packet contradicted itself and the agent refused to pick a side.
             Later, a packet specified a design that would have inverted a crate
             dependency and left a cross-tenant write reachable; the agent
             deviated and was right.
Question:    When a packet is wrong, who fixes it and how far may the fix go?
Options:     (a) Park every packet defect for the operator.
             (b) The supervisor may amend, within limits.
Disposition: (b). The supervisor may amend a packet it wrote provided the
             amendment stays inside already-ratified decisions, narrows scope
             rather than widening it, and is recorded as a dated amendment on the
             packet. A correction that widens scope, touches an invariant surface,
             or picks between two defensible designs parks. Amendment: an
             unimplementable packet is a defect in the packet, not in the agent,
             and is recorded as such.
Reasoning:   (a) stalls the loop on clerical errors. The limits keep (b) from
             becoming a way to ratify scope by editing the spec after the fact.

### GAL-D07: Rulings originate in the ledger, never in a prompt
Date:        2026-10-20
Decider:     Operator (ref:D25, from LOOP-9)
Origin:      A rule written into the supervisor's stored prompt and labelled
             "ratified" before the operator had ruled was correctly treated as
             top-level instruction by the next tick, recorded in the ledger citing
             the prompt, and merged to main before the ruling actually happened.
Question:    What may a tick cite as authority for a ratification?
Options:     (a) A tick may never cite the stored prompt as the sole authority. A
                 ruling must land in the ledger under the gate first. The prompt
                 may restate a ratified decision; it may never originate one.
             (b) Strip all decisions from the stored prompt; it carries safety
                 restatement only.
             (c) Accept the exposure.
Disposition: (a). Scope clarification: an attended-session ruling recorded in the
             cursor, host-clock stamped and committed, is a valid origin, with its
             ledger text landing on the next packet branch per GAL-D03. Without
             this the rule deadlocks against GAL-D03.
Reasoning:   The stored prompt is the highest-authority surface in the loop and the
             only one editable outside the repo, the gate and any audit trail.
             Nothing can distinguish an operator ruling from a maintainer edit once
             text is in it. (b) is defensible but discards the prompt's value as a
             safety restatement. (c) is not defensible after the incident.

### GAL-D07-C1: Correction to the provenance of the first LOOP-8 entry
Date:        2026-10-20
Decider:     Operator, in an attended session
Origin:      GAL-D07's originating incident.
Question:    How is a ledger entry with false provenance corrected?
Options:     (a) Edit the original entry.
             (b) Append a dated correction beside it, never over it.
Disposition: (b). The original entry stands as written. This correction records
             that its cited authority, a stored-prompt revision, was authored by
             the supervisor's maintainer before the operator ruled; that the
             substance was correct and nothing is reverted; and that the operator's
             genuine ruling came later and is recorded here.
Reasoning:   An audit trail that gets rewritten is not one. The shape of this
             entry is the template for every future correction.

### GAL-D08: Two watchdog layers, read-only, alert-only
Date:        2026-10-20
Decider:     Operator (ref:D26, from LOOP-7)
Origin:      Two outages, seventeen hours and three days twenty hours, in which the
             supervisor's scheduled task was auto-disabled and nothing noticed.
Question:    What observes the supervisor, given that it cannot observe itself?
Options:     (a) A device-bound task reading the cursor's last-tick timestamp.
             (b) A device-independent task reading the scheduler's own run records.
             (c) A product report on the scheduler's auto-disable behaviour.
             (d) Accept the exposure.
Disposition: (a) and (b) and (c); (d) rejected. (a) every four hours, alerting
             past three hours stale. (b) every six hours, alerting on a disabled
             task, a suspension, a failed run or a stale run. Both alert-only: no
             watchdog re-enables, restarts or repairs anything. (b) states in its
             own alerts that nothing watches it in turn.
Reasoning:   (a) alone shares the machine's failure modes. (b) is immune to them
             because the scheduler records runs as a third party, and records
             "never ran" as an absence, which a self-published heartbeat cannot.
             Alert-only because a watchdog that acts is a second dispatcher in a
             system whose premise is one. The regress stops at (b) deliberately.

### GAL-D09: Liveness is terminal status, never pid existence
Date:        2026-10-15
Decider:     Operator (reference: LOOP-5 ruling)
Origin:      A dead agent reported as running for four hours; the first drafted
             workaround told the next tick to check whether the pid existed.
Question:    What is positive evidence that a dispatched job finished?
Options:     (a) The process is gone.
             (b) The log stopped growing.
             (c) The job record reached a terminal status.
Disposition: (c), only. No pid polling anywhere in the supervisor. Absent a
             terminal status past the timeout plus a grace window, the job is
             indeterminate: harvest what is on disk, record the job id, park, and
             do not dispatch a second agent against the same packet. Corroborating
             signals may inform the report but never decide it. Part (b) of the
             same ruling: dispatch uses a streaming output format so a killed agent
             leaves a partial trail.
Reasoning:   Pids are reused; the runtime that spawned the process holds a handle
             and is immune, a third party polling an integer is not. Logs are
             silent for buffered agents. Only the terminal status is written by the
             party that actually observed the exit.

### GAL-D10: One packet in flight at a time
Date:        2026-10-20
Decider:     Operator (reference: LOOP-8 ruling)
Origin:      A ratified change was sequenced "beside" a dispatched packet and the
             question arose whether that meant concurrently.
Question:    May the supervisor run two agents at once?
Options:     (a) Strictly sequential; the next packet dispatches after the current
                 one merges or parks.
             (b) Extend the cursor to a job array, make harvest iterate, serialize
                 only the gate.
             (c) Dispatch both and serialize the gate behind a mutex.
Disposition: (a). "Sequenced beside" in any ruling means queue adjacency, never
             concurrency. If real concurrency is ever wanted, (b) is the honest form
             and belongs in its own decision with per-run isolation of every
             exclusive resource as its precondition.
Reasoning:   The cursor carries one job and harvest is singular, so a second job is
             invisible to the next harvest, which is GAL-D09's failure reintroduced
             on purpose. The gate's integration tests share one database and two
             concurrent runs interleave fixtures, so both greens are untrustworthy.
             A cold gate dominates wall clock anyway, so (c) buys little.

### GAL-D11: Acceptance criteria must be covered by the capability grant
Date:        2026-10-20
Decider:     Supervisor, inside existing rules (reference: DEFECT-4)
Origin:      A packet required a container build proof from an agent whose dispatch
             granted no container tool; the packet's fallback clause absorbed the
             failure so it read as an environment limit.
Question:    Whose defect is a required criterion the agent cannot satisfy?
Options:     (a) The environment's.
             (b) The packet's.
Disposition: (b). Before dispatching, every required criterion is checked against
             the tool grant. If a criterion needs a program the dispatch does not
             grant, either grant it or stop making the criterion required. Granting
             the tool may not be sufficient, since a capability can still be
             refused by an approval layer; verify rather than assume.
Reasoning:   A fallback clause that converts a packet defect into an environment
             limit hides the defect from the review. Recorded as PM-fixable because
             it changes the packet template and the dispatch step, not a decision.

### GAL-D11-C1: Correction to the decider of GAL-D11
Date:        2026-12-19
Decider:     Operator (fix plan item P10, approved 2026-12-19)
Origin:      Kit deep dive 2026-12-18, finding F-G1. GAL-D11 names the
             supervisor as its decider on 2026-10-20, seven days before GAL-D27
             created the standing delegation that the format rule now allows.
Question:    Who decided GAL-D11, and how is the field corrected?
Options:     (a) Edit the decider field in place.
             (b) Append this correction beside it and leave the entry as written.
Disposition: (b). GAL-D11 stands as written. Its own text records the change as
             PM-fixable inside existing rules, and its decider field cites
             ref:DEFECT-4; the authority it applied was those rules, which the
             operator had ratified. The reference project's record of who signed
             off is not available to the kit's maintainers, so this correction
             does not name a person who ruled it; it records that no delegation
             existed on that date and that the field should have named the
             operator's existing rules rather than the supervisor.
Reasoning:   The format rule that a decider is a person predates GAL-D27, and
             GAL-D27 amends it going forward only. An entry from before the
             delegation that names the supervisor is the defect that rule
             describes; GAL-D07-C1 is the shape for correcting it.

### GAL-D12: Agents commit every green step; the harness denies destructive git
Date:        2026-10-15
Decider:     Operator (reference: R-commit-early and R-recon)
Origin:      Uncommitted work in a worktree is unrecoverable under the harness's
             deny list, and the first orphaned agent run was recoverable only
             because it had committed as it went.
Question:    What must an agent do with work in progress, and what may it never do?
Options:     (a) Commit at the end.
             (b) Commit every green micro-step as it goes; the harness denies
                 checkout, restore, reset, clean, stash and any force push at the
                 permission layer.
Disposition: (b).
Reasoning:   With destructive verbs denied, uncommitted work has no recovery path,
             so the only durable state is a commit. An agent that dies mid-run
             leaves its commits; an agent that commits at the end leaves nothing.
             The deny list is enforced by the harness, not by instruction, because
             instructions can be reasoned around and permission layers cannot.

---

### GAL-D13: Instruction files are attended-only write surface
Date:        2026-10-21
Decider:     Operator (reference: LOOP-13 ruling, attended session 2026-10-21)
Origin:      An unattended tick attempting an owed amendment to the protocol file
             was refused three times by the substrate's permission classifier as
             "Instruction Poisoning", including a write of the replacement
             paragraph to a scratch file outside the repository with no edit
             performed. The trigger was the content, imperative protocol prose
             destined for a later agent, not the mechanism.
Question:    Who may edit the files that govern later unattended runs, and when?
Options:     (a) Treat the refusal as a substrate defect and route around it.
             (b) Make the protocol file, the agent ground-rules file and the
                 harness settings attended-only: edited by the supervisor only in
                 a session with the operator present, on a branch that merges
                 under the gate; an unattended run parks an owed amendment and
                 never attempts it.
             (c) Move protocol amendments into the stored prompt instead.
Disposition: (b).
Reasoning:   An unattended agent rewriting the instruction file that governs later
             unattended agents is the exact shape the guard exists to stop, and
             every protocol amendment the reference loop had landed before this
             ruling would be refused today. (a) builds on the assumption that the
             guard will keep failing open. (c) violates GAL-D07. (b) costs one
             attended session per amendment and makes the authorship of every
             protocol change a human-present event by construction. Descriptive
             writes (cursor, decision queue, receipts, state files) are unaffected
             and remain unattended write surface.

---

### GAL-D14: An agent runs in the foreground; a result event never substitutes for a terminal record
Date:        2026-10-21
Decider:     Operator (reference: LOOP-11 riders (e) and (f), attended session
             2026-10-21, after the LOOP-11 correction)
Origin:      A finished agent emitted its result event, then stayed resident for
             fifteen minutes waiting on a background task it had spawned for its
             gate run, answered a stale wakeup with a second result event, and only
             then exited. The supervisor's first diagnosis blamed the job daemon and
             recommended accepting the agent's own result event as a terminal
             signal; the correction showed the daemon was right and the process was
             genuinely alive.
Question:    How does the loop prevent an agent from outliving its own completion
             report, and what does the harvest do when it sees a result event
             before a terminal record?
Options:     (a) Accept the result event as terminal for harvest purposes.
             (b) Shorten the dispatch timeout.
             (c) Fix job reaping in the daemon.
             (d) Accept the exposure.
             (e) The dispatch prompt forbids background tasks, monitors and
                 scheduled wakeups, so the final result and process exit coincide.
             (f) Step 3 states that a result event with a non-terminal record means
                 wait, never harvest.
Disposition: (e) and (f). (a) withdrawn: it would have had the supervisor tear
             down a worktree with a live agent inside it. (b) rejected: trades a
             liveness bug for a correctness bug. (c) not applicable to this
             incident. (d) rejected.
Reasoning:   GAL-D09 held: terminal status only was the rule that kept the
             supervisor from racing a live process. The cost was one tick, not the
             hours the first diagnosis projected. (e) removes the cause; (f) closes
             the door the withdrawn (a) would have opened, so that no later
             supervisor rediscovers it as a shortcut.

---

### GAL-D15: The decision queue is append-only intake; the ledger is the sole closure record
Date:        2026-10-21
Decider:     Supervisor under the operator's explicit delegation, operator present
             (reference: LOOP-14, attended session 2026-10-21)
Origin:      Following GAL-D13, an unattended tick was refused writes to the
             decision queue and the project state file, which GAL-D13 did not
             cover. The refused writes were descriptive in form but carried
             ruling-shaped prose: dispositions, and a narrative telling later
             ticks what the current unit was.
Question:    Which bookkeeping writes may an unattended run make once instruction-
             shaped content is refused regardless of file?
Options:     (a) Extend GAL-D13 to the queue and the state file by name.
             (b) Stop writing closure into the queue at all: the queue becomes
                 append-only intake, the ledger is the sole closure record, and
                 closure is read by presence of a ledger entry.
             (c) Retry refused writes next run.
             (d) Leave the files stale indefinitely.
Disposition: (b), plus the state-file amendment from (a): an unattended run writes
             only the state file's header; the narrative is attended carriage.
             (c) and (d) rejected.
Reasoning:   (b) removes the class of write that was being refused instead of
             naming files, and matches how the two records are actually read:
             the ledger as authority, the queue as a queue. A queue that reports
             ruled items as open will eventually cause a run to re-raise a settled
             decision, which is the rule 7 failure in a different file. The
             general form is: text that reads as a ruling or as an instruction to a
             later run is attended-only by content, whatever file it lands in.

---

### GAL-D15-C1: Correction to the decider of GAL-D15
Date:        2026-12-19
Decider:     Operator (fix plan item P10, approved 2026-12-19)
Origin:      Kit deep dive 2026-12-18, finding F-G1. GAL-D15 names the
             supervisor as its decider on 2026-10-21, six days before GAL-D27
             created the standing delegation that the format rule now allows.
Question:    Who decided GAL-D15, and how is the field corrected?
Options:     (a) Edit the decider field in place.
             (b) Append this correction beside it and leave the entry as written.
Disposition: (b). GAL-D15 stands as written. Its decider field itself records
             that the operator was present and delegated explicitly in the
             attended session of 2026-10-21 (LOOP-14), so the authority was the
             operator's, given in that session for that ruling. The reference
             project's record of the operator's own words is not available to
             the kit's maintainers, so this correction names the operator as
             decider on the strength of that field alone, and no more.
Reasoning:   A delegation given in the room for one ruling is the operator
             deciding through the supervisor; it is not the standing delegation
             GAL-D27 created later. Naming the supervisor alone hid that, which is
             the defect the format rule describes.

### GAL-D16: The lock owner is written to the cursor at acquisition
Date:        2026-10-21
Decider:     Supervisor under the operator's explicit delegation, operator present
             (reference: LOOP-15, attended session 2026-10-21)
Origin:      A tick lost its execution bridge mid-run and left the mutex ref held
             with no cursor evidence of who held it. The next tick could only wait
             out the steal window. The after-the-fact lock record landed by the
             GAL-D13 carriage records a lock only once it has been released.
Question:    How does a later run tell a crashed owner from a live one?
Options:     (a) Write the lock_history entry at acquisition with released_at null
                 and fill it at release.
             (b) Rely on the reflog and the steal window.
             (c) Shorten the steal window.
Disposition: (a).
Reasoning:   One extra cursor write per run, and the cursor is then honest about
             who holds the lock at every moment. The steal window stays as the
             safety margin instead of being the only evidence. (b) leaves the gap;
             (c) trades it for a liveness race.

---

### GAL-D16-C1: Correction to the decider of GAL-D16
Date:        2026-12-19
Decider:     Operator (fix plan item P10, approved 2026-12-19)
Origin:      Kit deep dive 2026-12-18, finding F-G1. GAL-D16 names the
             supervisor as its decider on 2026-10-21, six days before GAL-D27
             created the standing delegation that the format rule now allows.
Question:    Who decided GAL-D16, and how is the field corrected?
Options:     (a) Edit the decider field in place.
             (b) Append this correction beside it and leave the entry as written.
Disposition: (b). GAL-D16 stands as written. Its decider field itself records
             that the operator was present and delegated explicitly in the
             attended session of 2026-10-21 (LOOP-15), so the authority was the
             operator's, given in that session for that ruling. The reference
             project's record of the operator's own words is not available to
             the kit's maintainers, so this correction names the operator as
             decider on the strength of that field alone, and no more.
Reasoning:   A delegation given in the room for one ruling is the operator
             deciding through the supervisor; it is not the standing delegation
             GAL-D27 created later. Naming the supervisor alone hid that, which is
             the defect the format rule describes.

### GAL-D17: The plan is countable and the status page is generated from the tree
Date:        2026-10-21
Decider:     Operator (reference: three rulings in an attended session; design by
             the supervisor under that direction)
Origin:      The reference project's tracker was updated by hand from whichever
             session was open, had no data source of record, could not project a
             date, and its own status session said so.
Question:    How does the loop give constant, trustworthy visibility to someone
             who will not read handoffs?
Options:     (a) A scheduled task that rewrites a tracker page from prose.
             (b) A plan of record in the repository (plan.json, under the gate), a
                 deterministic read-only snapshot script with provenance shas, a
                 validator that gates publication, and a fixed page the status
                 task republishes with a fresh snapshot beside it. The only prose
                 is a labeled narrative.
             (c) Keep the hand-maintained tracker.
Disposition: (b). The hand-maintained tracker is retired. Projection is derived
             from measured throughput and a declared packets-per-unit assumption
             the page shows; it is never chosen.
Reasoning:   Every number an investor reads should trace to a commit. (a)
             inherits every weakness of the hand tracker and adds drift. (b) puts
             judgment in two reviewable places, the script and the page, and keeps
             the task itself mechanical, which is why the cheapest model runs it
             (rule 10). The task is read-only on the repository and never takes
             the lock: it is a fifth loop item beside tick, digest and the two
             watchdogs, not a second supervisor.

### GAL-D18: The loop publishes; the operator never pushes
Date:        2026-10-27
Decider:     Operator (reference project, attended ruling 2026-10-21, as ref:D40)
Origin:      Publishing main was the human's job, so the published branch lagged
             the gated one by however long the human was away, and nobody could
             tell a merge that had not been pushed from one that had.
Question:    Who publishes the branch the loop has already gated and merged?
Options:     (a) The operator pushes when convenient.
             (b) The supervisor publishes after every fast-forward, through a
                 governed path with the credential passed by reference, from a
                 throwaway worktree removed in the same run.
Disposition: (b). Never force, never mirror, never a branch other than main.
Reasoning:   A merge the loop performed is a merge the loop should finish. If the
             publish is refused by a permission layer, that refusal is recorded as
             evidence for the operator's settings and retried by the next run; it
             is never a reason to hand the push back to the human, because that
             reintroduces exactly the lag this closes. Report the gap with a
             left-right count against the remote rather than counting local
             commits, so a partial push is visible.

---

### GAL-D19: Machine state is written as a structured round trip
Date:        2026-10-27
Decider:     Operator (reference project, as ref:D42)
Origin:      The cursor is JSON that both a human and a supervisor edit. A prose
             edit to a machine-read file corrupts it silently and the next reader
             fails somewhere unrelated.
Question:    How does anything write the cursor without risking its structure?
Options:     (a) Careful text editing.
             (b) Parse the file, confirm that re-serializing the parsed object
                 reproduces the bytes exactly, then edit the object, re-serialize
                 and write.
Disposition: (b). A round trip that is not byte-identical is a refusal to write,
             not a warning.
Reasoning:   The byte-identical check is the whole point. It proves the writer's
             serializer agrees with the file's existing shape before the writer is
             trusted to replace it, which catches an unexpected key order, a lost
             unicode escape or a hand edit that did not round trip. Writing is
             cheap; discovering a corrupted cursor three runs later is not.

---

### GAL-D20: A gate step that cannot run fails the gate
Date:        2026-10-27
Decider:     Operator (reference project, as ref:D44)
Origin:      A gate step whose tool was missing reported success by doing nothing.
Question:    What does the gate do when a step cannot execute at all?
Options:     (a) Skip it and note the skip.
             (b) Fail the gate.
Disposition: (b). Fail closed. A skip is recorded in the receipt only where a
             decision has explicitly made that step conditional, and the condition
             and the skip are both named there.
Reasoning:   A gate is a claim that the suite ran. A step that silently did not run
             turns that claim into a lie that nobody can see from the receipt. The
             cost of (a) is a green gate on an unverified tree, which is the one
             thing the gate exists to prevent.

---

### GAL-D21: The work commit precedes the gate of record, and the agent asserts the binding
Date:        2026-10-27
Decider:     Operator (reference project, as ref:D49)
Origin:      An agent ran the gate on a dirty tree, so the receipt bound nothing
             and the packet looked green.
Question:    How does a reviewer know the agent's gate ran on the work it shipped?
Options:     (a) Trust the agent's summary.
             (b) Require the work committed first, the gate run on that commit,
                 the receipt committed as its own next commit, and the agent to
                 assert in its receipt that the gate's bound commit equals its work
                 commit. The review flags a null or mismatched binding.
Disposition: (b). A null binding means the gate ran on a dirty tree and is not the
             gate of record.
Reasoning:   The independent gate the supervisor runs stays authoritative, so the
             flag alone is not a rejection. But an agent that cannot state what its
             own gate bound has not demonstrated it understands what it proved, and
             that is worth catching before review rather than after merge.

---

### GAL-D22: Scope facts come from a probe at ruling time
Date:        2026-10-27
Decider:     Operator (reference project, as ref:D50)
Origin:      A ruling fixed a file list from an agent's halt-receipt prose. The
             file named did not hold the construct. The packet halted, and the
             cycle was lost.
Question:    Where does a decision get its facts about the tree?
Options:     (a) From the agent output that raised the question.
             (b) From a read-only probe run at the moment of ruling, cited inline.
Disposition: (b). Never from an agent's prose, never from memory, never from a
             prior document that was itself written from either.
Reasoning:   Agent prose is a claim about the tree made by something that had a
             reason to stop. Memory is worse: it was true once. A probe costs
             seconds and converts a ruling from plausible to checkable. When the
             probe contradicts the intake, say so in the ruling; that contradiction
             is itself a defect worth recording, and in the reference project it
             twice caught a supervisor error before it reached a packet.

---

### GAL-D23: Every required criterion names a test the gate can reach
Date:        2026-10-27
Decider:     Operator (reference project, as ref:D51, amended by ref:D69 and ref:D77)
Origin:      Packets carried criteria that no test proved, and later a packet whose
             surface had no test harness at all could not be cut under the original
             rule.
Question:    What makes an acceptance criterion real?
Options:     (a) A clear statement of the desired behaviour.
             (b) A named test file that proves it, where the probe shows the
                 harness that file needs already exists, cited by an existing test
                 that uses it.
Disposition: (b), with two amendments. REACHABILITY: a harness that exists is not
             a harness the criterion can be reached from; the probe shows the path,
             not just the presence. NO NATIVE HARNESS: for a surface with no
             language-native test harness, the equivalent is a deterministic
             self-check script the gate runs over committed fixtures, with each
             criterion naming the fixture it asserts over. Never prose, never a
             manual step, never a criterion the gate cannot reach.
Reasoning:   The rule exists so a criterion is falsifiable by the thing that merges
             it. Written too narrowly it made its own remedy uncuttable, which is
             how the amendments arrived. Widening what counts as a test is correct;
             widening whether one is required is not.

---

### GAL-D24: A receipt commit touches only the receipt directory
Date:        2026-10-27
Decider:     Operator (reference project, as ref:D52)
Origin:      A supervisor committed a receipt alongside an unrelated file, which
             changed the tree the receipt was binding.
Question:    What may ride in the commit that carries a gate receipt?
Options:     (a) Whatever bookkeeping is pending.
             (b) The receipt directory and nothing else.
Disposition: (b). Any other surface rides its own commit before the gate runs.
Reasoning:   The binding rule excludes the receipt directory from the hash so that
             committing the receipt cannot change what it binds. That exclusion
             covers that directory and nothing else, so a second file in the same
             commit invalidates the very receipt being written.

---

### GAL-D25: The scope probe sweeps back-references
Date:        2026-10-27
Decider:     Operator (reference project, as ref:D56)
Origin:      A packet added a member to a set that an earlier packet had asserted
             was complete. The earlier assertion failed, in a file the new packet
             had never heard of.
Question:    How far does a packet's file list reach?
Options:     (a) The files the change touches.
             (b) Those, plus every site that asserts over a set the change extends,
                 found by grepping the workspace for each literal the criteria will
                 change.
Disposition: (b), limited to the assertion. When a packet extends a closed set a
             prior packet asserted exhaustively, that prior packet's assertion
             sites are in scope by default, for the assertion only.
Reasoning:   An exhaustive assertion is a promise about the whole set, so adding to
             the set breaks it by construction. The sweep is mechanical and cheap;
             discovering it from a red gate costs a cycle, and discovering it after
             merge costs trust in the suite.

---

### GAL-D26: The product is held to the standards of the category it claims
Date:        2026-10-27
Decider:     Operator (reference project, as ref:D61)
Origin:      Decisions were being made against what the current single-tenant
             deployment needed, while the product was described as a competitor to
             an enterprise platform.
Question:    What standard does a decision get judged against?
Options:     (a) What the present deployment requires.
             (b) What a shipped product in the claimed category would require.
Disposition: (b). A known gap may ship only when the decision names the gap, names
             its closure path, and names the deploy gate that blocks the unsafe
             shape until it closes. "Good enough for the current deployment" is
             never accepted without those three.
Reasoning:   The bar is what stops a series of locally reasonable choices from
             compounding into a product that cannot be sold. It sits beside the
             hard invariants and never replaces them: where the bar and a
             convenience conflict the bar wins, and where the bar and an invariant
             conflict the work stops for a recorded decision. Making it operational
             matters more than stating it, so it appears in three places: a section
             in the packet template, a one-line verdict in every review, and a
             provisioning rule that refuses to cut a packet whose section is
             unfilled.

---

### GAL-D27: A standing delegation may move rulings to the supervisor, within four limits
Date:        2026-10-27
Decider:     Operator (reference project, as ref:D64)
Origin:      The loop idled for want of authority. Work that was ready to cut
             waited on a human to rule a question the record could already settle.
Question:    May the supervisor rule, and if so with what limits?
Options:     (a) No. The operator rules everything, and the loop idles.
             (b) A time-boxed grant, renewed by hand.
             (c) A standing grant with explicit limits and a reversal path.
Disposition: (c), with four limits that the grant does not loosen. (1) Hard
             invariants are not negotiable; a plan needing one traded is refused,
             not ratified. (2) AN UNATTENDED RUN NEVER RATIFIES. (3) The operator
             keeps the physical acts: credentials, permission settings, deploy
             windows, anything reaching production. (4) Rulings that land code are
             flagged as expensive to reverse, so review stays possible.
Reasoning:   Limit (2) is the load-bearing one and it is a security property, not
             an etiquette. An unattended supervisor run reads agent output, logs
             and receipts. If such a run could ratify, any text an agent emitted
             could manufacture a decision, which inverts the authority hierarchy
             this method is built on. Ratification therefore stays with runs whose
             inputs are human-authored artifacts: the ledger, the decision queue,
             the status file and the streams. This amends the format rule that a
             decider is always a person: under a standing delegation the decider
             field names the delegation and the supervisor acting under it, and the
             operator's reversal right is what keeps it accountable.

---

### GAL-D28: One unmerged ledger carriage at a time
Date:        2026-10-27
Decider:     Supervisor under the standing delegation (reference project, as ref:D67)
Origin:      Two branches both appended to the end of the ledger. The second
             conflicted with the first the moment either landed, and a run had to
             stop and park rather than resolve it.
Question:    How many unmerged branches may carry ledger appends?
Options:     (a) As many as rulings require.
             (b) Exactly one.
Disposition: (b). A ruling made while one is outstanding is appended to that same
             branch. When main has moved under an outstanding carriage, the
             attended supervisor re-cuts it from current main and re-applies its
             appends; the cursor records the base it was cut from.
Reasoning:   Two append-only writers at the end of one file conflict
             deterministically, so this is arithmetic rather than bad luck. A run
             still never resolves a carriage conflict, which is unchanged and
             correct; this removes the situation that produces one.

---

### GAL-D29: Boot time is the liveness oracle
Date:        2026-10-27
Decider:     Supervisor under the standing delegation (reference project, as ref:D79)
Origin:      A job record reported itself running for seven days, across a reboot,
             with empty logs and a worktree that no longer existed.
Question:    When may a run conclude that a non-terminal job is dead?
Options:     (a) Only on a terminal status, parking indefinitely otherwise.
             (b) Also when the job started before the operating system's last boot.
Disposition: (b). A job whose start time precedes the current boot is DEAD,
             whatever its record says, and may be treated as terminal with no
             further evidence and recorded as dead-by-boot.
Reasoning:   No process survives a reboot, so this is proof rather than inference,
             and it involves no pid, so GAL-D09's prohibition on pid polling is
             untouched. The existing timeout rule can only ever park, because
             silence is not death. This adds a conclusion where one is available
             and takes none away: a non-terminal job started after the last boot
             stays indeterminate.

---

### GAL-D30: The status plane shows no figure it did not compute that run
Date:        2026-10-27
Decider:     Supervisor under the standing delegation (reference project, as ref:D66)
Origin:      The status page republished a block of hand-maintained values under a
             fresh timestamp for days. One of them described a property as healthy
             while a confirmed breach of it sat in the decision queue.
Question:    What may the generated page display?
Options:     (a) Computed figures plus a maintained block that changes rarely.
             (b) Only what the snapshot computed for the run that publishes it.
Disposition: (b). A value that cannot be recomputed is labelled with the date it
             was asserted, excluded from every count and risk derived from it, or
             omitted. The validator fails the run when a rendered field has no
             computed source, and a failed validation publishes nothing.
Reasoning:   This extends GAL-D17 from where the numbers come from to what the page
             may show. A stale figure under a fresh timestamp is worse than no
             figure, because the timestamp is the reader's evidence of freshness.
             The same run also showed a counter including entries its own text
             marked resolved, which inflated both a count and the risk derived from
             it: a figure can be computed every run and still be wrong, so the rule
             is about provenance and the review is about correctness.

---

### GAL-D31: Dispatch cost is proportional to available work, and the gatekeeper fails open
Date:        2026-10-27
Decider:     Operator (reference project, direction) and supervisor (design)
Origin:      Budget exhaustion stopped the loop twice. The supervisor is the most
             expensive scheduled item, it loads its full protocol before it reads
             any state, and an idle run costs very nearly what a working run costs.
             Two consecutive runs did exactly that against an empty queue.
Question:    How does the loop stop paying supervisor prices for idle hours?
Options:     (a) Run the supervisor less often, which also slows real work.
             (b) Downgrade the supervisor's model, which is where review judgment
                 lives.
             (c) A cheap gatekeeper that reads only the cursor and wakes the
                 supervisor when there is work.
Disposition: (c). The gatekeeper runs on the cheapest adequate model, reads the
             cursor and the lock, and fires the supervisor unless the cursor
             explicitly declares the queue empty. The supervisor keeps a sparse
             self-schedule as a floor, so a dead gatekeeper cannot silence the loop
             for longer than that interval.
Reasoning:   The gatekeeper FAILS OPEN, and that is the whole safety argument: if
             anything is unreachable, unparseable, ambiguous or merely surprising,
             it fires. A wrong fire costs one supervisor run. A wrong silence stops
             the loop, which this method has already paid for in days. (b) is
             rejected because the expensive judgment is exactly the part worth
             paying for: in the reference project the supervisor's probe found a
             real cross-tenant defect and, separately, caught a dependency trap
             before dispatch that would have cost a full cycle. Cheapening the
             reviewer to save on review is the wrong direction. Note that the
             gatekeeper becomes the thing that must run hourly, so the watchdogs
             must watch it rather than the supervisor once the supervisor leaves
             its dense schedule.

---

### GAL-D32: An outstanding ledger carriage is work in the queue
Date:        2026-10-28
Decider:     Operator (reference project, as ref:D90 and ref:D97, both ruled under the
             standing delegation)
Origin:      Three rulings in one day sat on short-lived carriage branches that
             never reached main. Runs read the ledger on main (GAL-D05), so each
             was invisible: twice the stranded ruling was the very work the loop
             then reported itself idle for want of, and the third was the rule
             that would have caught the first two. GAL-D03 says where an append
             rides and GAL-D28 says how many carriages may exist; neither says
             what happens to a carriage with nothing left to ride.
Question:    What happens to a ledger carriage when the packet queue empties, and
             when may a run declare the queue empty?
Options:     (a) Wait for the next packet branch; the carriage rides it whenever
                 that is.
             (b) The deciding session gates and merges its own carriage.
             (c) Every run probes for an outstanding carriage by content before
                 it may declare the queue empty or blocked, and the run that
                 finds one lands it as its own gated carriage when no packet
                 branch will carry it.
             (d) Accept the exposure.
Disposition: (c). Outstanding means: a carriage tip that is not an ancestor of
             main AND whose diff against main on the ledger adds a decision
             heading main lacks. Ancestry alone is not the test, because
             superseded branches would report forever. A non-empty probe is work
             in the queue: the run re-cuts the carriage from current main,
             verifies that the ledger differs from main by exactly the original's
             added text, runs the independent gate and fast-forwards. That is
             landing, not ratifying; the run writes no ruling of its own, and a
             conflict still stops and parks (GAL-D28). A held idle or blocked
             determination is re-tested against the same probe at the start of
             every run. (a) is what stranded three rulings. (b) rejected: a
             session that both rules and merges puts its rulings on main without
             the independent gate, which is GAL-D27 limit (2) by another route.
             (d) failed twice in one day.
Reasoning:   The ledger on main is the only ledger a run reads, so a ruling
             anywhere else does not exist to the loop. The probe makes that state
             loud within one cadence, and the vehicle already existed, because a
             run can gate and merge a supervisor-surface branch. The rule is
             written as a probe keyed on content so that litter branches stay
             quiet and so that the check cannot be satisfied by remembering.

---

### GAL-D33: No trigger of the supervisor depends on the operator's machine being awake
Date:        2026-10-28
Decider:     Operator (reference project, attended session 2026-10-28; the
             standing recommendation recorded in the cursor after the third
             device-absence outage)
Origin:      Between 00:18Z and 00:29Z on 2026-10-28 the operator's computer was
             unreachable and the scheduler auto-disabled every task that required
             it, each with suspension_reason device_absent: the gatekeeper, the
             supervisor and the decision session, in eleven minutes. The loop had
             no dispatcher for an hour. A cloud-only watch created three hours
             earlier ran throughout. This was the third time device absence had
             switched off the only dispatcher.
Question:    Which loop components may be bound to the operator's machine?
Options:     (a) All of them except the cloud watchdog, with the watchdog layer
                 to catch the disable.
             (b) No trigger of the supervisor is device-bound. The gatekeeper,
                 the supervisor and the decision session run without a device
                 binding and reach the repository through the execution
                 substrate; only a component whose job is the machine itself,
                 the device watchdog, is bound to it.
             (c) Find a scheduler that does not auto-disable.
Disposition: (b), wherever the execution substrate is reachable from the cloud,
             as the reference substrate is. A component that a closed laptop can
             switch off must never be the loop's only trigger. Where the
             substrate is a shell on the machine and nothing else, the binding is
             unavoidable and is recorded as a known weakness with its cost; the
             cloud watchdog is then the only cover and the sparse-backstop
             cutover (GAL-D35) is not available.
Reasoning:   (a) is what the kit carried and it was disproved three times. The
             watchdog layer shortens an outage; it does not prevent one, and a
             watchdog that alerts a sleeping operator at midnight has preserved
             the outage, not the loop. A run that cannot reach the machine ends
             quietly in one line and costs nothing; a task the scheduler has
             disabled costs the loop until a human notices. (c) swaps the
             scheduler, which is a swap point, and still leaves the loop
             depending on a machine for a job that needs the machine only for a
             few commands.

---

### GAL-D34: The gatekeeper judges dispatchability from the cursor's determination, and a run that ends with nothing in flight says so in every field
Date:        2026-10-28
Decider:     Operator (reference project, gatekeeper corrected in the attended
             session of 2026-10-28; the obligations ref:DEFECT-31 left open there are
             ruled here for the kit)
Origin:      The reference gatekeeper skipped only on the literal state name
             idle. ref:D97 then introduced idle-blocked, so a loop that was provably
             unable to dispatch fired the expensive supervisor every hour, the
             inverse of the gatekeeper's purpose. Separately, a supervisor run
             that parked on a failed gate left the cursor's top-level job_id
             naming a job harvested two runs earlier, and the gatekeeper's first
             rule, a non-null job_id fires, produced the same wrong fire for as
             long as the loop stayed blocked. The same parked run had left queued
             and the next-action text describing a packet merged two runs before,
             handing its successor a stale instruction.
Question:    What may the gatekeeper key its skip on, and what does a run owe the
             cursor's other readers when it ends with nothing in flight?
Options:     (a) Enumerate every state name that means skip, and keep the list
                 current as the ledger grows.
             (b) The gatekeeper skips only on the cursor's freshly written
                 determination that nothing is dispatchable, whatever the state
                 is called, and fires on anything else; and every run that ends
                 with no job in flight clears job_id, dispatched_at and all
                 in-flight language, and rewrites queued and any next-action
                 field to describe the situation it is leaving, not the one it
                 found.
             (c) Invert the gatekeeper's rule order so a blocked determination
                 outranks a non-null job_id.
Disposition: (b). The determination has two shapes with one consequence, an
             empty queue and a blocked queue, and the skip covers both. The
             job_id rule stays first, because fail-open is the gatekeeper's
             safety argument and a cursor that lies about in-flight work is the
             run's defect, not the gatekeeper's. A run that parks writes its
             state and its gate result and refreshes its successor's
             instructions in the same write; a partial write is a defect of the
             run. (a) rejected: the set of state names grows with the ledger and
             a cheap reader cannot be re-taught every time. (c) rejected: it
             teaches the gatekeeper to reason about staleness, which is exactly
             the judgment it was built not to need.
Reasoning:   The cursor is a shared bus with more than one reader. The supervisor
             can reason about a stale field; a cheap scheduled task cannot, and
             it costs money every hour it is misled. Keying the skip on a
             determination the run re-tests every time (GAL-D32) rather than on
             a name that can go stale puts the truth-keeping obligation on the
             one component with the judgment to keep it. The reference saw both
             halves of this in one day.

---

### GAL-D35: The gatekeeper cutover has three preconditions
Date:        2026-10-28
Decider:     Operator (reference project, attended session 2026-10-28; extends
             the arming rule the kit already carried)
Origin:      The reference gatekeeper ran for a day without automatic approval,
             so every firing waited on a human who was often asleep, and nothing
             noticed because the supervisor's own hourly schedule covered the
             gap. The next day the gatekeeper was auto-disabled by device absence
             alongside the supervisor it fronts. Had the supervisor already been
             on its sparse backstop, either condition would have slowed the loop
             to the backstop interval with no alert.
Question:    When may the supervisor leave its hourly schedule for the sparse
             backstop behind the gatekeeper?
Options:     (a) When the gatekeeper has fired at least once.
             (b) When the gatekeeper has demonstrated its skip path on a
                 genuinely empty or blocked queue, runs with automatic approval,
                 and carries no device binding the scheduler can disable; all
                 three read back from the scheduler's own task record, not from
                 what was asked for.
Disposition: (b). Until all three hold the supervisor keeps its hourly schedule
             and the gatekeeper runs beside it; the mutex makes the overlap safe.
             A gatekeeper that needs approval is decorative: it fires when
             someone is awake. A gatekeeper the scheduler can switch off is a
             single point of failure in front of the component the loop depends
             on.
Reasoning:   The skip path is the one that can stop the loop, so it has to be
             observed; the kit already said so. Approval and device binding are
             the two ways a correct gatekeeper still fails to fire, and both are
             invisible from the tree, which is why the evidence is the
             scheduler's record and why the arming step reads it back.

---

### GAL-D36: A gate that removes a capability names its replacement
Date:        2026-10-28
Decider:     Operator (reference project, as ref:D98, attended)
Origin:      The reference correctly gated its migration embed out of the
             production binary, and nothing replaced the production migration
             path. Three decisions that were each right met at a point nobody
             stood on: a production database that could not take a migration and
             could not state its own schema version, discovered when a deploy
             window was scoped to apply migrations that had no mechanism to run.
Question:    What does a build-integrity decision owe when it subtracts something
             the system used to be able to do?
Options:     (a) Nothing beyond the gate; the subtraction is the point.
             (b) The decision names what now performs the removed capability, or
                 names the gap, its closure path and the deploy gate that blocks
                 the unsafe shape until it closes (the GAL-D26 three), and a
                 probe at ruling time confirms the replacement exists.
Disposition: (b). A gate that subtracts is ratified only with its replacement or
             its named gap. Building the replacement does not grant the authority
             to run it: the capability and its trigger are separate decisions.
Reasoning:   Each of the three decisions was reviewed on its own terms and
             passed. None was asked what the system could no longer do once all
             three held, because no rule asked. The question is cheap at ruling
             time and expensive at deploy time, and the GAL-D26 three were
             already the form for a named gap; this makes them owed by
             subtractions as well as by shortfalls.

---

### GAL-D37: The probe at ruling time covers intakes and prior findings
Date:        2026-10-28
Decider:     Operator (reference project, attended session 2026-10-27, where the
             error was made and corrected)
Origin:      The reference supervisor repeated a filed intake's claim to the
             operator, that four deploy gates were in no runbook, without
             checking it. The gap had been closed on main: only one gate was
             absent and a ruling already assigned it. GAL-D22 required a probe
             for facts about the tree, and the supervisor had probed the file
             list; it had not probed the claim.
Question:    What does the probe-before-ruling rule cover?
Options:     (a) File lists, paths and constructs: the tree facts GAL-D22 names.
             (b) Those, plus every intake, prior finding and parked item that a
                 ruling or a report relies on, re-read against current main at
                 the moment of use.
Disposition: (b). An intake is a claim about the tree made at the time it was
             filed, by a run that may have been wrong, about a tree that has
             since moved. Before a ruling cites one or a report repeats one, the
             run re-tests the claim and says whether it still holds. A
             contradiction between the intake and the probe is recorded as a
             defect of the intake.
Reasoning:   GAL-D22's own reasoning says memory is worse than agent prose
             because it was true once. A filed intake is memory with a heading.
             The probe costs seconds; the miss cost a false report to the
             operator and, had it been ruled on, a packet cut to close a gap that
             was already closed.

---

### GAL-D33-C1: Correction to the evidence cited by GAL-D33 and GAL-D35
Date:        2026-10-28
Decider:     Operator, in an attended review of the kit
Origin:      GAL-D33's disposition says the unbound shape is available "as the
             reference substrate is", and GAL-D35 says all three cutover
             preconditions are "read back from the scheduler's own task
             record". The audit behind both had read the reference scheduler's
             approved-folders field as the device binding and concluded that
             the reference's gatekeeper and supervisor already ran unbound.
Question:    What does the reference actually demonstrate, and how is a device
             binding verified?
Options:     (a) Edit the two entries.
             (b) Append this correction beside them, never over them.
Disposition: (b). The entries stand as written; this records what was wrong.
             The reference's gatekeeper, supervisor and decision session were
             all still bound to the machine on 2026-10-28, which is exactly why
             all three were auto-disabled with device_absent in eleven minutes.
             Unbinding them is the standing recommendation in the reference,
             not an accomplished fact. The one component that has demonstrated
             the unbound shape is the hourly watch created without a device
             requirement, which survived the window. The approved-folders field
             in the scheduler's listing is not the binding and the listing does
             not expose the binding at all; the only API-visible signal is the
             "still requires that computer" line returned on a prompt update,
             observed on the gatekeeper while its listing showed no folders.
             GAL-D35 therefore reads: approval is read back from the task
             record; the binding is verified by whatever signal the scheduler
             gives, and a scheduler that gives none means the task is treated as
             bound.
Reasoning:   The design requirement in GAL-D33 is strengthened by the
             correction, not weakened: three bound tasks died together and the
             one unbound task did not. But a kit that told adopters the
             reference already runs unbound would have cited as a proof the
             exact thing that failed. The attended supervisor made the same
             misreading of the folders field earlier the same day, which is why
             the field is now named in SWAP-POINTS section 6 as the trap it is.

---

### GAL-D39: The review and the agent's receipt live in the receipts directory
Date:        2026-12-19
Decider:     Operator
Origin:      Kit deep dive 2026-12-18, finding F-P1. Protocol step 4 wrote the
             review to `<loop home>/receipts/` on the packet branch, outside the
             binding rule's exclusion, between the gate and the merge, so the
             tree that merged was not the tree the receipt bound. The packet
             template placed the agent's own receipt outside the exclusion the
             same way (finding F-S6).
Question:    Where do the supervisor's review and the agent's receipt live?
Options:     (a) Keep them under the loop home and re-gate after writing them.
             (b) Move them into the receipts directory, the binding rule's only
                 exclusion, and commit the review with the gate receipt in one
                 commit that touches the receipts directory and nothing else.
             (c) Keep the review off the branch, in the cursor or the report.
Disposition: (b). The review is written to `<receipts dir>/<packet>.review.md`
             and committed at step 6a together with the gate receipt; the
             agent's own receipt is written to the receipts directory too. This
             amends the location half of GAL-D21. Its order of work commit, then
             gate, then receipt commit stands.
Reasoning:   The binding rule excludes exactly one directory so that evidence
             can be committed without changing what it binds (GAL-D04,
             GAL-D24). Any evidence file written anywhere else on the branch
             after the gate unbinds the receipt silently, which is the failure
             METHOD section 7.2 records on three consecutive reference packets.
             (a) costs a second full gate per packet and adds no evidence. (c)
             drops the review from the history the merge carries.

---

### GAL-D40: Loop state transitions are total
Date:        2026-12-19
Decider:     Operator
Origin:      Kit deep dive 2026-12-18, findings F-P2, F-P3 and F-P8. Step 3a
             harvested only from `dispatched`, so an `indeterminate` job was
             never re-polled and step 8a would dispatch past it. Nothing wrote
             `hold-pending`, and nothing resumed a merge once a hold lifted.
             Step 2 released the lock without writing the cursor first. GAL-D29
             was in the ledger and absent from the protocol.
Question:    Must every loop state have a defined entry and exit, and must every
             exit write the cursor before the lock is released?
Options:     (a) Leave the gaps to the supervisor's judgement in each tick.
             (b) Make the state machine total: a state table in the protocol
                 naming each state's entry and exit steps; `indeterminate`
                 re-polled every tick and left only on a terminal status,
                 dead-by-boot, or an operator resolution recorded in the ledger;
                 `hold-pending` written at a held tick's stop point and resumed
                 at 6a once the hold lifts, re-gated first if main or the tip
                 moved; and every exit path through 9a then 9b.
Disposition: (b). `dispatched`, `indeterminate` and `hold-pending` all block
             dispatch at 8a. A setup failure while a packet is in the loop keeps
             that packet's state rather than overwriting it. A state with no
             exit in the protocol's table is a defect of the protocol.
Reasoning:   A state without an exit is a place the loop can enter and never
             leave. The `indeterminate` gap reintroduced two agents on one
             packet, the failure GAL-D10 exists to prevent. The early release
             at step 2 left a `lock_history` entry open, which a later tick
             reads as a crashed owner and steals against (GAL-D16). Judgement
             in an unattended run is what GAL-D09 and GAL-D14 already declined
             to rely on.

---

### GAL-D41: The cursor commit subject is a grammar
Date:        2026-12-19
Decider:     Operator
Origin:      Kit deep dive 2026-12-18, finding F-S8. The status snapshot found
             merges, quiet streaks and carriages by matching reference-specific
             words in commit subjects that the protocol never specified, so a
             fresh adopter's page showed zero merges.
Question:    How does the status plane learn what each tick did?
Options:     (a) Keep matching free-text subjects.
             (b) Read only the cursor's current fields and ignore its history.
             (c) Fix a subject grammar for every commit a tick makes on the
                 cursor branch, and have the snapshot parse it.
Disposition: (c). Step 9a commits with `cursor: tick <tick-id> <class>`, where
             class is the first that applies of `lost-lock`, `setup-pending`,
             `merged`, `dispatched`, `held`, `parked`, `quiet`. The lock commit
             at step 1c uses `cursor: tick <tick-id> acquired`. The status
             snapshot reads these subjects and nothing else in the cursor
             branch's log.
Reasoning:   The cursor branch's history is the only record of every tick. (c)
             makes it machine-readable without coupling the page to one
             project's wording. (b) loses the history: a streak of quiet ticks
             or a run of merges is not visible in one cursor write. A
             first-applicable rule makes the class unique per commit.

---

### GAL-D38: The kit manifest is the only path table
Date:        2026-12-19
Decider:     Operator
Origin:      Kit deep dive 2026-12-18, findings F-R2, F-R4 and F-S5. Where each
             kit file lands in a target was stated separately by the setup
             skill, the README, the status prompt and the setup script, and they
             disagreed: the status prompt materialized files the skill never
             copied, and the setup script copied the protocol without the packet
             template and dispatch prompt the protocol reads.
Question:    Where is it recorded which kit file goes where in a target?
Options:     (a) Each document states the paths it needs, checked by hand.
             (b) One machine-read manifest, `kit-manifest.json`, classifies every
                 tracked kit file exactly once, as copied to a target path or
                 not copied with its reason. Every other document restates it,
                 and kit-check and the contract tests fail when a tracked file
                 is unclassified or a restatement disagrees.
Disposition: (b). Target paths use the swap-point tokens and nothing else. A
             document that needs a target path restates the manifest's target
             as written.
Reasoning:   Four hand-kept tables drift by construction, and an adopter finds
             the drift at setup, the most expensive place to find it. One table
             with a structural check turns a silent disagreement into a red
             kit-check on the change that introduces it.

---

### GAL-D42: Every ruling maps to an operative artifact or is marked advisory
Date:        2026-12-19
Decider:     Operator
Origin:      Kit deep dive 2026-12-18, finding F-P4. GAL-D19, GAL-D23, GAL-D25,
             GAL-D26 and GAL-D36 were in the ledger and absent from the protocol
             and the packet template, so nothing a run follows honoured them.
             GAL-D26 says it appears in three places; none existed.
Question:    How does the kit know a ruling reached the text a run follows?
Options:     (a) Reviewers check by reading the ledger against the protocol.
             (b) `TRACEABILITY.md` holds one row per ledger id naming the
                 artifact and anchor that make it operative, or marking it
                 advisory with a reason, or superseded by a named id. kit-check
                 fails when a ledger id has no row, an operative anchor is not in
                 its artifact, the artifact does not cite the id, or an advisory
                 row gives no reason.
Disposition: (b). A new ledger entry lands with its row in the same change.
             Advisory is a stated position, never a default.
Reasoning:   Each entry the ledger gains without a carry widens the distance
             between what was ruled and what runs, and a reader of the ledger
             cannot see it. The check is structural: it proves the anchor
             exists, not that the anchor's text is right, so review stays the
             other half, as for every kit-check rule.

---

### GAL-D43: The gatekeeper fires on a lock older than the steal window
Date:        2026-12-19
Decider:     Operator
Origin:      Kit deep dive 2026-12-18, finding F-P5. The gatekeeper skipped on
             any existing tick lock. A supervisor that crashed while holding the
             lock left the ref in place, every hourly gatekeeper run then read
             the loop as busy, and only the supervisor's sparse backstop could
             reach protocol step 1b and steal it.
Question:    Does an existing lock always mean a run is in progress?
Options:     (a) Yes: skip on any existing lock.
             (b) Skip only on a lock younger than the protocol's steal
                 threshold. Fire on an older lock, or on one whose age cannot be
                 read, so a supervisor run reaches step 1b.
Disposition: (b). The gatekeeper reads the lock's reflog time against the host
             clock. The fire is safe: the run it starts either steals the lock
             by compare-and-swap at step 1b or finds it fresh and exits.
Reasoning:   Fail open is the gatekeeper's governing rule (GAL-D31), and a lock
             older than the steal window is the surprising case that rule names.
             A wrong fire costs one session. A wrong skip leaves a crashed
             owner's lock in place until the backstop runs, which after the
             cutover is hours.

### GAL-D44: Plan unit status is derived from receipts; no tick writes the plan
Date:        2026-12-20
Decider:     Operator (decision card, 2026-12-20)
Origin:      Kit deep dive 2026-12-18, finding F-P4, carried as the named gap at
             the fix plan's G4. The plan schema said ticks move a unit's status
             at dispatch and merge, which GAL-D17 implies, but pm-tick had no
             step that did it, and the only way to do it is a commit to main.
Question:    How does a plan unit's status move at dispatch and merge?
Options:     (a) Derive it. The packet names its plan unit and whether it
                 closes it; the supervisor's gate receipt and the cursor carry
                 both; the status snapshot overlays the plan's status from that
                 evidence. The plan file is never written at dispatch or merge.
             (b) A gated status change. Each move rides its own small branch
                 through the gate. Auditable, but one extra branch per move.
             (c) An ungated commit. pm-tick writes the status to main directly,
                 which breaks the rule that main changes only through the gate.
Disposition: (a). A gate receipt that merged a packet naming a unit with
             closes_unit true makes the unit done. A merged receipt that names
             it without closing it, or the cursor's current_unit while a packet
             is in flight, makes it in_flight. A cut unit stays cut. The plan's
             stored status is what an attended session set, and the snapshot
             reports it beside the derived one. GAL-D17's plan stays the source
             of what is owed, under the gate; this entry changes only how
             progress against it is counted.
Reasoning:   The receipt is already the evidence of record for a merge (GAL-D04,
             GAL-D39), and the cursor already names what is in flight, so
             derivation adds no second record that can drift from them. It keeps
             main gate-only with no new commit path, and the numbers still trace
             to a sha, which is what GAL-D17 asks of every figure. (b) doubles the
             merge traffic for bookkeeping. (c) breaks a hard invariant to save
             a lookup.

### GAL-D45: The stored tick prompt is pinned, and the tick refuses a mismatch
Date:        2026-12-20
Decider:     Operator (decision card, 2026-12-20)
Origin:      The protocol says the operator re-signs the supervisor's stored
             prompt after every amendment, but nothing in the kit signed it or
             checked it. The prompt had fallen behind pm-tick.md by three
             changes (P05, P06 and GAL-D44) with nothing to show it, and a tick
             running a stale prompt restates rules the protocol has since
             changed.
Question:    How is "the stored prompt is the one the operator signed" made a
             checked fact rather than a manual step?
Options:     (a) Keep it manual: review, paste, read back.
             (b) Pin it. A script hashes the resolved prompt body with SHA-256
                 and writes the pinned copy, ending in a PROMPT PIN line, and a
                 pins file, both onto main under the gate. The installed prompt
                 is the pinned copy. Every tick runs the script's verify mode
                 before the mutex and refuses to run when the pin on main and
                 the pin line of the prompt it was started with differ. The
                 install reads the stored prompt back and verifies its whole
                 body against the pin.
Disposition: (b). A refusing tick takes no lock and writes nothing; its stale
             last_tick is what the watchdogs report. Only the operator re-pins,
             and a re-pin rides a branch that merges under the gate like any
             other record. Until the stored prompt carries the new pin, every
             tick refuses, which is the point: a protocol amendment cannot run
             under an old prompt.
Reasoning:   A manual step that nothing checks decays, and this one already had.
             The check costs one read-only script call per tick. Its limit is
             stated, not hidden: a model cannot hash its own prompt, so the tick
             binds its prompt to main through the pin line, and an edit to the
             stored body that keeps that line is caught by the install
             read-back rather than by the tick. That is the same split the gate
             uses between what it attests itself and what the supervisor
             recomputes (GAL-D04).

---

### GAL-D46: Agent vendors are named profiles with the same fields
Date:        2026-12-23
Decider:     Operator (SEATROT, frozen at SG0)
Origin:      SEATROT, frozen at SG0. The dispatch contract was written for one
             agent CLI, and its deny list was a sentence that no configuration
             carried out.
Question:    How does GAL support more than one agent vendor?
Options:     (a) Edit the dispatch block for each install.
             (b) Named profiles with identical fields and one shared rules file.
Disposition: (b). Each vendor is a profile that states its binary, pinned
             version, arguments, rules file, grant mapping, deny mapping,
             credential kind, exhaustion evidence and reset source. A packet
             states its grant once, in neutral terms, and a script translates it
             for the seat that runs it. Every seat reads the same rules file. No
             protocol step names a vendor.
Reasoning:   Editing the block per install would leave the second vendor a
             disguised copy of the first, with its differences found one failed
             run at a time. Stated side by side they are visible: one CLI refuses
             a command outside the grant and the other runs it, which is why the
             grant is not treated as a boundary and GAL-D53 is.

---

### GAL-D47: Seat identity is static, seat status is live, and authorship is in the receipt
Date:        2026-12-23
Decider:     Operator (SEATROT, frozen at SG0)
Origin:      SEATROT, frozen at SG0. A pool of seats needs somewhere to say which
             seats exist, which can work now, and which of them wrote a packet.
Question:    Where does seat identity live?
Options:     (a) All of it in the cursor.
             (b) Static seats in seats.json on main, live status in the cursor,
                 provenance in the receipt.
Disposition: (b). seats.json names each seat, its login reference and its
             settings, and changes only under the gate. The cursor holds each
             seat's status and the runs of the packet in flight. The gate copies
             those runs into the receipt as agent_runs, adds the commits git
             finds for each, and fails if any commit on the packet branch belongs
             to no run and is not the supervisor's.
Reasoning:   The cursor lives outside the gate, so under (a) an ungated edit
             could add a login to the pool. Status changes every tick and must
             not cost a gate run. The cursor forgets a packet once it merges, so
             the receipt is the only lasting place to say who wrote it, and git
             is asked for the commits because the claim comes from outside git.

### GAL-D48: A seat is used up only when structured evidence says so
Date:        2026-12-23
Decider:     Operator (SEATROT, frozen at SG0)
Origin:      SEATROT, frozen at SG0. Codex exits 1 for every failure and
             Antigravity exits 3 for both a used-up allowance and its own time
             limit, so an exit code cannot say why a job ended.
Question:    What proves a seat is exhausted?
Options:     (a) The exit code, or the words of the message.
             (b) Structured evidence, classified by a script.
Disposition: (b). scripts/seats.ps1 -Classify returns one of ended, quota,
             billing, auth, transient or failed, checked in that order, with the
             evidence it used. A quota needs both the vendor's own error code and
             a full usage window with a reset still to come. The words of a
             message never count towards it, and anything not proven is failed,
             which leaves the seat as it was. Each case has a recording from the
             real CLIs, and a CLI that is not at the recorded version is not
             dispatched.
Reasoning:   An agent can print any text, so under (a) a packet about rate limits
             could switch off a paid seat. A wrong failed costs one review. A
             wrong quota idles a seat for up to a week without anyone being told.

### GAL-D49: The next seat carries on from a checkpoint
Date:        2026-12-23
Decider:     Operator (SEATROT, frozen at SG0)
Origin:      SEATROT, frozen at SG0. A seat can run out in the middle of a
             packet, with some work committed and some not.
Question:    What happens to unfinished work at exhaustion?
Options:     (a) Start the packet again on the next seat.
             (b) Commit the unfinished files to the packet branch.
             (c) Save them as a local checkpoint commit, and let the next seat
                 carry on in the same place.
Disposition: (c). The checkpoint sits at refs/gal/checkpoint/<packet>/<run> in the
             packet's work volume, on top of the branch tip, and changes neither
             the branch nor the files. A bundle of it is kept as a file in this
             repository's git directory, so a lost volume can be made again. It
             is never pushed or merged. The next seat gets the same volume, the
             same setting and a prompt that says why the last run stopped.
             attempt does not rise. A packet may use six runs, then it parks.
Reasoning:   (a) pays twice for the same work. Under (b), scratch files and
             half-written code would reach main. The continuation uses no vendor's
             own session resume, so any seat can follow any other.

### GAL-D50: A cooling seat comes back by a time in the cursor and a probe
Date:        2026-12-23
Decider:     Operator (SEATROT, frozen at SG0)
Origin:      SEATROT, frozen at SG0. When every seat is used up, something has to
             notice the first reset without running the supervisor every hour.
Question:    How does a cooling seat come back?
Options:     (a) A process that sleeps until the reset.
             (b) A time in the cursor, read by the gatekeeper, then a probe.
Disposition: (b). A new state, seat-wait, means work exists and no job runs. The
             cursor's wake_at holds the earliest reset. The gatekeeper fires when
             that time has passed or cannot be read, after its job_id check and
             before it may skip a blocked queue. A passed time makes a seat
             eligible, not ready: the vendor is asked first. This amends GAL-D34,
             which let the gatekeeper read only job_id and queued, and adds a
             state to the table of GAL-D40.
Reasoning:   A sleeping process dies on a reboot and nothing notices. A field in
             the cursor survives, and an hourly check brings a seat back within
             about an hour of its reset. A vendor can move a reset, so the time
             is a hint and the probe is the answer.

### GAL-D51: Work is reviewed by a different vendor, and the gate checks it
Date:        2026-12-23
Decider:     Operator (SEATROT, frozen at SG0)
Origin:      SEATROT, frozen at SG0. With several vendors writing code, a review
             that no script checks could be skipped or written by the author's
             own vendor, and nothing would show it.
Question:    Who may review an agent's work?
Options:     (a) Anyone, and the review is advice.
             (b) A different vendor, as a blocking gate step.
Disposition: (b). The review is a record of findings on one tip, and the gate's
             built-in step cross-vendor-review reads it. The step fails when a
             vendor that wrote part of the packet has no review by another
             vendor, when a review names another tip, and when a blocking finding
             is open or parked. The supervisor gives every finding a disposition
             but cannot reject a blocking one about an invariant. In a gate that
             is not the supervisor's gate on a packet the step does not apply, and
             the receipt names that condition and the skip (GAL-D20). Under
             amendment A2 the supervisor reviews all packet work, since it writes
             none.
Reasoning:   Advice is skipped when time or seats are short, which is when
             mistakes are likely. One vendor's models may share blind spots, so a
             second run of the same vendor is weaker evidence than another
             vendor's first.

### GAL-D52: Two seats of one vendor need the operator's recorded decision
Date:        2026-12-23
Decider:     Operator (SEATROT, frozen at SG0)
Origin:      SEATROT, frozen at SG0. Vendor terms forbid getting around limits
             or sharing an entitlement, and do not all say whether one person
             may take turns between two paid seats of their own.
Question:    When may a pool hold two seats of one vendor?
Options:     (a) Whenever the operator adds one; the risk goes unsaid.
             (b) When the target's operator records that the seats are their own
                 and the vendor permits this use.
Disposition: (b). The seat's terms_decision in seats.json names an entry in the
             target's own ledger, decided by the operator, which states that
             each seat is the operator's own and that the vendor permits this
             use, with any condition the vendor set. Selection passes over the
             further seat while that entry is missing. A vendor's first seat
             needs no entry. An entry of this kit never counts as that decision.
Reasoning:   The kit is public, and whoever adopts it would otherwise take on
             an account risk without knowing. Only the operator can ask the
             vendor, and the answer can differ between plans, so it belongs in
             the target and not here.

### GAL-D53: One locked-down container holds every coding agent
Date:        2026-12-24
Decider:     Operator (SEATROT amendment A1)
Origin:      SEATROT check S01-3 failed. Under the service account, both Codex
             Windows sandbox modes that need no administrator failed, and Claude
             Code had no working sandbox on native Windows. A command started by
             the execution substrate could write outside every root it serves.
Question:    What contains a coding agent?
Options:     (a) Each vendor's own sandbox.
             (b) A Linux subsystem on the same machine.
             (c) One locked-down container, the same for every vendor.
Disposition: (c). One image, pinned by digest, serves every seat. The container
             has a read-only root, no capabilities, a non-root user and fixed
             limits. Its network reaches named vendor hosts through a proxy and
             nothing else. The agent works on a volume that holds one packet's
             clone and never writes to a folder of this machine. Commits return
             as a git bundle that must descend from the dispatch tip before the
             packet branch moves. The gate runs agent-written code in the same
             kind of container, with no network and no seat home.
Reasoning:   The boundary no longer depends on which vendor is running, so a new
             vendor inherits it. It was proven with the real CLIs, not read from
             their documentation. Its costs are stated: a project that builds
             only on Windows cannot use a seat, and a seat's own login is
             readable by the agent that runs under it, so the proxy limits where
             it could go. Entries 46 to 52 are reserved by the SEATROT spec and
             land with the items that make them operative.

### GAL-D54: A tick refuses to run from a checkout that differs from main
Date:        2026-12-25
Decider:     Supervisor session, under the operator's rule that a kit change
             merges once every test passes
Origin:      Arming the pilot. A tick opens the protocol and runs the seat
             scripts from the repository's own checkout, which may not be on the
             integration branch. After the arming merge that checkout still
             lacked the files, and after a later change to them it would have
             gone on using the old ones with nothing to show it.
Question:    How does a tick know that the files it runs are the merged ones?
Options:     (a) Tell the operator to update the checkout, and trust it.
             (b) Let the tick update the checkout itself.
             (c) Compare those files with main before the mutex, and refuse on a
                 difference.
Disposition: (c). prompt-pin -Verify, which every tick already runs first, also
             compares the protocol, the seat scripts and the container files on
             disk with main. A missing or different file refuses the tick with
             the file named. Only the operator updates the checkout.
Reasoning:   (a) is the unchecked manual step that GAL-D45 removed for the
             prompt. (b) would have an unattended run change a checkout that
             may hold the operator's work. Its limit is stated: a checkout
             whose prompt-pin.ps1 predates this entry does not make the
             comparison, so the install reads it back once.

### GAL-D55: The seat scoreboard is computed, checked and never obeyed
Date:        2026-12-25
Decider:     Operator (SEATROT, frozen at SG0), with the counting rules set by
             the supervisor session that built it
Origin:      SEATROT requirements SEAT-080 to SEAT-084 and SEAT-114.
Question:    How does the operator learn which seat and setting suits the work,
             without the figure misleading them or steering the loop?
Options:     (a) Let the supervisor score each packet as it reviews it.
             (b) Count merged packets from the receipts on main.
             (c) Count every packet the loop is done with, from the supervisor
                 receipts and reviews on main and on branches that never merged.
Disposition: (c). A packet is accepted on first review when it merged, its first
             supervisor gate passed and no agent ran on it afterwards. It stays
             under the setting its first review judged. When more than one seat
             ran on it, it counts under mixed only. A rate needs
             SCOREBOARD_MIN_PACKETS packets, 10 by default; below that the page
             says there is not enough data. Receipts and reviews that an agent
             committed are ignored. The validator computes the whole scoreboard
             again and refuses to publish any difference. No step of the loop
             reads it, so it cannot change the seat order.
Reasoning:   (a) has a model write a number, which GAL-D30 forbids. (b) hides
             every failure, because a rejected packet never reaches main. A
             rejected packet goes back at the hard setting, so counting it there
             would leave the normal setting with only its successes. Its limit
             is stated: a packet parked before any supervisor gate leaves no
             receipt that names its runs. One that was delivered is listed as
             not counted; one that never was does not appear.

### GAL-D56: The harness hardening set lands as one gated change

Date:        2026-12-26
Decider:     Operator, by freezing GALHARN revision 3, whose work item H01
             orders these fixes (decision card, 2026-12-26).
Origin:      The GALHARN harness spec's weak points F1 to F11, N1 and N2, each
             reproduced or confirmed in code by two independent reviews.
Question:    How do the thirteen verified weak points get fixed without the
             fixes themselves escaping the kit's own discipline?
Options:     (a) Patch each site quietly as ordinary maintenance.
             (b) One work item, failing test first for every fix, red-run
                 output stored, the case catalog wired into kit-check, and the
                 classifier change recorded as a dated spec amendment.
Disposition: (b). The mutex becomes scripts/tick-lock.ps1, whose every
             acquisition is a fresh commit (F1). The gate seals the ledger and
             the scripts from agent commits (N2, F2), binds the whole receipts
             directory (N1, F3), compares cherry-pick patches (F8), refuses
             duplicate JSON keys (F11), runs each step in a child process with
             the native error preference on (F6), compares receipt-dir prefixes
             ordinally (F10), and prints the sha256 of the receipt it wrote,
             which the container driver and the protocol verify, with the exit
             code as the verdict of record (F5). The classifier takes window
             evidence at 95 percent or more, from the reading or the stored
             usage, treats Gemini RESOURCE_EXHAUSTED as quota, and caps every
             cooldown at eight days (F4, SEAT-ROTATION.md amendment A3). The
             status plane drops gate receipts added by agent authors (F3). The
             container driver screens returned bundles for paths no Windows
             checkout can hold (F7), and host git around packets runs with
             hooks disabled (F9). HARNESS-CASES.md lists all 314 case ids and
             kit-check rule 13 keeps every tested id wired to tests/.
Reasoning:   (a) would fix the code and lose the evidence. The harness exists
             to make the kit's claims checkable, so its own fixes must arrive
             with the red run that proves each weakness was real and the green
             run that proves it is gone, and a catalog the kit itself refuses
             to let rot.

---

## Adopting this ledger

Copy this file to `docs/DECISIONS.md` in the target repository. Keep the format
section verbatim. Keep the foundational entries as they are, so the target's own
ledger can cite `GAL-D04` rather than restating it. Begin the target's own numbering
at one, as `D` followed by two digits, below a heading for the project, and reference GAL ids where a project
decision applies one.

A project may amend a foundational decision with its own dated entry that cites the
GAL id and states the amendment. It may not edit the GAL entry. If a substrate
makes a foundational decision impossible to honour, that is recorded as a known
weakness with its cost, the way `FAILURE-LOG.md` records the reference's, and is
not quietly dropped.
