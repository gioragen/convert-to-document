# Convert to Document

iOS share-sheet action that turns existing photos into a scanned PDF, like the Files/Notes camera scanner does, and opens it in the system PDF viewer so you can check it, mark it up, and then save or share it. Nothing to set up: install the app, then share photos and tap **Convert to Document**.

<p align="center">
  <img src="docs/images/share-sheet-row.jpg" width="240" alt="Share sheet with the Convert to Document action">
  &nbsp;
  <img src="docs/images/share-progress.jpg" width="240" alt="Progress sheet: Converting 2 of 5">
  &nbsp;
  <img src="docs/images/share-preview.jpg" width="240" alt="The finished PDF in the Quick Look viewer">
  &nbsp;
  <img src="docs/images/share-preview-share-sheet.jpg" width="240" alt="Quick Look's share sheet with Copy, Print and Save to Files">
</p>

## How it works for you

1. In **Photos** or **Files**, select one photo of a page, or up to 20.
2. **Share** → **Convert to Document** (in the list of actions below the app icons).
3. A small sheet shows progress ("Converting 2 of 5…"). Each photo becomes one page; the page is found, flattened, straightened and cleaned up.
4. The PDF opens in Quick Look, the same viewer Files and Mail use. Scroll through it, then:
   - **Share** (bottom right) → **Save to Files**, Print, Mail, Messages, or any other app. The file is named like `Scan 2026-12-01 at 15.04.pdf`.
   - **Markup** (bottom left) to draw, highlight or sign. Tapping **✓** saves the markup and closes the viewer. The marked-up PDF is then saved to your Settings folder, or the Files save dialog opens so it isn't lost (Cancel there discards it).
   - **×** closes without saving.

If **Convert to Document** isn't in the list, scroll to the bottom of the share sheet → **Edit Actions…** → add it to **Favorites**.

Photos where no page is found go into the PDF unchanged, so one bad shot never fails a whole batch.

## Settings

Open the app and tap the **gear** (top right). The share action follows these two settings:

| | **Save to: Ask every time** (default) | **Save to: a folder you picked** |
|---|---|---|
| **Open in preview** (default) | Quick Look; save with Share → Save to Files. | Quick Look, plus a one-tap **Save to <folder>** button. Share still works. |
| **Save directly** | No preview; the Files save dialog opens. | No preview, no dialog: the PDF is written into the folder, then **Saved to <folder>** shows with the file name and a Done button. |

- If the chosen folder can't be reached (deleted, iCloud offline, access lost), an alert says so and the Files save dialog opens instead, so the PDF is never lost. Settings also shows a warning for a folder that can no longer be found.
- If you rename or move the folder in Files, it is still found.
- If a file with the same name already exists, the new one gets " 2", " 3"… added.
- **Reset to Ask Every Time** forgets the folder.

<p align="center">
  <img src="docs/images/settings.jpg" width="200" alt="Settings: Open in preview, Save to Scans">
  &nbsp;
  <img src="docs/images/share-preview-quick-save.jpg" width="200" alt="Quick Look with a Save to Scans button">
  &nbsp;
  <img src="docs/images/share-saved-to-folder.jpg" width="200" alt="Saved to Scans confirmation">
  &nbsp;
  <img src="docs/images/share-folder-unreachable.jpg" width="200" alt="Alert: Couldn't save to Scans, choose a folder">
</p>

How it works: the app and the extension share the settings through an **App Group** (`group.dev.gyoza.converttodocument`, shared `UserDefaults`). The folder is stored as a **bookmark**, created in the app from the folder picker's security-scoped URL. The extension resolves the bookmark and writes with `startAccessingSecurityScopedResource` and `NSFileCoordinator`. The decision logic (`FinishAction.decide`) is a pure function with unit tests for all four combinations.

## Why an app at all

iOS has no built-in way to do this to a photo you already took: Apple's document scanner only works with the live camera.

So the app is an install-and-forget host for an **Action Extension**: the share-sheet action itself. Extensions have to ship inside an app. The app's own screen just shows where the action is and opens Settings.

<p align="center">
  <img src="docs/images/app-home-light.jpg" width="240" alt="App main screen, light mode">
  &nbsp;
  <img src="docs/images/app-home-dark.jpg" width="240" alt="App main screen, dark mode">
</p>

The app and the share action run on iPhone and iPad (portrait and landscape). On iPad, the share action opens as a sheet over the host app, and its preview, share sheet, Files dialog and "Saved to" card all appear inside that sheet.

