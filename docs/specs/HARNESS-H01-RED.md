# H01 red-run evidence (GALHARN)

The H01 gate requires every F-case and N-case red before its fix and green
after, with the red-run output stored. These are the trimmed Pester transcripts
of the red runs, captured in the cloud build environment (pwsh 7.4.6,
Pester 5.9.1) on branch kit/harn-h01 before each fix landed. The matching green
runs are the ordinary suite: every file passes at the head of this branch.

F1 has no stored red transcript from this branch, because the fix is a new
script: the weakness lives in the protocol's bare update-ref commands, and both
independent reviews reproduced it with those commands verbatim (double steal
with both "winners", no reflog entry, crashed owner deleting the new owner's
lock). The reviews are linked from the GALHARN spec; tests LCK-001 to LCK-010
hold the behavior from now on.

## Gate family (GTE-010 to GTE-020; F3, F5, F6, F8, F10, F11, N1, N2)

11 failed, 2 positive controls passed, before the gate fixes:

```
Describing Gate hardening: steps that lie (F6)
  [-] GTE-010: a failing command followed by a passing one fails the step 691ms (662ms|29ms)
   Expected 1, because RESULT PASS  receipt=98f9b6fd8812  head=aa45aa939d14  binds_commit=true  blocking_failed=0  stable=True  preconditions_ok=True
  [-] GTE-011: a failing command piped into a passing one fails the step 373ms (372ms|1ms)
   Expected 1, because RESULT PASS  receipt=98f9b6fd8812  head=0a692002644e  binds_commit=true  blocking_failed=0  stable=True  preconditions_ok=True
  [-] GTE-012: a step holding exit 0 cannot end the gate; the later steps run and the receipt is written 244ms (243ms|2ms)
Describing Gate hardening: the receipt is bound to the run (F5)
  [-] GTE-013: the gate prints the sha256 of the exact receipt bytes it wrote 367ms (364ms|3ms)
   Expected regular expression 'RECEIPT sha256=([0-9a-f]{64}) file=98f9b6fd8812\.json' to match 'RESULT PASS  receipt=98f9b6fd8812  head=0a692002644e  binds_commit=true  blocking_failed=0  stable=True  preconditions_ok=True
Describing Gate hardening: lookalike receipt folders (F10)
  [-] GTE-014: an untracked file under a receipts-dir lookalike with an invisible character counts as dirty 407ms (406ms|2ms)
   Expected 1, because the prefix test must compare ordinally, not by culture, but got 0.
Describing Gate hardening: reviews with duplicate keys (F11)
  [-] GTE-015: a review whose findings key appears twice is refused, so a blocking finding cannot vanish 1.33s (1.33s|2ms)
   Expected $false, because ConvertFrom-Json keeps the last duplicate key, hiding the blocking finding, but got $true.
Describing Gate hardening: re-cut commits must carry the same change (F8)
  [-] GTE-016: a cherry-pick trailer naming an owned sha passes only when the patch is identical 1.24s (1.24s|3ms)
   Expected 1, but got 0.
  [+] GTE-016b (positive control): a true re-cut of an owned commit still passes 1.15s (1.15s|2ms)
Describing Gate hardening: what an agent may write (F3, N1, N2)
  [-] GTE-017: an agent commit that adds a stray file under the receipts directory is refused (N1) 1.19s (1.18s|3ms)
   Expected 1, but got 0.
  [-] GTE-018: an agent commit that touches the ledger is refused (N2) 634ms (633ms|1ms)
  [-] GTE-019: an agent commit that adds a supervisor-shaped receipt is refused (F3) 1.1s (1.1s|1ms)
   Expected 1, but got 0.
  [+] GTE-019b (positive control): an agent commit that adds its own agent receipt still passes 1.08s (1.08s|1ms)
  [-] GTE-020: a tree whose receipts directory holds an unlawful name fails the gate, whoever committed it (N1) 411ms (410ms|1ms)
   Expected 1, but got 0.
Tests Passed: 2, Failed: 11, Skipped: 0, Inconclusive: 0, NotRun: 55
```

## Classifier family (CLS-010 to CLS-016; F4)

6 failed, 1 negative control passed, before the seats fix:

