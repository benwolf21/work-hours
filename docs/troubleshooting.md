# Work Hours troubleshooting

[Back to Work Hours](../README.md)

If editing pauses, keep the original settings and shifts together. **Reload saved shifts** reads the records again. It does not repair them. Check a known good backup before restoring anything.

## The total is missing

Look for **Check rate**. Select that job, confirm the rate with your employer and choose **Save rate only**. The app recalculates every shift for that job. If the rate or shifts changed while you were editing, reload and check the latest values first.

The other job’s estimate stays visible. The app waits for a valid rate for every job with shifts before showing the combined estimate.

## Check a rate before adding a shift

Adding a shift also sets the rate for every shift at that job. Check the preview before saving.

| Enter for a four-hour shift | Expected result |
| --- | --- |
| `20.50` or `20,50` | $82.00 before taxes |
| `1,000` or `1.000` | Add shift stays disabled. Enter `1000` for one thousand dollars. |
| `0x20`, `1e3` or `1e308` | A correction hint appears and the rate cannot be saved. |

The previous parser read `1,000` as one dollar. New entries accept positive dollar rates with up to two decimal places. The same validation applies when reopening the ledger.

## The saved rate looks valid but the app asks for a correction

A damaged setting can look like a number. For example, the system can read a true/false setting as the text `1`. A four-hour shift could then appear to earn $4. Work Hours checks the original setting type and asks you to confirm the rate if it was stored incorrectly.

## A job is missing or appears twice

A partial restore can leave an old rate and two hours of shifts for Job 2 even though the picker shows only Job 1. Work Hours pauses editing instead of adding $50 at a leftover $25 rate. A shift saved before multiple jobs were supported still belongs to Job 1.

Check the list of jobs and shifts against the same backup. Each job needs a unique identifier. After restoring a matching copy, choose **Reload saved shifts** and check the names, hours and rates. The app will not invent a new job for a shift with a missing job reference.

## The app paused editing

Two shifts can have the same date and duration. Each needs a different identifier so removing one cannot remove both. The app also checks for unreadable records and invalid durations. It preserves the original records when a check fails.

### Si la saisie est suspendue

Cliquez sur **Reload saved shifts** pour relire les données. Deux services peuvent avoir la même date et la même durée, mais chacun doit avoir son propre identifiant. Si le message persiste, conservez les données d’origine et vérifiez la sauvegarde avant de la restaurer. Le rechargement ne répare pas les données.

## Reproduce a problem in temporary storage

From the repository folder, choose the test that matches the symptom.

| Check | Command |
| --- | --- |
| Correct the sample rate and restart practice | `swift test --filter PracticeLedger` |
| Reject a number or Boolean saved in place of text | `swift test --filter StandaloneRateRejectsCoerced` |
| Repair the rate without rewriting saved shifts | `swift test --filter StandaloneRate` |
| Restore a missing job and recover the $50 estimate | `swift test --filter JobReference` |
| Detect duplicate, missing or damaged job lists | `swift test --filter JobDirectory` |

The [practice window](../Standalone/PracticeLedger.swift) uses its own in-memory settings. See the [Mac source](../Standalone) for the rate and shift checks.
