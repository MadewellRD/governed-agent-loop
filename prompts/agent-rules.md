# {{PROJECT_NAME}}: rules for every agent

This is the one rules file for this repository. Every coding agent reads it, and
`CLAUDE.md` only points here, so the supervisor reads the same text. It changes
only in an attended session, on a branch that merges under the gate (GAL-D13).

Your packet is your task. If this file and the packet disagree, stop and say so in
your report.

## Hard invariants

These hold in every change. Never work around one, not even to make a test pass.

{{PRODUCT_INVARIANTS}}

## Working on a packet

- Read the whole packet first. Change only the paths it lists.
- Commit every step that leaves the tests green. Uncommitted work does not exist.
- Run commands in the foreground, one at a time.
- Never run `git checkout`, `restore`, `reset`, `clean`, `stash` or `push`. To undo
  your own edit, edit the file again.
- Do not start other agents, and do not search the web.
- The gate is `{{SP:2:GATE_CMD}}`. Run it before you report. Never edit a gate, a
  test or a check so that it passes.
- Write your receipt in `{{SP:3:RECEIPTS_DIR}}` and nowhere else. Leave
  `{{SP:1:LOOP_HOME}}` alone, because the supervisor owns it.
- Leave no stub, no placeholder and no TODO. Finish the work, or name the gap and the
  reason in your report.
- If you cannot finish inside the packet's scope, write the halted receipt the packet
  describes, commit it and stop. Do not end with a question.
- Never write a password, a token or an account name into a file, a commit or a
  report.

## About this project

Add what an agent cannot see from the code: the layout, the naming rules, how to run
one test. Keep this file under 24,000 bytes, because one of the agent CLIs reads no
further.