<p align="center">
  <img src="docs/images/ipad-home-portrait-light.jpg" width="220" alt="iPad main screen, portrait">
  &nbsp;
  <img src="docs/images/ipad-home-landscape-light.jpg" width="300" alt="iPad main screen, landscape">
  &nbsp;
  <img src="docs/images/ipad-settings-landscape.jpg" width="300" alt="iPad Settings sheet, landscape">
</p>

## What's inside

| Piece | Where | What it does |
|---|---|---|
| **Share action** (Action Extension) | `ConvertToDocumentAction/` | Images only, 1–20. Copies each shared photo to a temp file, processes one at a time, builds one PDF, shows it full screen in `QLPreviewController` (share, print, save, Markup), deletes its temp files when the viewer closes, then finishes. Shows a clear error instead of silently closing. |
| **Rectifier** | `Shared/DocumentRectifier.swift` | Vision document segmentation → `CIPerspectiveCorrection` → `CIDocumentEnhancer` → JPEG. |
| **PDF builder** | `Shared/ScanPDFWriter.swift` | One page per image, streamed to disk. JPEG bytes are embedded as-is (no re-compression). Pages keep the photo's aspect ratio with an 842 pt (A4) long edge. |
| **Settings** | `Shared/ScanSettings.swift`, `ConvertToDocument/App/SettingsView.swift` | The two settings above, shared through the App Group. |
| **App** | `ConvertToDocument/` | One screen: a screenshot of the share sheet with the action highlighted, a hint about **Edit Actions…**, and the Settings gear. The screenshot is made by `tools/make-share-row-image.swift`. |

## Build and install

### Requirements

