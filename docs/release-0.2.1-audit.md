# 0.2.1+6 release audit

## Scope and fixes

Test device: Samsung SM-S9180, USB connected. Release builds use production R8
optimization with a separate `com.fluttering13.terpsichore.releaseaudit` package.
The installed Play package and its projects were not removed or cleared.

- Download engine first-use crash: preserve reflective Commons Compress ZIP
  extra-field constructors. Native linkage failures now return an actionable error.
- AI alignment and 3D initialization: preserve ML Kit component registrar
  constructors. These models were already bundled; release shrinking removed
  constructors used only through reflection.
- Background work: preserve WorkManager InputMerger constructors, in addition to
  the existing Room database constructor rule.
- A+B trim preview: unchanged or sub-millisecond repeated ranges no longer seek
  to the beginning while dragging the end handle.
- Reminder permission dialog: returning from Android Settings refreshes actual
  permissions; when none are missing the dialog dismisses automatically. Fully
  granted permissions and deliberately disabled reminders do not prompt.
- Notification icons: inspect dimensions before decoding, choose `inSampleSize`,
  and cap the bitmap to the system notification icon dimensions. Current source
  icons are 48–192 pixels; this is preventive sizing, not a claim that these icons
  caused the reported crashes. See [Android bitmap guidance](https://developer.android.com/topic/performance/graphics/load-bitmap).
- Launcher icon aliases use the manifest's code namespace rather than assuming
  it equals the application ID. This fixes exit-time icon switching in isolated
  test variants; the production namespace and application ID already match.

## Offline models

All inference models ship in the installation. Music separation no longer
downloads its model at runtime; first use copies the bundled asset to private
storage. A versioned filename prevents reuse of the old download cache.

| Model | Source asset | Verification |
| --- | --- | --- |
| HTDemucs 6-stem | `asset/models/htdemucs_6s_fp16weights.onnx` | 136,428,532 bytes; SHA-256 `7ce55792e2231c93fbf92de95f5fd5b3a5e6c89f7db690dfd693e8f1dce56869` |
| NLF 3D | `android/app/src/main/assets/pose3d/nlf-l-int8.onnx` | 126,298,385 bytes; SHA-256 `f4a308e6e5b6c61a13cd543e3651921de3d92785a4db1053f87953e3904db975` |
| MoveNet fallback | `asset/models/movenet-thunder-int8.tflite` | SHA-256 `b72fed22707cd6fb94b5a248b9bddb9c062b9f445471b4fa263407cf6d222011` |
| ML Kit Accurate | dependency `mlkit_pose/` assets | person and landmark models, tracking and non-tracking graphs |

Gradle verifies pinned model hashes before building and checks merged ML Kit/3D
assets. Missing model assets fail the build. Model provenance and MIT attribution
are included; existing in-app model license notices remain available.

## Device coverage

`test/device/release_audit.dart` is an opt-in harness requiring test-only A/B
fixtures and a separate package ID. Do not ship this entrypoint or the fixtures.
It blocks Dart HTTP requests and uses temporary test projects. The successful
20-case run is preserved in `build/releases/0.2.1-audit/device-pass-3.json`.

- Dual-video playback, seek, speed and looping.
- Conversion to MP4, MOV, MKV and AVI.
- Six A+B export combinations: side-by-side/B-only × A audio/B audio/muted.
- Editor layers, fades, draft save/load and render.
- Saved-project create/read/update/delete across project modes.
- Music preparation, waveform, playback, six-stem inference, mixing and cache.
- Parallel AI alignment, 3D inference, cache, shader rendering and export.
- Camera preview and short recording.
- Instagram no-session handling, including the supplied story URL.

Additional native release tests verified downloader initialization, bundled pose
assets, both ML Kit detector modes, and human-video 3D output. On-device UI
testing reproduced the stale permission warning title after notifications were
granted, independently of the inference tests.

The fixed release UI was then checked on-device: grant notifications in Settings,
return to automatic dialog dismissal, force-stop/relaunch without a prompt,
switch English/Chinese, deliver a test notification, and show the login prompt
for the supplied Instagram story without crashing. The support screen correctly
shows unavailable purchase actions as disabled.

Earlier harness runs exposed a harness-only audio-focus conflict: the harness
omitted `mixWithOthers`, which the real A+B screen already uses. The harness was
corrected before the passing run. Earlier evidence is retained for transparency.

## Limits

One physical device does not cover every GPU, Android version or low-memory
condition. Authenticated Instagram story downloading, real purchases and Play
delivery/update signing require their respective accounts/services and were not
claimed as passed. An expired/private story is not guaranteed downloadable.
Inference completion is not a guarantee of pose accuracy for every dance/video.
The entire workspace analyzer previously hit an analyzer internal exception;
the app and tests are analyzed separately with `flutter analyze --no-pub lib test`.

## Final artifact verification

- `flutter test --no-pub`: **367 passed**.
- Native JVM tests: **26 passed**, 8 suites, no failures/errors. Executed with
  `:app:testDebugUnitTest -x :app:compileFlutterBuildDebug`; the native unit tests
  do not require a Dart debug build.
- `flutter analyze --no-pub lib test`: **no issues**.
- AAB: `build/releases/Terpsichore-0.2.1+6.aab` (578,713,274 bytes).
- SHA-256: `2be2d18050a25f2a4009a96ad6b605871eda2ac727ebd40b04a6442350d0c0d6`.
- Production package `com.fluttering13.terpsichore`, version `0.2.1`, code `6`,
  not debuggable. Signed with the configured upload key; JAR signature verifies
  (the expected self-signed Android upload certificate is not a public CA cert).
- `bundletool validate` and device-specific APK generation succeeded.
- Estimated device download: 339,569,908 bytes (about 324 MiB), not the sum of all
  ABIs in the uploaded AAB. This is a local estimate, not a Play delivery receipt.
- Extracted AAB model checksums match the table above; both ML Kit model files
  and graphs are present. Flutter and ONNX native libraries are present for
  armeabi-v7a, arm64-v8a and x86_64. No audit fixtures are included.
- Evidence, production R8 mapping/seeds and manifest:
  `build/releases/0.2.1-audit/`.

The local Dart compiler also intermittently crashed during packaging; a fresh
Flutter build cache produced the validated final AAB. The successful build is
distinct from earlier failed attempts and older artifacts.

For the last isolated UI check, the exact Flutter binary and asset payload from
that AAB was reused while rebuilding the Android wrapper. The arm64 Dart binary
and music asset hashes matched the AAB. Normal launch, back/exit and relaunch
completed without a crash from that process. This avoids treating a separate
failed Dart compilation as a tested artifact.

Cleanup completed: removed the temporary release-audit package, its two Download
fixtures, temporary UI dump and Gradle init script; restored USB screen-awake
setting to its original value (0). The user's original Play installation remains
`0.2.0+5` with its data intact; the delivered `0.2.1+6` AAB has not been uploaded.
