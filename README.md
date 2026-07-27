# Any De Go for iOS

Any De Go is a native, offline iPhone and iPad study game inspired by the pacing of *Kanji de Go!* and by the original [Any De Go browser prototype](https://github.com/SethGame/any-de-go). Its visuals, branding, music, and sound effects are original.

Import personal decks from `.xlsx`, `.csv`, `.tsv`, `.txt`, or Anki `.apkg` files, map their fields, review import quality, and play configurable timed battles across eight difficulty levels. Imported files and settings remain on the device; the app has no accounts, analytics, CloudKit, or network service.

## Gameplay

| iPhone | iPad |
| --- | --- |
| ![Any De Go gameplay on iPhone](.github/screenshots/iphone-gameplay.jpg) | ![Any De Go gameplay on iPad](.github/screenshots/ipad-gameplay.jpg) |

## Requirements

- macOS 15.6 or newer
- Xcode 26.3 (recorded in `.xcode-version`)
- An iOS 17+ Simulator runtime

Open `AnyDeGo.xcodeproj`, select the shared `AnyDeGo` scheme, choose an iPhone or iPad simulator, and press Run.
For gameplay-speed testing, select the shared **AnyDeGo Performance** scheme. It launches
the dedicated whole-module optimized Performance configuration while the standard
Debug scheme remains available for breakpoints and App Store Release stays test-free.

For first-time setup on a compatible Mac, run `Scripts/install-xcode.command`. Apple ID, two-factor, and administrator credentials are entered only into the local Terminal prompts.

From Terminal:

```sh
xcodebuild -resolvePackageDependencies -project AnyDeGo.xcodeproj -scheme AnyDeGo
xcodebuild test -project AnyDeGo.xcodeproj -scheme AnyDeGo -testPlan PR \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=latest' \
  CODE_SIGNING_ALLOWED=NO
```

Deterministic parser fixtures are committed under `AnyDeGoTests/Fixtures`. Regenerate them after changing their source definitions with `Scripts/generate-fixtures.sh`; generation requires `sqlite3`, `zip`, `zstd`, and `iconv`.
Original pre-rendered audio is regenerated idempotently with
`xcrun swift Scripts/generate-audio.swift`.

## Test plans and performance

- **PR** runs deterministic unit/integration coverage and five UI smoke tests.
- **Stress** enables generated 100,000-card, 10,000-row fuzz, cancellation,
  randomized game-model, persistence, and 300-question workloads.
- **Performance** runs answer/round/scene/audio budgets plus three warmed rendered
  gameplay samples. The median must sustain at least 58 FPS, remain at or below a
  20 ms p95 frame duration, and produce no 100 ms hitches.

The nightly workflow runs Stress under Address Sanitizer and Thread Sanitizer, then
runs Debug and Release performance jobs on iPhone and iPad simulators. Results,
screenshots, and JSON metrics are retained as CI artifacts for 14 days.

Imports are rejected atomically with an actionable message when they exceed the
documented safety envelope: 100,000 cards, a 512 MiB source or extracted Anki
collection, 256 columns, a 64 KiB raw cell, 16 KiB prompt/answer, a 64 KiB
definition, 128 answer alternatives, or 8 MiB of legacy Anki model JSON.

## Architecture

- SwiftUI application and import/setup/results flows
- SwiftData deck library and on-device persistence
- SpriteKit battle stages with four original painted backdrops, procedural parallax, particles, and enemy silhouettes
- CoreXLSX, ZIPFoundation, zstd, and system SQLite for offline imports
- Pre-rendered original music/effects, decoded once into an AVAudioEngine player pool
- English and Japanese localization

Anki scheduling data and embedded media are intentionally ignored. Legacy `.xls` and encrypted workbooks are not supported and produce an actionable error.

## Privacy and assets

`PrivacyInfo.xcprivacy` declares that the app collects no data. Starter content and generated presentation assets are original and redistributable. Do not add copied artwork, music, sound effects, or deck content from *Kanji de Go!*.

## License

MIT