- A Mac with **Xcode 16 or newer** (developed with Xcode 26.6).
- An iPhone or iPad on **iOS 18 or newer** (the app is universal).
- A **paid Apple Developer Program** membership. The settings are shared through an App Group, and free (Personal Team) accounts can't use App Groups. Team `W5865W9Y8M` is a paid team: automatic signing registered the group, and its profiles are valid for a year.
- Optional: [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`), only if you change `project.yml` or add/remove files.

### Install on your device

1. Clone the repo and open `ConvertToDocument.xcodeproj` in Xcode.
2. Signing is set to **Automatic** with team `W5865W9Y8M` and bundle IDs `dev.gyoza.converttodocument` (app), `.action` (extension) and `.tests`. To build under a different Apple ID, change the team for **both** the ConvertToDocument and ConvertToDocumentAction targets (Signing & Capabilities), give all three bundle IDs your own prefix, and keep the extension's ID = app ID + `.action`. Or edit `project.yml` and run `xcodegen generate`.
3. Connect the device and select it as the run destination.
   On the device, turn on **Settings → Privacy & Security → Developer Mode** if asked (requires a restart).
4. Press **Run** (⌘R). This installs the app and its share extension together.
   If the first launch is blocked, trust the developer certificate: **Settings → General → VPN & Device Management** → your Apple ID → **Trust**.
5. Share a photo → **Convert to Document**.

### Signing and expiry

Development builds signed with a paid team stay installable for the life of the provisioning profile (1 year). With a **free Apple ID** the build fails, because free accounts can't use App Groups. Removing the App Group would make it build again, but the share action would then ignore the app's Settings. If you did that, installs would also expire after **7 days**, and free accounts are limited to 3 sideloaded apps per device.

### App Store readiness

The project is set up for submission (signing and upload are done separately):

- Version **1.0**, build number from `CURRENT_PROJECT_VERSION` in `project.yml`. The extension inherits both, and its version must match the app's.
- `ITSAppUsesNonExemptEncryption = NO` (no export-compliance questions), category Productivity.
- `PrivacyInfo.xcprivacy` in the app and the extension: no tracking, no data collected. Required-reason APIs declared: `UserDefaults` (`CA92.1`, `1C8F.1` for the App Group), plus file timestamps in the extension (`C617.1`, for the modification date of its own temp PDF).
- App icon: 1024 × 1024, no alpha, display name "Convert to Document".
- Photos never leave the device, and the app has no network code. For App Store Connect's privacy questionnaire, choose "Data Not Collected".

### Build and test from the command line

```bash
xcodebuild test \
  -project ConvertToDocument.xcodeproj \
  -scheme ConvertToDocument \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Use any installed simulator name (`xcrun simctl list devices available`). After editing `project.yml`, regenerate the project with `xcodegen generate`. `project.yml` is the source of truth; the checked-in `.xcodeproj` is generated from it.

### Running it in the Simulator

```bash
xcrun simctl addmedia booted docs/images/sample-photo.jpg
```

Then open Photos in the Simulator → select the photo → Share → **Convert to Document**. `docs/images/sample-photo.jpg` is synthetic (generated by `tools/make-sample-photo.swift`). Like a real iPhone photo, it's stored sideways with EXIF orientation 6, so it also exercises orientation handling.

**Simulator caveat:** Vision's document-segmentation model doesn't work in the iOS Simulator. It returns the same bogus quad (a strip along the bottom of the frame, high confidence) for every image, while identical code is correct on device and on macOS. Simulator builds therefore use `DetectRectanglesRequest`, which isn't a neural model and works there. Device builds always use document segmentation. See `detectDocument(in:orientation:)`.

## Memory: staying under the share-extension limit

Action extensions are killed above roughly **120 MB**. The pipeline is built around that:

- **Files, not images.** Each shared photo is copied to a temp file. No `UIImage`, and no full-size `Data` in memory.
- **Decode small, at a power-of-two scale.** JPEG and HEIC decoders can scale by ½, ¼ or ⅛ while decoding at almost no cost. Any other ratio first decodes the full-size bitmap (48 MB for 12 MP, ~98 MB for 24 MP). So the output long edge is the photo's long edge halved until it fits 3000 px: 12 MP → 2016 px, 24 MP → 2856 px, 48 MP → 2016 px.
- **One bitmap per page.** The extension decodes unrotated (`kCGImageSourceSubsampleFactor`), passes the EXIF orientation to Vision, and lets Core Image rotate lazily with `oriented(_:)`, instead of baking a second rotated copy.
- **One page at a time**, inside `autoreleasepool`, rendered straight to JPEG and appended to the PDF on disk.
- **No leftovers.** Temp files are deleted when the viewer closes; if iOS kills the extension mid-share, the next run removes what's left.
- **Quick Look and its share sheet run out of process.** The viewer (`QuickLookUIExtension`), the share sheet and the Files picker are separate system processes, so they don't add to the extension's footprint. Measured: a 5-photo PDF → Share → Save to Files peaked at 79 MB for the extension.
- **Safety net on device:** before each page, `os_proc_available_memory()` is checked. With less than 80 MB of headroom, that page is decoded smaller.

Measured in the Simulator (kernel peak footprint of the extension process, Debug build, 7 photos: five 12 MP JPEGs plus one 24 MP JPEG and one 24 MP HEIC):

| Version | Peak |
|---|---|
| First version (thumbnail decode to 3000 px) | 154 MB for 5 × 12 MP |
| Power-of-two decode sizes | 125 MB (12 MP pages ~85 MB) |
| + single-bitmap orientation path (shipped) | **100 MB** (12 MP pages ~77 MB) |

The Simulator doesn't enforce the limit, and device accounting (GPU memory especially) can differ. The real check is a device: the extension logs its peak to the console (subsystem `dev.gyoza.converttodocument`, category `action`).

## How the page detection works

1. **Load small, keep the orientation straight.** The photo is decoded at a power-of-two scale (above), and its EXIF orientation goes to both Vision and Core Image, so they see the same frame. Mixing frames is the classic cause of corners rotated 90° from the page.
2. **Detect.** `DetectDocumentSegmentationRequest` (Swift Vision API), falling back to `VNDetectDocumentSegmentationRequest` if it throws. Results below 0.5 confidence, non-convex, or smaller than 4% of the frame count as "no page".
3. **Map corners.** Vision returns normalized points with a **lower-left** origin. Core Image is also lower-left, so mapping to pixels is a scale (plus the extent's origin) with **no y-flip**. Unit tests pin this down.
4. **Correct and enhance.** `CIPerspectiveCorrection` → `CIDocumentEnhancer` → JPEG (sRGB, quality 0.85). Core Image keeps its default half-float working format: with 8-bit intermediates the enhancer leaves paper visibly grey (a test guards this).

```
ConvertToDocument/         App: main screen, Settings, privacy manifest
ConvertToDocumentAction/   Share extension: ActionViewController, ScanConverter, progress UI, privacy manifest
Shared/                    DocumentRectifier, ScanPDFWriter, ScanSettings, shared asset catalog (both targets)
ConvertToDocumentTests/    Corner math, loading/orientation, memory policy, end-to-end, PDF builder, settings
tools/                     Sample-photo, app-icon and share-sheet-screenshot generators
project.yml                XcodeGen spec
```

## Limitations

- **Not pixel-identical to Apple's camera scanner.** Its filters are private; `CIDocumentEnhancer` is the public equivalent and gets close.
- **No manual corner adjustment in v1.** If detection misses, the photo goes into the PDF unchanged.
- **Resolution is capped for memory.** A 12 MP photo is processed at 2016 px, so a page that fills most of the frame comes out around 140–170 dpi at A4 size. That's sharp for normal text, but not archival quality.
- One page per photo. Two-page spreads aren't split.
- At most 20 photos per share. With more, iOS doesn't offer the action.

iOS only.
