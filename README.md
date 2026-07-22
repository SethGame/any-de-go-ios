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

For first-time setup on a compatible Mac, run `Scripts/install-xcode.command`. Apple ID, two-factor, and administrator credentials are entered only into the local Terminal prompts.

From Terminal:

```sh
xcodebuild -resolvePackageDependencies -project AnyDeGo.xcodeproj -scheme AnyDeGo
xcodebuild test -project AnyDeGo.xcodeproj -scheme AnyDeGo \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=latest' \
  CODE_SIGNING_ALLOWED=NO
```

Deterministic parser fixtures are committed under `AnyDeGoTests/Fixtures`. Regenerate them after changing their source definitions with `Scripts/generate-fixtures.sh`; generation requires `sqlite3`, `zip`, `zstd`, and `iconv`.

## Architecture

- SwiftUI application and import/setup/results flows
- SwiftData deck library and on-device persistence
- SpriteKit battle stages with four original painted backdrops, procedural parallax, particles, and enemy silhouettes
- CoreXLSX, ZIPFoundation, zstd, and system SQLite for offline imports
- AVAudioEngine-based procedural music and effects
- English and Japanese localization

Anki scheduling data and embedded media are intentionally ignored. Legacy `.xls` and encrypted workbooks are not supported and produce an actionable error.

## Privacy and assets

`PrivacyInfo.xcprivacy` declares that the app collects no data. Starter content and generated presentation assets are original and redistributable. Do not add copied artwork, music, sound effects, or deck content from *Kanji de Go!*.

## License

MIT
