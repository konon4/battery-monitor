# Battery Monitor

![platform: macOS 14+](https://img.shields.io/badge/platform-macOS%2014%2B-blue)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange)
![license: MIT](https://img.shields.io/badge/license-MIT-green)

A native macOS app that reads **Android phone battery health over ADB**, stores a local
history, **projects battery wear**, and exports a **customer-ready PDF report**.

It exists because many phones (e.g. the Samsung Galaxy S25 in several regions) **hide the
battery-health screen**, even though the data is sitting right there in `dumpsys battery`.
Plug the phone into a Mac and Battery Monitor surfaces it.

| App | Customer report |
|---|---|
| ![Battery Monitor](docs/screenshots/app-main.png) | ![PDF report](docs/screenshots/report.png) |

Chemistry-aware wear projection (`SOH = 1 − α·tᶻ`) with a fixed-scale capacity chart and an 80% end-of-life line:

![Wear projection charts](docs/screenshots/projection.png)

> Verified without root on a Galaxy S25 (SM-S931B) and a Poco F3 (M2012K11AG).
> See [`docs/samsung-battery-health-adb.md`](docs/samsung-battery-health-adb.md).

## Features

- **Live readout** — charge level, **health %**, usable mAh vs. design capacity, BSOH bucket, temperature, voltage, charge counter.
- **Local history** — every reading stored on-device with SwiftData; charts of health and
  capacity over time (Swift Charts).
- **Guided connection** — a live step-by-step assistant (install adb → connect → enable
  USB debugging → authorize) that lights up as you go, plus a banner that surfaces the
  *“tap Allow on your phone”* prompt the instant a device shows as unauthorized.
- **Auto-capture** — a reading is taken automatically when a known phone is plugged in
  (USB hot-plug via IOKit), plus a manual **Capture** button.
- **Wear projection** — estimates the date your battery reaches an end-of-life threshold
  (default 80%). Works from a **single measurement** and is fitted to your phone as
  measurements accumulate.
- **Customer PDF report** — one-page battery-health report (verdict, wear, capacity,
  projection, chart) with your shop name, ready to hand a customer.
- **Export / Import** — portable, versioned JSON. Move data between Macs or archive it.
- **Extensible** — adding a new phone family is one `BatteryProbe` conformer registered in
  `DeviceRegistry`; nothing else changes. Ships with Samsung + Xiaomi/Poco probes.

## Supported devices

| Vendor | Probe | Health source (no root) | Verified on |
|---|---|---|---|
| Samsung (One UI) | `SamsungProbe` | `dumpsys battery`: ASOC %, BSOH, first-use & cell dates | Galaxy S25 (SM-S931B) |
| Xiaomi / Redmi / Poco (MIUI/HyperOS) | `XiaomiProbe` | usable capacity (charge counter ÷ level) ÷ design | Poco F3 (M2012K11AG) |
| Any other Android | `GenericAOSPProbe` | sysfs `charge_full`, else usable capacity, else (no charge counter) learned capacity | — |

**Charge cycles**: Samsung reports them (from One UI's accumulated-discharge counter). Xiaomi
and most others do not without root; read the number on the `*#*#6485#*#*` service screen and
enter it in Settings.

### Usable capacity vs. cell rating

Android phones can report two different "full capacities", and the app shows both:

- **Usable capacity** is what 100% on screen actually holds: charge counter ÷ level, or
  the charge at the last full charge when the level is 10–49% or 100%. Health is based on it.
  AccuBattery measures the same thing, so the two should be close.
- **Cell rating** is the fuel gauge's learned capacity of the whole cell (`charge_full`).

They diverge when the phone stops charging before the cell is full. On our Poco F3 in December
2026 the gauge rated the cell at 4058 mAh (90%), while a full charge held 3514 mAh (78%) and
AccuBattery measured 3421 mAh (76%). Versions up to 1.3 reported the first number as health.

## Requirements

- macOS 14+
- [`adb`](https://developer.android.com/tools/adb) — install with:
  ```sh
  brew install android-platform-tools
  ```
  Battery Monitor auto-detects adb on `PATH`, in Homebrew locations, and in the Android
  SDK; you can also point it at a custom path in **Settings**.

## Enable USB debugging on the phone

1. **Settings → About phone → Software information** → tap **Build number** 7×.
2. **Settings → Developer options** → enable **USB debugging**.
3. Connect via USB, set the mode to **File transfer**, and tap **Allow** on the
   *“Allow USB debugging?”* prompt.

Full walkthrough and troubleshooting: [`docs/samsung-battery-health-adb.md`](docs/samsung-battery-health-adb.md).

## Build & run

Development (no Xcode project needed):

```sh
swift build          # build
swift test           # run the BatteryCore unit tests
swift run battery-monitor   # launch the GUI app (dev runner)
swift run bmprobe           # headless one-shot battery read
```

Distributable `.app` (code signing / notarization / app icon):

```sh
brew install xcodegen
xcodegen generate
open BatteryMonitor.xcodeproj
```

> The app runs the external `adb` executable, which the macOS App Sandbox forbids — so it
> ships **un-sandboxed**, signed with Developer ID and notarized (not via the Mac App
> Store). See `project.yml`.

## Releases

Build a `.app` + `.dmg` in one step:

```sh
brew install xcodegen
./scripts/build-release.sh 1.4.0      # → dist/BatteryMonitor-1.4.0.dmg
```

Then attach the DMG to a GitHub release:

```sh
gh release create v1.4.0 dist/BatteryMonitor-1.4.0.dmg --title "Battery Monitor 1.4.0" --notes-file RELEASE_NOTES.md
```

> **Gatekeeper note:** the release build is *ad-hoc signed*, not notarized with a paid
> Apple Developer ID. macOS blocks the first launch of a downloaded copy. Either run
> `xattr -dr com.apple.quarantine /Applications/BatteryMonitor.app` in Terminal, or try to open
> the app once, then go to **System Settings → Privacy & Security** and press **Open Anyway**
> (on macOS 14, right-click → **Open** also works).
> To ship without that friction, sign with a Developer ID certificate and notarize
> (`xcrun notarytool submit`), then `xcrun stapler staple`.

## Architecture

A pure-logic Swift package (`BatteryCore`, fully unit-tested, no UI) under a thin SwiftUI
app shell.

```
Sources/BatteryCore/
  Transport/   ADBClient (actor), AdbLocator, ADBError      — talk to adb
  Probe/       BatteryProbe + SamsungProbe + GenericAOSPProbe + DeviceRegistry
  Model/       DeviceIdentity, DeviceProfile, BatterySample, DesignCapacityCatalog
  Persistence/ SampleRepository, ExportDocument (versioned JSON)
  Analysis/    WearModel + LinearCalendar/LinearRegression/SqrtCalendar + WearEstimator
App/
  Store/       SwiftData entities + SwiftDataRepository
  ViewModels/  AppModel (@Observable orchestration)
  Views/       window, charts, wear panel, menu-bar, settings
  ConnectionMonitor (IOKit USB hot-plug)
```

Design notes: protocol-oriented with dependency injection; the UI-free core is fully
tested; subprocess access is actor-isolated and drains pipes concurrently to survive large
`dumpsys` output; probes and wear models are Strategy patterns dispatched by a registry;
storage is behind a Repository protocol; the export schema is versioned with a migration
hook.

### Adding a device family

`SamsungProbe` and `XiaomiProbe` show the pattern. To add another OEM:

1. Write `struct YourProbe: BatteryProbe` parsing that OEM's `dumpsys`/sysfs.
2. Add it to `DeviceRegistry.standard` before `GenericAOSPProbe`.
3. Add design capacities to `DesignCapacityCatalog`.

That's the entire change — UI, storage, and analysis are device-agnostic.

## How wear projection works

Capacity fade follows `health = 100 · (1 − α·tᶻ)`, where `t` is the battery's age from its
first-use date and `z` is set by the cell chemistry.

- **Few readings** → the chemistry's typical curve is scaled through the latest reading.
  Flagged **low confidence**. Without a first-use date the phone is placed on that curve.
- **Three or more readings** spread over at least 30 days with a visible decline → `α` is
  fitted to them and pulled toward the typical value. Confidence rises with more readings.
- The date range shown comes from fast and slow aging bounds for the chemistry.
- Below the threshold no future date is shown.

Where a cycle count is known (Samsung, or entered by hand), a separate projection estimates
the cycles left.

## Roadmap

- **Android companion app** (later sprint) — *feasible*: on Android 14+, the public
  `BatteryManager` API exposes charge cycle count and capacity without root; it could log
  to the same JSON schema and import here. Health %, manufacture/first-use dates remain
  system-gated.
- Additional OEM-specific probes (Pixel, OnePlus) for richer per-vendor data.

## License

[MIT](LICENSE).
