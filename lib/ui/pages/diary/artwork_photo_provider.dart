import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../data/artwork_photo_store.dart';

/// A file provider keyed by both its path and the bytes saved there.
final class _StoredFileImage extends FileImage {
  _StoredFileImage(PhotoFileReference reference)
    : generation = reference.generation,
      super(reference.file);

  final Object generation;

  @override
  bool operator ==(Object other) =>
      other is _StoredFileImage &&
      other.file.path == file.path &&
      other.generation == generation;

  @override
  int get hashCode => Object.hash(file.path, generation);
}

/// Resolves a photo only for the lifetime of the widget that displays it.
class StoredArtworkPhoto extends StatefulWidget {
  const StoredArtworkPhoto({
    super.key,
    required this.store,
    required this.name,
    required this.readBytes,
    required this.builder,
    this.evictOnDispose = false,
  });

  final ArtworkPhotoStore store;
  final String name;
  final Future<Uint8List?> Function(String) readBytes;
  final Widget Function(BuildContext, ImageProvider?, bool loading) builder;

  /// Full-size viewer images only need to live while their pages are mounted.
  final bool evictOnDispose;

  @override
  State<StoredArtworkPhoto> createState() => _StoredArtworkPhotoState();
}

class _StoredArtworkPhotoState extends State<StoredArtworkPhoto> {
  StreamSubscription<String>? _changes;
  ImageProvider? _image;
  bool _loading = true;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(StoredArtworkPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.store, widget.store) ||
        oldWidget.name != widget.name ||
        oldWidget.readBytes != widget.readBytes) {
      _watch();
    }
  }

  void _watch() {
    unawaited(_changes?.cancel());
    final store = widget.store;
    _changes = store is DirectoryArtworkPhotoStore
        ? store.photoChanges(widget.name).listen((_) => setState(_load))
        : null;
    _load();
  }

  void _load() {
    _releaseImage();
    _loading = true;
    unawaited(_resolve(++_request));
  }

  Future<void> _resolve(int request) async {
    ImageProvider? image;
    try {
      final store = widget.store;
      if (store is ArtworkPhotoFileSource) {
        final reference = await (store as ArtworkPhotoFileSource).photoFile(
          widget.name,
        );
        if (reference != null) image = _StoredFileImage(reference);
      } else {
        final bytes = await widget.readBytes(widget.name);
        if (bytes != null) image = MemoryImage(bytes);
      }
    } catch (_) {
      // The list and the viewer can display an unavailable attachment.
    }
    if (!mounted || request != _request) return;
    setState(() {
      _image = image;
      _loading = false;
    });
  }

  void _releaseImage() {
    final image = _image;
    if (widget.evictOnDispose && image != null) {
      // FileImage and MemoryImage are their own cache keys. Leave any other
      // mounted image streams alone, including the resized thumbnail.
      PaintingBinding.instance.imageCache.evict(image, includeLive: false);
    }
    _image = null;
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    _releaseImage();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _image, _loading);
}
