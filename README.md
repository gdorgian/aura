# Aura: private health tracking for iPhone and iPad

*Your health, understood. Privately.* · **[gdorgian.github.io/aura](https://gdorgian.github.io/aura/)**

Aura is a free health app for iPhone and iPad that helps you sleep better, recover smarter, train with purpose and see how you're aging, one day at a time. It tracks sleep, recovery, HRV, strain and body age from your wearable, smart scale and Apple Health.

Everything is worked out on your phone and stays there. No account, no subscription, no cloud.

<p align="center">
  <img src="images/1.jpg" width="32%" alt="14 themes">
  <img src="images/2.jpg" width="32%" alt="The new You page">
  <img src="images/3.jpg" width="32%" alt="Sober">
</p>
<p align="center">
  <img src="images/4.jpg" width="32%" alt="Medals and coins">
  <img src="images/5.jpg" width="32%" alt="Today, your way">
  <img src="images/6.jpg" width="32%" alt="A meal plan for today">
</p>
<p align="center">
  <img src="images/7.jpg" width="32%" alt="Your cycle">
  <img src="images/8.jpg" width="32%" alt="Biscuit on the tab bar">
  <img src="images/9.jpg" width="32%" alt="Smart scales">
</p>

- **Today:** your orb, your night and your day, with cards from any page.
- **Sleep and recovery:** how well you rested, and what it means for today.
- **Your body age:** what adds years, what takes them off, and where you'll be in 20 years.
- **Training:** sessions, routines and routes, over 4,000 exercises, and Strava and Hevy built in.
- **Log anything:** type it the way you'd say it. Aura sorts it out on your phone.
- **Labs:** a whole blood test from photos or a PDF, with out-of-range results first.
- **Sober, cycle and meals:** day counters with help for an urge, your next period as a window, and a meal plan for today.
- **14 themes:** each one changes the whole app, and you can [build your own](docs/fork/adding-a-theme.md).
- **Biscuit and Svea:** a small character on your tab bar, and an optional AI companion that reads your own data.

Every feature, with pictures: **[gdorgian.github.io/aura](https://gdorgian.github.io/aura/#everything)**

Aura reads heart-rate straps, Fitbit Air (early) and smart scales, and brings in your history from other apps and devices. Every release goes further.

## FAQ

**Does it work with WHOOP? Do I need a WHOOP membership?**
Aura reads WHOOP 4.0, 5.0 and MG straps directly over Bluetooth, with no WHOOP membership or subscription. It never logs in to a WHOOP account or a WHOOP server.

**Which devices work?**
WHOOP 4.0, 5.0 and MG straps, Fitbit Air (early), 38 kinds of Bluetooth smart scale (early), and Apple Health. Aura also brings in your history from Strava, Hevy and other apps.

**What does it track?**
Sleep stages and sleep score, recovery, HRV, resting heart rate, strain, workouts, SpO₂, skin temperature, body age, weight, bloodwork, food and water.

**Is it free? Is it on the App Store?**
Free, with no ads and no account. It isn't on the App Store: you install the IPA with SideStore, AltStore or Sideloadly.

**Does my data leave my phone?**
Your health data is worked out and kept on your iPhone. Apple Health, Strava, Hevy and the optional AI companion Svea get data only if you turn them on.

**[Download Aura](https://github.com/gdorgian/aura/releases/latest)**: install the IPA with your usual sideloading tool. Updates arrive inside the app from then on.

## Build Aura

The source is public. You need a Mac with **Xcode 27** and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
git clone https://github.com/gdorgian/aura.git
cd aura
Tools/setup.sh
open Strand.xcodeproj
```

Choose the **NOOPiOS** scheme. Some names still come from NOOP, the project Aura is built on.

**In a simulator, without a strap.** In Product > Scheme > Edit Scheme > Run > Arguments, add `--demo-seed`. Pick a simulator and press Run. Aura opens past its welcome, filled with made-up days. It fills only an empty app: to start over, delete Aura from the simulator.

**On your iPhone, with your own free Apple account:**

```sh
cp Config/BundleIdSecrets.example.xcconfig Config/BundleIdSecrets.xcconfig
```

1. In that file, set `BUNDLE_ID_PREFIX` to a name of your own, such as `com.yourname`. Git ignores the file.
2. Run `Tools/setup.sh` again.
3. In Xcode, choose your team for the targets `NOOPiOS` and `NOOPiOSWidgets`, pick your iPhone and press Run.

Such a copy sits beside the released Aura and keeps its own data. With a free account it runs for seven days, then you press Run again.

The exercise pictures and Aura's on-device log model are not in this repository. Your build draws a body map instead and uses the plain log reader. [docs/BUILD.md](docs/BUILD.md) has the tests, the folders and more.

## Make a theme

A theme is **one file and one line**, and it can change five colours or all of Aura.

1. Copy the example from [Adding a theme](docs/fork/adding-a-theme.md) into `StrandiOS/NoopUI/ThemeKit/Themes/YourTheme.swift`.
2. Add it at the end of the list in `StrandiOS/NoopUI/ThemeKit/NoopThemeRecipes.swift`.
3. Run `Tools/setup.sh`, then press Run. Add `-noop.theme yourid` beside `--demo-seed` to open Aura in your theme.
4. Press Command-S in the simulator for a picture.

Then open a pull request with the [theme form](https://github.com/gdorgian/aura/compare?template=theme.md). [CONTRIBUTING.md](CONTRIBUTING.md) says what we look for.

Questions and bug reports: [Issues](https://github.com/gdorgian/aura/issues).

<sub>Aura is not a medical device. Unofficial: not made by or affiliated with WHOOP, Inc. Built on [NOOP](https://github.com/ryanbr/noop). Public source under the PolyForm Noncommercial License 1.0.0: free to use, change and share, not for commercial use. See [LICENSE](LICENSE) and [NOTICE](NOTICE).</sub>
