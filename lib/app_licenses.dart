import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

/// A licence text bundled as an asset and the packages it covers.
typedef BundledLicence = ({String asset, List<String> packages});

/// The licence files that ship with the bundled fonts (`assets/fonts/`).
///
/// Inter has no file of its own: its copyright line and the full SIL Open
/// Font Licence 1.1 are in `LICENSE-OFL.md`, which lists all three fonts.
const List<BundledLicence> bundledFontLicences = <BundledLicence>[
  (asset: 'assets/fonts/LICENSE-OFL.md', packages: <String>['Inter']),
  (asset: 'assets/fonts/OFL-Archivo.txt', packages: <String>['Archivo']),
  (
    asset: 'assets/fonts/OFL-JetBrainsMono.txt',
    packages: <String>['JetBrains Mono'],
  ),
];

/// The licences of the native code that `flutter_zxing`'s build hook compiles
/// into the app: zxing-cpp (Apache-2.0), the Zint backend and Zueci
/// (BSD-3-Clause, with the MIT notices of the code they embed) and stb_image.
/// The package's own MIT licence reaches the page by itself; these do not.
const List<BundledLicence> bundledNativeLicences = <BundledLicence>[
  (
    asset: 'assets/licenses/zxing-cpp-LICENSE.txt',
    packages: <String>['zxing-cpp'],
  ),
  (asset: 'assets/licenses/zint-LICENSE.txt', packages: <String>['Zint']),
  (asset: 'assets/licenses/zueci-LICENSE.txt', packages: <String>['Zueci']),
  (asset: 'assets/licenses/stb-LICENSE.txt', packages: <String>['stb_image']),
];

/// Adds the licences of the bundled fonts and native code to the registry behind Flutter's
/// licence page. Nothing is read now: the registry calls the loader only when
/// the page is opened, so startup is not slowed down. A file that cannot be
/// read is skipped.
void registerBundledLicences({
  Future<String> Function(String asset) loadString = _loadAsset,
  List<BundledLicence> licences = const <BundledLicence>[
    ...bundledFontLicences,
    ...bundledNativeLicences,
  ],
}) {
  for (final BundledLicence licence in licences) {
    LicenseRegistry.addLicense(() async* {
      final String text;
      try {
        text = await loadString(licence.asset);
      } catch (_) {
        return;
      }
      yield LicenseEntryWithLineBreaks(licence.packages, text);
    });
  }
}

Future<String> _loadAsset(String asset) => rootBundle.loadString(asset);
