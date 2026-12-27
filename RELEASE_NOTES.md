# Battery Monitor 1.4.0

A native macOS app that reads **Android phone battery health over ADB**, stores a local
history, projects battery wear, and exports a customer-ready PDF report — useful when the
phone's own battery-health screen is region-locked (e.g. Galaxy S25).

## What's new in 1.4.0
- **Fixed: battery health was overstated on Xiaomi / Redmi / Poco.** The app used the fuel
  gauge's *learned* capacity, which rates the whole cell, not what the phone delivers. Health
  now comes from the usable capacity (charge counter ÷ charge level). On our Poco F3 the reading
  went from 90% to 75%; AccuBattery measures 76% on the same phone.
- **Both numbers are shown.** The cell rating stays next to the usable capacity. When it is
  higher by 5 points or more, the app and the PDF report explain the gap. In that case part of
  the loss is not battery wear, and a new battery may not bring it back.
- **History is corrected.** Older Xiaomi readings are recalculated from the charge counter stored
  with them, so the chart shows no false drop after the update. Older readings taken below 50%
  lose their health figure.
- **No reading beats a wrong one.** Below 50% the app uses the last full charge. If the phone has
  no trustworthy value for it, the app asks you to charge above 50% and capture again.
- **Design capacity set in Settings now applies to every reading**, old and new.
- **Importing your own export no longer duplicates the history.**
- A battery already under the threshold now says so, without a made-up future date or cycles left.
- The PDF report no longer loses its last lines when the page is full.
- The app now runs on Intel Macs too, not only on Apple Silicon.
- Other Android phones without a readable `charge_full` use the same method. This path has not
  been tested on real hardware yet. Samsung readings are unchanged.
- Exports with readings taken the new way cannot be imported into 1.3.0 or older.

Please re-issue any Xiaomi / Redmi / Poco report made with an earlier version.

## What was new in 1.3.0
- **Charge cycles, and how many are left.** Samsung phones now report a real cycle count
  over ADB — read from One UI's own accumulated-discharge counter, the same number the
  (region-locked) Battery Information screen shows. The app projects how many cycles the
  battery has left before it reaches the end-of-life threshold, with a usage rate
  (cycles/day) and the calendar date that implies.
- **Manual cycle entry** for phones that never expose a count over ADB (Xiaomi / Poco /
  Redmi and most non-Samsung Android): dial `*#*#6485#*#*` on the phone and enter MB_07 in
  Settings. Device-reported counts always win over a manual figure.
- **Replaced batteries**: "First use date" is now "Battery in service since" — set it to
  the date a replacement battery was fitted and both projections follow the new cell.
- The customer report now prints cycles used, cycles left, and the typical rating.

## What was new in 1.2.0
- **Health-source provenance** — every reading now records *how* health was measured
  (Samsung ASOC · sysfs `charge_full` · batterystats learned capacity), so history stays
  interpretable across devices and app versions. Recorded in the local store and in
  JSON exports; older exports still import cleanly.
- **Method-aware health label** — the "Health (ASOC)" label is now driven by the sample's
  recorded source, not guessed from the manufacturer.
- **Import fixes** — export/import now uses a single, fully tested merge path
  (duplicate samples deduped by device + timestamp).
- Internal: probe parsers share one set of unit conversions; release script gained an
  opt-in Developer ID + notarization path.

## Highlights
- **Live readout** — charge level, health % (Samsung ASOC), estimated mAh vs. design, BSOH, temperature, voltage.
- **Battery health first** — wear / health / capacity shown up front; volatile live values are a clearly
  timestamped snapshot that dims when the phone is unplugged.
- **Wear projection** — estimates the date the battery reaches an end-of-life threshold; refines as more
  readings accumulate.
- **History** — every reading stored locally (SwiftData) with charts.
- **Guided connection** — step-by-step assistant + a banner that surfaces the "tap Allow on your phone" prompt.
- **Customer PDF report** — one-page health report with verdict, figures, projection, chart and shop branding.
- **Export / import** — portable, versioned JSON.

## Supported devices (no root)
- **Samsung (One UI)** — ASOC %, BSOH, first-use & cell dates via `dumpsys battery`. Verified on Galaxy S25 (SM-S931B).
- **Xiaomi / Redmi / Poco (MIUI/HyperOS)** — usable capacity (charge counter ÷ level) ÷ design. Verified on Poco F3 (M2012K11AG).
- **Any other Android** — sysfs `charge_full`, else usable capacity, else (no charge counter) learned capacity.

## Install
1. Requires macOS 14+ and `adb` (`brew install android-platform-tools`).
2. Download `BatteryMonitor-1.4.0.dmg`, open it, drag **Battery Monitor** to Applications.

> **This build is not signed with an Apple Developer ID.** macOS blocks the first launch of a downloaded copy. Either run
> `xattr -dr com.apple.quarantine /Applications/BatteryMonitor.app` in Terminal, or try to open
> the app once, then go to **System Settings → Privacy & Security** and press **Open Anyway**
> (on macOS 14, right-click → **Open** also works).

## Enable USB debugging on the phone
About phone → Software information → tap **Build number** ×7 → Developer options → **USB debugging** →
connect, set USB mode to **File transfer**, tap **Allow** on the phone. The in-app assistant walks you through it.
