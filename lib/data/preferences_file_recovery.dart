import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:path_provider/path_provider.dart';

import 'artwork_diary_storage.dart';
import 'blend_recipe_repository.dart';
import 'custom_marker_repository.dart';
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

/// Whether the preferences file is there without a single byte although the
/// app has been used. A healthy store without values is an empty file too, so
/// only the user's own documents and photos tell the two apart: a first start
/// writes none of them, and by the time they exist there are preferences.
///
/// Nothing is set aside: there is nothing to keep.
Future<bool> preferencesEmptiedAfterUse(
  Set<String> keys, {
  Future<Directory> Function() directory = getApplicationSupportDirectory,
  Future<Directory> Function() documents = artworkDocumentsDirectory,
  bool? android,
}) async {
  if (!(android ?? Platform.isAndroid) || keys.isNotEmpty) return false;
  try {
    final File file = await _preferencesFile(directory);
    if (!await file.exists() || await file.length() != 0) return false;
    final Directory own = await documents();
    for (final String name in const <String>[
      FileArtworkDiaryStorage.fileName,
      StoredBlendRecipeRepository.fileName,
      FileCustomCatalogStorage.fileName,
    ]) {
      if (await File('${own.path}/$name').exists()) return true;
    }
    final Directory photos = Directory('${own.path}/$artworkPhotosFolder');
    return await photos.exists() &&
        await photos.list(recursive: true).any((entry) => entry is File);
  } on Exception {
    return false;
  }
}

/// iOS deletes a preferences file it cannot parse before any Dart code runs.
/// `ios/Runner/main.swift` renames it first, next to the original, to
/// `<bundle id>.plist.damaged-<ms>`. This says whether such a copy is there.
///
/// Call it only when none of the app's keys was found: the copy stays for
/// good, and [UserDataRecovery.rememberSetAside] keeps the notice pending.
Future<bool> iosPreferencesSetAside({
  Future<Directory> Function() library = getLibraryDirectory,
  bool? ios,
}) async {
  if (!(ios ?? Platform.isIOS)) return false;
  try {
    final Directory folder = Directory('${(await library()).path}/Preferences');
    if (!await folder.exists()) return false;
    return await folder.list().any(
      (FileSystemEntity entry) =>
          entry is File && _iosCopy.hasMatch(entry.uri.pathSegments.last),
    );
  } on Exception {
    return false;
  }
}

final RegExp _iosCopy = RegExp(r'\.plist\.damaged-\d+$');

Future<File> _preferencesFile(Future<Directory> Function() directory) async =>
    File(
      '${(await directory()).path}/datastore/'
      'FlutterSharedPreferences.preferences_pb',
    );

Future<bool> _setAside(
  Future<Directory> Function() directory, {
  bool onlyWithBytes = false,
}) async {
  try {
    final File file = await _preferencesFile(directory);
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
