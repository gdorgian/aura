# Notice — `SleepStagerNet` (second sleep stage model)

Credits for the code, weights and datasets behind this model.

## OpenHoop (Apache License 2.0)

Source: OpenHoop by DarioDML, <https://github.com/DarioDML/OpenHoop>, commit
`9986363359eafbdd9808162d1b1e7b042881175e` (v0.5.2), `packages/analytics`. OpenHoop licenses `packages/*` under the
Apache License, Version 2.0 (<https://www.apache.org/licenses/LICENSE-2.0>). Its author also gave Aura permission
to use its code.

Taken from it and translated from TypeScript to Swift (Aura added only the per-second adapter `stageSession`
and the strap-log line `shadowLine`):

- `Packages/StrandAnalytics/Sources/StrandAnalytics/SleepStagerNet.swift`: a port of `src/stages.ts`,
  `src/stageFeatures.ts`, `src/stageBeats.ts`, `src/stageWindows.ts`, `src/spectrum.ts` and the relative R-R
  cleaning of `src/rr.ts` (finished-night model only; the live model and v3 are not ported).
- `Packages/StrandAnalytics/Sources/StrandAnalytics/Resources/SleepStagerNetModel.json`: the `night` network,
  prior and transition matrix of `src/stagesModel.ts`, converted to JSON with no value changed.
- `Packages/StrandAnalytics/Tests/StrandAnalyticsTests/Resources/sleep-stage-net-parity.json`: a copy of
  `test/fixtures/stages-parity.json` (synthetic night and expected outputs).

## wearable5.0 (MIT)

OpenHoop's `packages/analytics` is in part ported from `wearable5.0` by LeonardSEO (commit
`8ab57dcd2f72a23f0cf9348c8a9a8cb40ed44fe8`). Its notice, as OpenHoop carries it:

```
MIT License

Copyright (c) 2026 LeonardSEO

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Datasets the weights were fitted on

None of the datasets is in this repository. The weights in `SleepStagerNetModel.json` are derived from them.

- **sleep-accel.** Walch O. "Motion and heart rate from a wrist-worn wearable and labeled sleep from
  polysomnography" (version 1.0.0). PhysioNet, 2019. <https://doi.org/10.13026/hmhs-py35>. Paper: Walch O, Huang Y,
  Forger D, Goldstein C. Sleep 2019;42(12):zsz180. Licence: Open Data Commons Attribution License v1.0.
- **BOAS.** López-Larraz E, Sierra-Torralba M, Clemente S, Fierro G, Oriol D, Minguez J, Montesano L, Klinzing JG.
  "The Bitbrain Open Access Sleep (BOAS) dataset" (version 1.1.3). OpenNeuro ds005555, 2024.
  <https://doi.org/10.18112/openneuro.ds005555.v1.1.3>. Licence: CC0 1.0.
- **HMC.** Alvarez-Estevez D, Rijsman R. "Haaglanden Medisch Centrum sleep staging database" (version 1.1).
  PhysioNet. <https://doi.org/10.13026/t79q-fr32>. Paper: PLoS One 2021;16(8):e0256111. Licence: CC BY 4.0.
- PhysioNet: Goldberger A, Amaral L, Glass L, Hausdorff J, Ivanov PC, Mark R, Mietus JE, Moody GB, Peng CK,
  Stanley HE. "PhysioBank, PhysioToolkit, and PhysioNet". Circulation 2000;101(23):e215-e220.
