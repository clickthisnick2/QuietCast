# QuietCast

QuietCast is an iOS 17+ SwiftUI podcast player for falling asleep. It stays in dark mode, limits volume, fades audio in, and can pause itself after a timer so a show does not play all night.

## Layout

Application source lives in `QuietCast/`:

- SwiftUI screens, audio playback, downloads, RSS parsing, and persistence
- `AppSettings.swift` — UserDefaults keys and defaults
- `Assets.xcassets`, `Info.plist`, and `QuietCast.entitlements`
- `silence.wav` — silent clip used to claim the Now Playing session

`requirements.md` at the repository root is the feature specification. It sits outside the app target.

Shared data uses the App Group `group.com.quietcast.shared`, with a fallback to the app Documents directory when that container is unavailable.

## Tests

Foundation-only logic is covered by `swift test` from the repository root. `Package.swift` compiles a `QuietCastLogic` library from the existing files in `QuietCast/` (it does not move them) and runs `QuietCastTests/`. Screens, audio, and downloads stay out of that library because they depend on SwiftUI, AVFoundation, UIKit, or MediaPlayer.

```bash
swift test
```

There are no CocoaPods, Carthage, or third-party Swift package dependencies.

## Xcode project

The iOS app is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen). The generated `QuietCast.xcodeproj` is not committed.

```bash
brew install xcodegen
xcodegen generate
open QuietCast.xcodeproj
```

`xcodegen generate` creates the `QuietCast` app target from the sources, assets, `Info.plist`, and entitlements in `QuietCast/`, keeps Swift 5 language mode and the iOS 17 deployment target, and links the local `QuietCastLogic` package into `QuietCastTests`. `Product → Test` then runs that bundle. `swift test` remains the check that does not need Xcode.

CI installs XcodeGen, runs `xcodegen generate`, and builds the app for the iOS Simulator with `CODE_SIGNING_ALLOWED=NO`.
