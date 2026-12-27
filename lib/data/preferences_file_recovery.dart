import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:path_provider/path_provider.dart';

import 'user_data_recovery.dart';

/// Everything that lives in the preferences file.
const Set<UserData> preferencesFileSections = <UserData>{
  UserData.settings,
  UserData.palettes,
  UserData.wishlist,
  UserData.dried,
  UserData.ownColors,
  UserData.markerExtras,
  UserData.swatchPhotos,
  UserData.matchHistory,
  UserData.ideas,
  UserData.aiSettings,
  UserData.chartPrints,
};

/// Android keeps every preference in one DataStore file. When its contents
/// cannot be parsed no key can be read again, so the app could never open.
///
/// Renames that file, so its bytes are kept, and returns true. Any other
/// failure (or platform) returns false and touches nothing: a passing read
/// error must not hide healthy data.
Future<bool> setAsideDamagedPreferences(
  Object error, {
  Future<Directory> Function() directory = getApplicationSupportDirectory,
  bool? android,
}) async {
  if (!(android ?? Platform.isAndroid) || !_isCorrupt(error)) return false;
  return _setAside(directory);
}

/// Some damaged files parse as a file without values. With nothing in the
/// preferences, a file that has bytes is one of those: a healthy empty file
/// has none.
Future<bool> setAsideUnreadPreferences(
  Set<String> keys, {
  Future<Directory> Function() directory = getApplicationSupportDirectory,
  bool? android,
}) async {
  if (!(android ?? Platform.isAndroid) || keys.isNotEmpty) return false;
  return _setAside(directory, onlyWithBytes: true);
}

Future<bool> _setAside(
  Future<Directory> Function() directory, {
  bool onlyWithBytes = false,
}) async {
  try {
    final Directory support = await directory();
    final File file = File(
      '${support.path}/datastore/FlutterSharedPreferences.preferences_pb',
    );
    if (!await file.exists()) return false;
    if (onlyWithBytes && await file.length() == 0) return false;
    final int now = DateTime.now().millisecondsSinceEpoch;
    await file.rename('${file.path}.damaged-$now');
    return true;
  } on Exception {
    return false;
  }
}

/// The plugin sends the class name as the code, which the release build may
/// shorten, and the exception's text, which it does not.
bool _isCorrupt(Object error) =>
    error is PlatformException &&
    (error.code == 'CorruptionException' ||
        (error.message ?? '').contains('CorruptionException') ||
        (error.message ?? '').contains('Unable to parse preferences proto'));
