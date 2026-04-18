# Pockast

**Pockast: pocket cast** — paste a URL or text on iOS, get a `.m4a` audio file, share it via the iOS Share Sheet.

No accounts. No cloud. No third-party TTS API. On-device Apple Neural TTS only.

## Getting started

### Option A — open in Xcode

```bash
open Pockast.xcodeproj
```

Then select the `Pockast` scheme and an iOS 17+ simulator and ⌘R. On first
launch you'll want to set your team in **Signing & Capabilities** if you plan
to run on a real device.

If Xcode complains about the hand-crafted project file for any reason, use
Option B below to regenerate it.

### Option B — regenerate the project with XcodeGen

```bash
brew install xcodegen
xcodegen generate
open Pockast.xcodeproj
```

### Free Apple ID note

For free-tier signing, open **Signing & Capabilities** for the Pockast target
and delete the "Background Modes" capability. You can also remove the
`Pockast.entitlements` reference under **Build Settings → Code Signing
Entitlements** — the app works fine without it, conversion just can't run
after the app has been backgrounded for more than ~30 s.

## Architecture

```
Pockast/
├── App/
│   ├── PockastApp.swift        # @main, BGTask registration
│   └── AppState.swift          # @Observable global state
├── Models/
│   ├── ConversionJob.swift
│   └── JobStatus.swift
├── Services/
│   ├── TextExtractor.swift     # URL → cleaned plain text
│   ├── TTSEngine.swift         # AVSpeechSynthesizer → .m4a via AVAssetWriter
│   ├── LocalStorage.swift      # Save/list/delete in Documents/Pockast/
│   └── JobQueue.swift          # Serial async queue with JSON persistence
├── Views/
│   ├── HomeView.swift          # Job list
│   ├── JobRowView.swift
│   ├── AddJobView.swift        # URL/text input sheet
│   ├── SettingsView.swift      # Voice + speed
│   └── ShareSheet.swift        # UIActivityViewController wrapper
└── Resources/
    ├── Info.plist              # NSAllowsArbitraryLoads, BGTask keys, Files app
    ├── Pockast.entitlements    # BGTask scheduler permitted identifiers
    └── Assets.xcassets
```

All generated `.m4a` files live in `~/Documents/Pockast/` inside the app
sandbox. Because `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace`
are set in Info.plist, they appear in the iOS Files app under **On My iPhone
→ Pockast**.

## Known limitations (surface in UI)

- **JavaScript-rendered pages** (SPAs, Medium, most social sites): paste the
  article text directly instead of the URL.
- **Very long articles (>10 000 words)**: keep Pockast open during conversion.
  iOS only guarantees ~30 s of runtime after backgrounding, plus whatever the
  BGProcessingTask scheduler grants.