```
Describing The classifier on misread quota shapes (harness F4, family CLS)
  [-] CLS-010: a window at 99.6 percent is quota, not billing, and cools to its reset 1.41s (1.36s|41ms)
   Expected strings to be the same, because a vendor refusal at 99.6 percent is a quota, not a payment problem, but they were different.
   Expected length: 5
   Expected: 'quota'
   But was:  'billing'
  [-] CLS-011: a full window with no reset time is quota, cooling for the fallback window 973ms (971ms|2ms)
   Expected strings to be the same, because {
   Expected length: 5
   Expected: 'quota'
   But was:  'billing'
  [-] CLS-012: a full window whose reset already passed is quota, cooling for the fallback window 1.06s (1.06s|2ms)
   Expected strings to be the same, because {
   Expected length: 5
   Expected: 'quota'
   But was:  'billing'
  [-] CLS-013: a reset far in the future cools only to the ceiling, never for years 1.07s (1.07s|1ms)
   Expected strings to be the same, but they were different.
   Expected: '2027-01-02T06:00:00Z'
   But was:  '2099-01-01T00:00:00Z'
  [-] CLS-014: an empty reading falls back to the stored usage before calling anything billing 1.04s (1.03s|1ms)
   Expected strings to be the same, because the stored usage shows a near-full window, so the refusal is quota, but they were different.
   Expected length: 5
   Expected: 'quota'
   But was:  'billing'
  [+] CLS-015 (negative control): no window evidence anywhere still reads as billing and disables 1.1s (1.1s|2ms)
  [-] CLS-016: a Gemini RESOURCE_EXHAUSTED with open windows cools for the fallback window instead of retrying (F4) 1.04s (1.04s|1ms)
   Expected strings to be the same, because RESOURCE_EXHAUSTED is the vendor saying quota, not a blip to retry, but they were different.
   Expected length: 5
   Expected: 'quota'
   But was:  'transient'
Tests Passed: 1, Failed: 6, Skipped: 0, Inconclusive: 0, NotRun: 114
```

## Status plane (STA-010, STA-011; F3)

```
Describing forged supervisor receipts on the status plane (harness F3, family STA)
  [-] STA-010: a supervisor receipt committed by an agent author is no merge (F3) 136ms (88ms|48ms)
   Expected 'PKT-001' to not be found in collection @('PKT-001', 'PKT-002'), because the receipt says supervisor but an agent committed it, but it was found.
  [-] STA-011: the forged closing receipt moves no plan unit 61ms (58ms|3ms)
   Expected strings to be the same, because only a supervisor-committed receipt may close a unit, but they were different.
   Expected length: 7
   Expected: 'planned'
   But was:  'done'
Tests Passed: 0, Failed: 2, Skipped: 0, Inconclusive: 0, NotRun: 45
```

## Container driver (CNT-001 to CNT-006, RTN-010; F2, F5, F7)

10 failed, 2 positive controls passed, before the seat-container fixes. The
F5 cases failed at collection, because the functions they extract did not
exist yet:

```
Describing The gate refuses a packet that rewrote the sealed scripts (harness F2, family CNT)
  [-] CNT-010: a packet that edits scripts/ is refused before any container starts (F2) 982ms (946ms|36ms)
   Expected 90, because seat-container: docker volume exited 1: failed to connect to the docker API at unix:///var/run/docker.sock; check if the path is correct and if the daemon is running: dial unix /var/run/docker.sock: connect: no such file or directory, but got 91.
  [+] CNT-011 (positive control): a packet that leaves scripts/ alone passes the seal check 664ms (661ms|3ms)
Describing The RECEIPT line a gate prints is verified against the copied receipt (harness F5, family CNT)
[-] Describe The RECEIPT line a gate prints is verified against the copied receipt (harness F5, family CNT) failed
  Expected 4, because the driver must define Get-Sha256Hex and Assert-ReceiptEcho (F5), but got 2.
Describing Hostile paths in a returned bundle (harness F7, family RTN)
  [-] RTN-010: a bundle holding a reserved device name is refused and the branch does not move (F7) 862ms (855ms|7ms)
   Expected 90, because seat-container: returned 1 commit(s); 'agent/PKT-001' is at 99a55509ca400c62d77dc079289baebc6a90d139, but got 0.
  [-] RTN-010: a bundle holding a reserved name in another case is refused and the branch does not move (F7) 835ms (833ms|2ms)
   Expected 90, because seat-container: returned 1 commit(s); 'agent/PKT-001' is at 0203966dd58ae9ce96fd89aaa4c52f6efd48941a, but got 0.
  [-] RTN-010: a bundle holding a forbidden character is refused and the branch does not move (F7) 831ms (829ms|1ms)
   Expected 90, because seat-container: returned 1 commit(s); 'agent/PKT-001' is at eb5f87f47623f582515be59d0eadcece9e730b79, but got 0.
  [-] RTN-010: a bundle holding a trailing dot is refused and the branch does not move (F7) 895ms (893ms|2ms)
   Expected 90, because seat-container: returned 1 commit(s); 'agent/PKT-001' is at d54266c18080d58fc04e25588be8ba015b5ec051, but got 0.
  [-] RTN-010: a bundle holding a case collision is refused and the branch does not move (F7) 851ms (850ms|1ms)
   Expected 90, because seat-container: returned 1 commit(s); 'agent/PKT-001' is at 3e1764c36f62bab714fe0dcd420935b36c88c41e, but got 0.
  [+] RTN-011 (positive control): plain names still import 872ms (870ms|1ms)
Tests Passed: 2, Failed: 10, Skipped: 0, Inconclusive: 0, NotRun: 65
```
