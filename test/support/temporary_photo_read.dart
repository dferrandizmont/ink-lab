import 'dart:io';
import 'dart:typed_data';

import 'package:ink_lab/data/data.dart';

final class TemporaryPhotoRead implements ArtworkPhotoStore, StrictPhotoReader {
  final photos = InMemoryArtworkPhotoStore();
  bool failNext = true;

  /// Files that cannot be read for now, however many times it is tried.
  final Set<String> unreadable = <String>{};

  @override
  Future<Uint8List?> readOrThrow(String name) async {
    if (failNext || unreadable.contains(name)) {
      failNext = false;
      throw FileSystemException('temporary read error', name);
    }
    return photos.read(name);
  }

  @override
  Future<Uint8List?> read(String name) async =>
      unreadable.contains(name) ? null : photos.read(name);
  @override
  Future<String> save(Uint8List bytes) => photos.save(bytes);
  @override
  Future<void> restore(String name, Uint8List bytes) =>
      photos.restore(name, bytes);
  @override
  Future<void> delete(String name) => photos.delete(name);
}
