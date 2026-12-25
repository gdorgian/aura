# Contributing to Aura

Themes, fixes and ideas are welcome. Change what you like: we only ask that it is finished.

## What we look for

- It builds, and the tests pass.
- Text is readable: small words have a contrast of at least 4.5:1.
- The app looks like the pictures you send, on the pages you changed.
- It adds nothing nobody asked for: no extra settings, screens, packages or rewording along the way.
- You have used it yourself, and you can explain every line. Tools may help you write it; you answer for it.

**A theme** goes by [Adding a theme](docs/fork/adding-a-theme.md). It may change little or much.
**For anything larger than a fix,** open an [issue](https://github.com/gdorgian/aura/issues) first, so you do not build something we cannot take.

One subject per pull request. It is your own work, and by sending it you agree that it is published under Aura's [licence](LICENSE). Tell us in the form whether you want to be named.

## Start

[Build Aura](README.md#build-aura) takes you from a fresh copy to the app with demo data. [docs/BUILD.md](docs/BUILD.md) has the tests and the folders.

On every pull request GitHub builds the app and runs the tests. For a theme it also checks that nothing else changed. A picture, sound or other binary file stops the check until a maintainer has looked at it.

## The rules of the code

Comments in the code point here.

### Private by design

- There is no server, no account and no cloud sync. Health data leaves the phone only through something the wearer turned on.
- Requests to AI providers carry no header that names the app, the device or the wearer.
- Never put a real recording, serial number, e-mail or health export in a test, an issue or a picture. Make the data up.

### Health data

- Never delete or overwrite what a wearer has. A migration only adds, and its columns are in the same order as in the schema the tests compare with.
- A `.noopbak` backup can be restored by older and newer versions. A key joins its list of settings only on purpose, with a test.
- Never store a Swift `hashValue` or use it as a key: it is different in every run.

### Reading the strap

- A new signal counts only when it is checked against the values it should give, on recordings where that value changes. One match proves nothing: a heart rate estimate from the light sensor once matched and had to be withdrawn.
- Until then it may be logged, or sit behind a switch that is off. It is never a score.
- Bytes and offsets belong in the schema and the decoders, not in the app.
- Say which strap you tested on. A green build does not prove a Bluetooth command.

### Scores

- Name the method and add a test. A change to a score follows [docs/VALIDATION_PROTOCOL.md](docs/VALIDATION_PROTOCOL.md).
- Aura is not a medical device. No text may diagnose or promise.

### Logs

- Readouts of every sample stay behind their own log switch.
- What happens rarely and explains a fault is always logged.
- A log holds no names, places or serial numbers.

### The app

- Colours, letters and distances come from the design files, not from a number in a page.
- New texts go into `Strand/Resources/Localizable.xcstrings` in English, German, Spanish, Georgian and Russian.
- Leave `Strand.xcodeproj` and anything in `Config` that Git ignores out of your commits.

## Something else

- A bug or an idea: [Issues](https://github.com/gdorgian/aura/issues)
- A security problem: [SECURITY.md](SECURITY.md)
- How we treat each other: [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)
