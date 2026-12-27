import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ink_lab/data/artwork_photo_store.dart';

Uint8List _png(int width) => img.encodePng(img.Image(width: width, height: 1));

void main() {
  late Directory directory;
  setUp(() async => directory = await Directory.systemTemp.createTemp());
  tearDown(() => directory.delete(recursive: true));

  test(
    'file references validate names before resolving the directory',
    () async {
      var directoryReads = 0;
      final store = DirectoryArtworkPhotoStore(() {
        directoryReads++;
        return directory;
      });
      expect(await store.photoFile('../image.png'), isNull);
      expect(await store.photoFile(r'folder\image.png'), isNull);
      expect(await store.editablePages().photoFile('image.png'), isNull);
      expect(directoryReads, 0);
      expect(await store.photoFile('missing.png'), isNull);
      await Directory('${directory.path}/folder.png').create();
      expect(await store.photoFile('folder.png'), isNull);
    },
  );

  test(
    'restore, attachment rollback and delete change file identity',
    () async {
      final store = DirectoryArtworkPhotoStore(() => directory);
      const name = 'same.png';
      await store.restore(name, _png(2));
      final original = (await store.photoFile(name))!;
      final originalBytes = await original.file.readAsBytes();
      expect(
        original.file.path,
        '${directory.path}${Platform.pathSeparator}$name',
      );
      expect((await store.photoFile(name))!.generation, original.generation);
      final rollback = (await captureAttachmentRollback(store, name))!;

      final changes = <String>[];
      final watch = store.photoChanges(name).listen(changes.add);
      addTearDown(watch.cancel);
      await store.restore('other.png', _png(1));
      expect(changes, isEmpty);

      await store.restore(name, _png(3));
      final replaced = (await store.photoFile(name))!;
      expect(replaced.generation, isNot(original.generation));
      expect(await replaced.file.readAsBytes(), isNot(originalBytes));

      await rollback();
      final restored = (await store.photoFile(name))!;
      expect(restored.generation, isNot(replaced.generation));
      expect(await restored.file.readAsBytes(), originalBytes);

      await store.delete(name);
      expect(await store.photoFile(name), isNull);
      await store.restore(name, _png(2));
      expect(
        (await store.photoFile(name))!.generation,
        isNot(restored.generation),
      );
      expect(changes, [name, name, name, name]);
    },
  );
}
