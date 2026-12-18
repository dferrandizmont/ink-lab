# camera (stub)

An empty, pure-Dart package named `camera`. Ink Lab's `pubspec.yaml` puts it in
place of the real `camera` plugin with `dependency_overrides`.

## Why

Ink Lab reads and writes the QR codes of shared custom sets with
`flutter_zxing` (zxing-cpp over FFI), pinned at **4.2.0**. That package
depends on `camera` for its live scanner. Ink Lab never opens a live scanner:
it only uses `package:flutter_zxing/core.dart` (`BarcodeReader`,
`BarcodeWriter`) on images the person picks. Photos come from the system
camera app through `image_picker`.

Without this stub the real plugin would be linked into the app:
`camera_android_camerax` (CameraX, about 1.2 MB of dex, plus the CAMERA,
RECORD_AUDIO and storage permissions in its manifest) and `camera_avfoundation`
on iOS (microphone capture code, which risks App Store warning ITMS-90683 and
would need a microphone purpose string for a feature the app does not have).

The stub has no `flutter: plugin:` section and no dependencies, so no native
code is registered or linked. `flutter_zxing`'s build hook, which compiles
zxing-cpp, is unaffected.

## Rules

- Keep `flutter_zxing` pinned to an exact version. On every upgrade, check that
  nothing reachable from `package:flutter_zxing/core.dart` imports
  `package:camera`, and that `pubspec.lock` and the generated plugin
  registrants list no `camera_*` package.
- Never import `package:flutter_zxing/flutter_zxing.dart`, `scanner.dart` or
  the legacy `zx` API: they need the real camera package and would not
  compile against this stub.
- The override is global: if another dependency ever needs the real `camera`,
  this stub must go and the decision be taken again.

Licence: MIT, see LICENSE.
