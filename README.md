<p align="center">
  <img src="docs/hero.png" alt="Work Hours: three iPhone screens showing pay insights, a live shift earning $58.57, and the overview of a coffee-shop job" width="100%">
</p>

<p align="center">
  <b>An hourly worker's best friend.</b><br>
  Photograph the posted schedule, walk in the door, and always know what you have earned.
</p>

<p align="center">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white">
  <img alt="iOS and macOS" src="https://img.shields.io/badge/iOS%20%2B%20macOS-one%20codebase-111?logo=apple&logoColor=white">
  <img alt="On-device" src="https://img.shields.io/badge/schedule%20reading-on%20device-30D158">

</p>

## Run the standalone Mac app

[![Build and test](https://github.com/benwolf21/work-hours/actions/workflows/swift.yml/badge.svg)](https://github.com/benwolf21/work-hours/actions/workflows/swift.yml)

On macOS 13 or later with Swift 5.9 or newer, run these commands from the repository root.

```sh
swift test
swift run WorkHours
```

Try a four-hour shift at $20 for Job 1 and a two-hour shift at $25 for Job 2. The ledger should show $130 before deductions. It stores shifts locally in a dedicated preferences suite. Updating a job’s rate recalculates all of its entries. This sample uses straight-time estimates only.

### Check a rate before adding a shift

The standalone Mac ledger previews the new shift before you save it. Adding a shift changes the rate for every shift at the selected job, so the difference between a decimal and a thousands separator matters.

| Enter for a four-hour shift | Expected result |
| --- | --- |
| `20.50` or `20,50` | $82.00 before taxes |
| `1,000` or `1.000` | Add shift stays disabled. Enter `1000` for one thousand dollars. |
| `0x20`, `1e3` or `1e308` | A correction hint appears and the rate cannot be saved. |

The previous parser read `1,000` as one dollar. New entries accept positive dollar rates with up to two decimal places. The same validation applies when reopening the ledger.

### Why did the total disappear?

If a saved hourly rate is missing or ambiguous, the affected shifts show **Check rate**. Other jobs still show their individual estimates. The combined total stays hidden until every job with shifts has a valid rate.

Select the affected job, verify its hourly rate against your records and choose **Save rate only**. This updates the estimate for every shift at that job without adding a shift. If the saved rate or ledger changed in the meantime, reload and review the latest values first.

Run `swift test --filter StandaloneRate` to reproduce the recovery in isolated test storage. The two-job example keeps four hours at $20 intact, replaces an ambiguous rate for two hours with $25.50 and verifies a $131 estimate. The test also compares the saved shift data byte for byte.

**If a shift points to a missing job** · A partial restore can leave a shift and an old rate for Job 2 even though only Job 1 appears in the picker. Previously, two hours at that leftover $25 rate still showed $50. The standalone ledger now pauses editing and withholds that estimate. Keep a copy of the original data. Check the job list and shifts against the same backup before restoring them, then reload and verify the rate. A legacy shift without a job ID still belongs to Job 1.

Run `swift test --filter JobReference` to simulate the mismatch in temporary test storage. Restoring the matching job list brings back the $50 estimate without rewriting the shift.

**If the saved job list is invalid** · Keep the original settings and shift records together. A repeated or blank job identifier can make the picker ambiguous. If the job list is missing and shifts refer to a second job, the app pauses instead of creating a replacement job. Restore a matching copy of the settings, select **Reload saved shifts**, then check each job’s name, hours and rate. Run `swift test --filter JobDirectory` to reproduce these cases in isolated storage.

**If editing pauses** · Reload to check the saved shifts again. A duplicate identifier can make two rows respond to the same removal, even across jobs. An invalid duration can prevent a total from being calculated. The standalone app preserves the saved bytes and reports the problem. Two shifts with the same date and duration remain valid when their identifiers differ. If the warning persists, keep the original and check a known good copy before restoring it. Reload does not repair records.

**Si la saisie est suspendue** · Cliquez sur « Reload saved shifts » pour relire les données. Deux services peuvent avoir la même date et la même durée, mais chacun doit avoir son propre identifiant. Si deux services partagent un identifiant ou si une durée est invalide, l’application conserve les données et signale le problème. Si le message persiste, gardez l’original et vérifiez votre copie de sauvegarde avant de la restaurer. Le rechargement ne répare pas les données.

The [standalone ledger](Standalone) shares the original job and shift models. The tests cover migration, persistence, job separation, gross pay and recovery. If saved shifts change outside the app or cannot be read, editing pauses so a new entry cannot replace those records. Reload after restoring a readable copy. Codex assisted with packaging, the new Mac interface and validation. The screenshots and the features below describe the full Wolf Harvest edition. Schedule scanning, automatic clock-in, payroll OCR and the iPhone interface still depend on the parent app.

---

## Why this exists

If you work by the hour, the numbers that matter most are scattered everywhere. The schedule is a sheet of paper taped to a wall. Your hours live in a clock-in system you can't see. Your pay shows up two weeks later as a stub full of deductions, and the hourly rate on your offer letter is not what lands in your account.

**Work Hours puts all of it in one place and keeps it honest.** It reads the schedule from a photo, starts your shift when you actually arrive, shows your pay growing to the cent while you work, and estimates your take-home pay from your last real pay stub. Most of it happens on its own, so you don't have to remember to do it.

<br>

<img src="docs/1-schedule-import.png" alt="A photo of a paper schedule turns into a checklist of shifts grouped by day, with Alex's shifts ticked" width="100%">

### 📸 Snap the schedule

The schedule reader runs Apple's Vision text recognition on your phone. It doesn't just read lines from top to bottom. It finds the day headers, sorts each line under its day, and understands the shorthand managers actually write: `Alex- 7:00 to 3:30`, `Priya- 2:00 to Close`.

- **You confirm, it never guesses silently.** Every readable line is listed. You tick the ones that are yours, and anything uncertain (like a time with no AM or PM printed) is marked *low confidence* with the reason.
- **"to Close"** uses the closing time you set for your workplace.
- **Overnight shifts** (10:00 PM to 6:00 AM) roll into the next day correctly.
- **Name matching is careful.** A name and its nickname (Sam and Samantha) count as the same person, unless the same schedule lists both as two different people.
- Works with a camera photo, a picture from your library, or a PDF. The original is kept next to the shifts it created, so you can always check.

<br>

<img src="docs/2-live-shift.png" alt="A live shift showing $58.57 earned, time worked and time left, next to a clock-out summary with confetti" width="100%">

### ⏱️ Live Shift

Clock in and the shift comes alive: **money earned so far**, time worked, time left, and a progress bar to the end of the shift, refreshed 30 times a second.

- **Break rules built in.** Under 2 hours: no break. 2 to 5 hours: a 15-minute paid break. Over 5 hours: a 30-minute unpaid break, and *Start Break* pauses paid time.
- **Reminders that help.** Before the shift starts, as it ends, if you're still on break, and if you forgot to clock out.
- **A real ending.** Clocking out shows net and gross pay, exact time worked, when you left compared with the schedule, and what you unlocked.
- Fix anything afterwards: start, end, breaks, notes.

<br>

<img src="docs/3-automatic-clock-in.png" alt="Automatic clock in: a diagram showing it needs both being at the workplace and a scheduled shift, next to the phone showing Automatic Clock In is set up" width="100%">

### 📍 Automatic clock-in, done safely

Pick your workplace by typing its name or address. From then on the app watches for two things, and **both have to be true**:

1. you are at the workplace (a Core Location geofence), and
2. a shift on your schedule is starting.

Location alone never clocks you in, so stopping by on your day off does nothing. The schedule alone never clocks you in either, so you aren't paid for a shift you didn't show up to.

| Situation | What it does |
| --- | --- |
| You arrive up to 2 hours before a scheduled shift | Clocks you in, once per shift |
| You walk out to your car for a minute | Waits a 13-minute grace period before doing anything |
| You leave for good | Clocks you out, but only if *it* clocked you in. A shift you started yourself is yours to end |
| The phone missed the arrival (low battery, background limits) | Catches up from saved timestamps and takes one GPS reading as a backup |

A Live Activity also counts down to your next shift, and a Maps travel estimate with a 10-minute buffer tells you when to leave.

<br>

<img src="docs/4-paycheck-truth.png" alt="Insights: sticker hourly $19.25 versus real hourly $18.43, next paycheck forecast, last 8 weeks of hours" width="100%">

### 💵 Paycheck truth

Photograph one pay stub and the app reads the gross, the taxes and the net, and learns **your take-home rate** (net pay divided by gross). From then on the take-home figures on screen are estimates based on that stub. Taxes and deductions can change from one paycheck to the next, so they are close, not exact. Before you add a stub, the app assumes 83.2%.

- **Sticker hourly vs. real hourly.** $19.25 on paper might be $18.43 after taxes. Now you know.
- **Next paycheck forecast.** The payday, the hours worked so far in the period, the hours still scheduled, and the net amount, before the money arrives.
- **"What if I pick up extra shifts?"** Tap + and watch the forecast change.
- **Stub check.** Compares the hours you were paid for with the hours you logged, so a short paycheck gets noticed.
- **Projected month-end net**, your last 8 weeks of hours, and the shape of your real week over the last 90 days.
- Pay periods are worked out from your actual stubs, so they match payroll rather than a calendar guess.

<br>

<img src="docs/5-every-shift.png" alt="Saved shifts as colorful tiles with hours and pay, and a second job's overview" width="100%">

### 🗂️ Every shift, every job

- **Up to three jobs**, each with its own rate, shifts, settings and pay periods, side by side.
- Every shift is a tile with hours, net and gross. **Search, sort and filter**, and the totals at the top follow your filter.
- **CSV export** of every shift, and **CSV import that skips duplicates**, so restoring an old export twice never doubles your hours.
- Upgrading is safe: old data is backed up as JSON before it moves to the new format.
- First run is a three-step setup: a schedule photo, a pay stub, done.

---

## How it's built

```mermaid
flowchart LR
    A[📸 Schedule photo or PDF] -->|Vision text recognition| B[Lines grouped by day]
    B --> C[You tick your shifts]
    C --> D[(Scheduled shifts)]
    E[📍 Arrive at work] --> F{Shift on the schedule?}
    D --> F
    F -->|yes| G[⏱️ Live Shift]
    F -->|no| H[Nothing happens]
    G -->|clock out| I[(Logged shifts)]
    J[🧾 Pay stub photo] -->|Vision text recognition| K[Real net rate and pay period]
    I --> L[💵 Insights and paycheck forecast]
    K --> L
```

| Piece | Apple framework | Where |
| --- | --- | --- |
| Reading schedules and pay stubs | Vision (`VNRecognizeTextRequest`), PDFKit | `Core/Imports/PayrollOCR.swift`, `Core/WorkImport/` |
| Arrival and departure | Core Location region monitoring | `Features/WorkShift/AutomaticClockInEngine.swift` |
| Picking the workplace, commute time | MapKit (`MKLocalSearchCompleter`, `MKDirections`) | `WorkLocationSetupView.swift`, `CommuteETAEngine.swift` |
| Lock Screen countdown | ActivityKit, WidgetKit | `NextShiftCountdownManager.swift`, `Core/UI/LiveActivityAttributes.swift` |
| Reminders | UserNotifications | `WorkHoursPanel+LiveShiftLogic.swift` |
| Insights and forecast | SwiftUI | `WorkInsightsSheet.swift`, `Features/Money/PaycheckPanel.swift` |
| Shifts, jobs, CSV | Codable and `UserDefaults` | `WorkShiftStore.swift`, `WorkPageJobs.swift`, `WorkShiftCSVImporter.swift` |

Snapshot paths are under `Wolf Harvest/Life, Tools and World Pages/Sources/`. About 14,000 lines of Swift in 31 files, plus tests for the jobs.

The main screen is one SwiftUI panel split into extensions (live shift, shift form, shift list, overview, paycheck, onboarding). The same code runs on the iPhone and on the Mac.

## Part of Wolf Harvest

Work Hours is the Work page of **Wolf Harvest**, my own music app for macOS and its iPhone twin. I built it for myself, for the hours I work outside music. The full page is a source snapshot. The smaller Mac ledger builds independently. The shared WorkPageJobs.swift and WorkHourEntry.swift files live in Standalone/Model.

The screenshots use made-up data: a coffee shop, a made-up schedule and made-up pay.
