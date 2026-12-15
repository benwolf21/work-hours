# Work Hours · Mac shift ledger

[![Build and test](https://github.com/benwolf21/work-hours/actions/workflows/swift.yml/badge.svg)](https://github.com/benwolf21/work-hours/actions/workflows/swift.yml)

A worker logs six hours across two jobs. Only four hours have a clear pay rate. Showing $80 as the total would leave two hours unpaid on paper. Work Hours keeps both shifts visible and waits for a confirmed rate before showing the total.

## Try the recovery in one minute

**[Try it in your browser](https://benwolf21.github.io/shifts/)** · [Essayer en français](https://benwolf21.github.io/shifts/#fr)

In this practice example, enter the manager’s confirmed rate of `25.50` and check that the total becomes $131. You should still see exactly two shifts. Try `25.49` to see why the example asks you to check again.

### Repeat the check on a Mac

The browser exercise checks your answer against the fictional manager’s rate. The Mac app accepts other valid rates, so you need to verify the amount yourself. On macOS 13 or later with Swift 5.9 or newer, run from the repository root.

```sh
swift run WorkHours --demo
```

![The Mac practice ledger marks Market for rate review while keeping the four-hour Café shift visible at $80](docs/practice.png)

1. **Reproduce.** Market has two hours and a saved rate of `1,000`. The amount is ambiguous. Café still shows four hours at $20 for $80.
2. **Repair.** The fictional manager confirms $25.50. Replace the Market rate with `25.50` or `25,50` and choose **Save rate only**. Adding another shift would duplicate the work.
3. **Verify.** Look for two original shifts, $51 for Market and $80 for Café. The total should be $131 before taxes. **Restart practice** restores the original problem.

The [practice ledger](Standalone/PracticeLedger.swift) keeps its settings in memory. Quitting discards changes. Run `swift test --filter PracticeLedger` to verify that repairing a rate leaves the shift bytes intact and starting over leaves separate saved settings untouched.

<details>
<summary>See the repaired ledger</summary>

![Both original shifts remain after the rate repair and the estimated total is $131](docs/repaired.png)

</details>

## Run the standalone Mac app

```sh
swift test
swift run WorkHours
```

Without `--demo`, the app saves shifts in a dedicated local preferences suite. Updating a job’s rate recalculates all its entries. The estimate uses straight time without overtime or deductions. Schedule scanning, automatic clock-in, payroll OCR and the iPhone interface require the [parent app source snapshot](docs/source-snapshot.md).

### Check a rate before adding a shift

The standalone Mac ledger previews the new shift before you save it. Adding a shift changes the rate for every shift at the selected job, so the difference between a decimal and a thousands separator matters.

| Enter for a four-hour shift | Expected result |
| --- | --- |
| `20.50` or `20,50` | $82.00 before taxes |
| `1,000` or `1.000` | Add shift stays disabled. Enter `1000` for one thousand dollars. |
| `0x20`, `1e3` or `1e308` | A correction hint appears and the rate cannot be saved. |

The previous parser read `1,000` as one dollar. New entries accept positive dollar rates with up to two decimal places. The same validation applies when reopening the ledger.

### Why did the total disappear?

A damaged preferences value can look like a valid rate. For example, the system can return a saved Boolean `true` as the text `1`. A four-hour shift then appears to earn $4. The ledger now requires a text rate. When the type is wrong, confirm the rate with the employer before using **Save rate only**. If the saved value changes during recovery, reload and review it again.

Run `swift test --filter StandaloneRateRejectsCoerced` to check the Boolean and numeric cases in temporary settings. The unaffected job keeps its estimate throughout.

If a saved hourly rate is missing or ambiguous, the affected shifts show **Check rate**. Other jobs still show their individual estimates. The combined total stays hidden until every job with shifts has a valid rate.

Select the affected job, verify its hourly rate against your records and choose **Save rate only**. This updates the estimate for every shift at that job without adding a shift. If the saved rate or ledger changed in the meantime, reload and review the latest values first.

Run `swift test --filter StandaloneRate` to reproduce the recovery in isolated test storage. The two-job example keeps four hours at $20 intact, replaces an ambiguous rate for two hours with $25.50 and verifies a $131 estimate. The test also compares the saved shift data byte for byte.

**If a shift points to a missing job** · A partial restore can leave a shift and an old rate for Job 2 even though only Job 1 appears in the picker. Previously, two hours at that leftover $25 rate still showed $50. The standalone ledger now pauses editing and withholds that estimate. Keep a copy of the original data. Check the job list and shifts against the same backup before restoring them, then reload and verify the rate. A legacy shift without a job ID still belongs to Job 1.

Run `swift test --filter JobReference` to simulate the mismatch in temporary test storage. Restoring the matching job list brings back the $50 estimate without rewriting the shift.

**If the saved job list is invalid** · Keep the original settings and shift records together. A repeated or blank job identifier can make the picker ambiguous. If the job list is missing and shifts refer to a second job, the app pauses instead of creating a replacement job. Restore a matching copy of the settings, select **Reload saved shifts**, then check each job’s name, hours and rate. Run `swift test --filter JobDirectory` to reproduce these cases in isolated storage.

**If editing pauses** · Reload to check the saved shifts again. A duplicate identifier can make two rows respond to the same removal, even across jobs. An invalid duration can prevent a total from being calculated. The standalone app preserves the saved bytes and reports the problem. Two shifts with the same date and duration remain valid when their identifiers differ. If the warning persists, keep the original and check a known good copy before restoring it. Reload does not repair records.

**Si la saisie est suspendue** · Cliquez sur « Reload saved shifts » pour relire les données. Deux services peuvent avoir la même date et la même durée, mais chacun doit avoir son propre identifiant. Si deux services partagent un identifiant ou si une durée est invalide, l’application conserve les données et signale le problème. Si le message persiste, gardez l’original et vérifiez votre copie de sauvegarde avant de la restaurer. Le rechargement ne répare pas les données.

The [standalone ledger](Standalone) shares the original job and shift models. The tests cover migration, persistence, job separation, gross pay and recovery. If saved shifts change outside the app or cannot be read, editing pauses so a new entry cannot replace those records. Reload after restoring a readable copy. Codex assisted with packaging, the new Mac interface and validation.
