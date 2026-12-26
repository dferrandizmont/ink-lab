import 'dart:io';

/// Removes old files staged by share_plus in UUID temporary directories.
final class ShareCacheCleaner {
  /// Uses [directory] as the plugin's temporary root and [clock] as the clock.
  ShareCacheCleaner(this.directory, this.clock);

  /// The temporary root used by the share plugin.
  final Directory directory;

  /// Supplies the current time.
  final DateTime Function() clock;
  static final RegExp _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  /// Best-effort cleanup of identifiable files older than 24 hours.
  Future<void> clean() async {
    try {
      if (await FileSystemEntity.type(directory.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        return;
      }
      await for (final FileSystemEntity entry in directory.list(
        followLinks: false,
      )) {
        try {
          final String folder = entry.path.split(Platform.pathSeparator).last;
          if (!_uuid.hasMatch(folder) ||
              await FileSystemEntity.type(entry.path, followLinks: false) !=
                  FileSystemEntityType.directory) {
            continue;
          }
          bool removed = false;
          await for (final FileSystemEntity item in Directory(
            entry.path,
          ).list(followLinks: false)) {
            try {
              final String name = item.path.split(Platform.pathSeparator).last;
              if (!(name.startsWith('ink-lab-') ||
                  name.endsWith('.inklab-set.json'))) {
                continue;
              }
              if (await FileSystemEntity.type(item.path, followLinks: false) !=
                  FileSystemEntityType.file) {
                continue;
              }
              final FileStat stat = await item.stat();
              if (stat.modified.isBefore(
                clock().subtract(const Duration(hours: 24)),
              )) {
                await File(item.path).delete();
                removed = true;
              }
            } catch (_) {
              /* Cleanup must never prevent sharing. */
            }
          }
          try {
            if (removed) await Directory(entry.path).delete();
          } catch (_) {
            /* Not empty or unavailable. */
          }
        } catch (_) {
          /* An unrelated entry may disappear. */
        }
      }
    } catch (_) {
      /* Cleanup must never prevent sharing. */
    }
  }
}
