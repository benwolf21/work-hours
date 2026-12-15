# Work Hours

Work Hours keeps track of shifts and estimates pay. If you work two jobs, you can give each one its own hourly rate.

The version you can run here is for Mac. The [iPhone screenshots](docs/source-snapshot.md) show the larger project it came from.

## Try the recovery in one minute

[Open the example](https://benwolf21.github.io/shifts/) · [Essayer en français](https://benwolf21.github.io/shifts/#fr)

Imagine you worked four hours at a café and two at a market. At $20 an hour, the café shift comes to $80. The market’s rate was saved as `1,000`, so the app asks you to check it. Showing $80 as your total would leave out the entire market shift.

In the example, the manager confirms **$25.50 an hour**. Replace `1,000` with `25.50` or `25,50` and check the rate. The two hours at the market add $51. You should now see **$131 for six hours**.

![Work Hours on Mac after the correction. Both shifts are still there and the estimate is $131.](docs/repaired.png)

I wanted to make sure fixing the rate couldn’t change anyone’s hours. The test checks that both saved shifts stay exactly the same.

<details>
<summary>Run the Mac app</summary>

Use macOS 13 or later and Swift 5.9 or newer. From the repository folder, start with the sample shifts.

```sh
swift run WorkHours --demo
```

![The practice window before the correction. Market needs a rate and Café still shows $80.](docs/practice.png)

Choose Market, enter `25.50` and click **Save rate only**. **Restart practice** brings back the original example. Practice changes disappear when you quit.

The browser exercise checks for the rate in this story. The Mac app accepts other valid rates. Confirm the amount against your records.

### Run the standalone Mac app

```sh
swift run WorkHours
```

This mode saves your shifts locally. A rate change applies to **all shifts for that job**, including earlier ones. Estimates use straight time before deductions and exclude overtime premiums.

</details>

<details>
<summary>Testing and troubleshooting</summary>

[![Build and test](https://github.com/benwolf21/work-hours/actions/workflows/swift.yml/badge.svg)](https://github.com/benwolf21/work-hours/actions/workflows/swift.yml)

Run `swift test` for the full suite or `swift test --filter PracticeLedger` for the two-job example. The [test code](Wolf%20Harvest/Life,%20Tools%20and%20World%20Pages/Tests/WorkPageJobsTests.swift) uses temporary settings.

The [troubleshooting guide](docs/troubleshooting.md) covers missing rates, interrupted edits and restoring saved shifts. The [browser comparison](https://github.com/benwolf21/benwolf21.github.io/blob/main/qa/rates.mjs) checks copied rates against the Mac app’s rules.

Codex helped with packaging, the Mac interface and validation.

</details>
