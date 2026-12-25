# Building Aura

Start with [Build Aura](../README.md#build-aura) in the README. This page has the rest.

## What you need

- A Mac with Xcode 27. The app runs on iOS 17 and later.
- XcodeGen: `brew install xcodegen`. The Xcode project is made from `project.yml` and is not in Git.

`Tools/setup.sh` downloads llama.cpp into `Vendor/Nomic`, makes the empty folder for the exercise pictures, and writes `Strand.xcodeproj`. Run it again after a pull and after you add or remove a file.

## Folders

| Folder | What is in it |
|---|---|
| `StrandiOS/NoopUI` | Every page you see. `ThemeKit` holds the themes |
| `StrandiOS`, `StrandiOSShared`, `StrandiOSWidgets` | The app's start, Apple Health, widgets and Live Activities |
| `Strand` | Bluetooth, the data layer and the texts |
| `Packages/WhoopProtocol`, `PolarProtocol`, `ScaleProtocol` | What straps and scales send, decoded |
| `Packages/WhoopStore` | The database |
| `Packages/StrandAnalytics` | Sleep, recovery, strain and the other calculations |
| `Packages/StrandImport` | Files from other apps |
| `Packages/StrandDesign` | Colours, letters and charts |
| `Packages/StrandFitness`, `StrandTraining` | Workouts, routines and exercises |
| `StrandTests`, `StrandiOSTests` | The app's tests |

## Tests

A package needs no simulator:

```sh
cd Packages/StrandAnalytics
swift test
```

The app's tests need one. Put the name of a simulator you have:

```sh
xcodebuild test -project Strand.xcodeproj -scheme NOOPiOS \
  -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO
```

Add `-only-testing:NOOPiOSTests/ThemeRecipeTests` to run a single class.

## Launch arguments

They work in a Debug build. Add them in Xcode under Edit Scheme > Run > Arguments, or after `xcrun simctl launch booted <bundle id>`.

| Argument | What it does |
|---|---|
| `--demo-seed` | Made-up days in an empty app, without the welcome |
| `-noop.theme clay` | Opens in that theme |
| `--noop-sky clear-noon` | The same sky at any hour |
| `--noop-route strain` | Opens on that page. The names are in `NoopRoute` in `StrandiOS/NoopUI/NoopNavigation.swift` |
| `--noop-auto-shots` | Opens page after page and saves a picture of each |

To collect the pictures of `--noop-auto-shots`:

```sh
open "$(xcrun simctl get_app_container booted <bundle id> data)/tmp/shots"
```

The bundle id is `com.noopapp.noop`, or your `BUNDLE_ID_PREFIX` followed by `.noop` if you set one in `Config/BundleIdSecrets.xcconfig`.

## What is missing in a copy of your own

- **Exercise pictures.** They are licensed to Aura's releases. The app draws the body map.
- **The on-device log model.** It is a download that only released builds can open. Your own build uses the plain log reader.
- **Keys for Strava and other services.** Those links stay off until you add keys of your own.
