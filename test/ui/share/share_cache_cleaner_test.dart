import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/share/share_cache_cleaner.dart';

void main() {
  test(
    'only old identifiable regular files in UUID folders are removed',
    () async {
      final Directory root = await Directory.systemTemp.createTemp(
        'share-clean-test-',
      );
      addTearDown(() => root.delete(recursive: true));
      final Directory stage = await Directory(
        '${root.path}/01234567-89ab-4cde-8abc-0123456789ab',
      ).create();
      final DateTime now = DateTime.utc(2025, 1, 3);
      Future<File> file(String name, DateTime modified) async {
        final File f = await File('${stage.path}/$name').writeAsString('x');
        await f.setLastModified(modified);
        return f;
      }

      final File old = await file(
        'ink-lab-chart.png',
        now.subtract(const Duration(hours: 25)),
      );
      final File set = await file(
        'sample.inklab-set.json',
        now.subtract(const Duration(hours: 25)),
      );
      final File fresh = await file(
        'ink-lab-new.png',
        now.subtract(const Duration(hours: 23)),
      );
      final File other = await file(
        'other.png',
        now.subtract(const Duration(hours: 25)),
      );
      final Directory nonUuid = await Directory('${root.path}/other').create();
      final File outside = await File('${nonUuid.path}/ink-lab-old.png')
          .writeAsString('x');
      await outside.setLastModified(now.subtract(const Duration(days: 3)));
      await ShareCacheCleaner(root, () => now).clean();
      expect(await old.exists(), isFalse);
      expect(await set.exists(), isFalse);
      expect(await fresh.exists(), isTrue);
      expect(await other.exists(), isTrue);
      expect(await outside.exists(), isTrue);
    },
  );
}
