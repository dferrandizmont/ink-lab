import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../data/artwork_photo_store.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/ink_button.dart';
import 'artwork_photo_provider.dart';

/// The photos of an entry at full screen: swipe between them, pinch to zoom,
/// close with the button or the back gesture. Stored photos load page by page.
class ArtworkPhotoViewer extends StatefulWidget {
  const ArtworkPhotoViewer({
    super.key,
    required this.photos,
    this.initialIndex = 0,
  }) : _names = const [],
       _store = null,
       _readBytes = null;

  const ArtworkPhotoViewer._stored(
    this._names,
    this._store,
    this._readBytes, {
    required this.initialIndex,
  }) : photos = const [];

  /// Key of the page, handy for tests.
  static const Key pageKey = Key('diary-photo-viewer');

  final List<Uint8List> photos;
  final int initialIndex;
  final List<String> _names;
  final ArtworkPhotoStore? _store;
  final Future<Uint8List?> Function(String)? _readBytes;

  int get _photoCount => _store == null ? photos.length : _names.length;

  /// Opens the viewer on top of the current page.
  static Future<void> open(
    BuildContext context, {
    required List<Uint8List> photos,
    int initialIndex = 0,
  }) {
    if (photos.isEmpty) return Future<void>.value();
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (BuildContext context) =>
            ArtworkPhotoViewer(photos: photos, initialIndex: initialIndex),
      ),
    );
  }

  /// Opens stored photos in entry order, starting at [selectedName].
  static Future<void> openStored(
    BuildContext context, {
    required List<String> names,
    required String selectedName,
    required ArtworkPhotoStore store,
    required Future<Uint8List?> Function(String) readBytes,
  }) async {
    var available = List<String>.of(names, growable: false);
    if (store is DirectoryArtworkPhotoStore) {
      final exists = await Future.wait(available.map(store.photoExists));
      available = [
        for (var index = 0; index < available.length; index++)
          if (exists[index]) available[index],
      ];
    }
    if (available.isEmpty || !context.mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (context) => ArtworkPhotoViewer._stored(
          available,
          store,
          readBytes,
          initialIndex: available.indexOf(selectedName),
        ),
      ),
    );
  }

  @override
  State<ArtworkPhotoViewer> createState() => _ArtworkPhotoViewerState();
}

class _ArtworkPhotoViewerState extends State<ArtworkPhotoViewer> {
  late final PageController _controller = PageController(initialPage: _index);
  late int _index = widget.initialIndex.clamp(0, widget._photoCount - 1);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _photo(BuildContext context, int index) {
    final label = context.l10n.diaryPhotoSemantic(
      index + 1,
      widget._photoCount,
    );
    final store = widget._store;
    if (store == null) {
      return Image.memory(
        widget.photos[index],
        fit: BoxFit.contain,
        semanticLabel: label,
      );
    }
    final name = widget._names[index];
    final unavailable = Semantics(
      image: true,
      label: label,
      child: const InkIcon(InkIcons.image, color: Colors.white),
    );
    return StoredArtworkPhoto(
      key: ValueKey<String>(name),
      store: store,
      name: name,
      readBytes: widget._readBytes!,
      evictOnDispose: true,
      builder: (context, image, loading) {
        if (image == null) {
          return loading ? const SizedBox.shrink() : unavailable;
        }
        return Image(
          image: image,
          fit: BoxFit.contain,
          semanticLabel: label,
          errorBuilder: (context, error, stackTrace) => unavailable,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final int total = widget._photoCount;
    final String position = context.l10n.diaryPhotoSemantic(_index + 1, total);
    return Scaffold(
      key: ArtworkPhotoViewer.pageKey,
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: <Widget>[
            PageView.builder(
              controller: _controller,
              itemCount: total,
              onPageChanged: (int index) => setState(() => _index = index),
              itemBuilder: (BuildContext context, int index) =>
                  InteractiveViewer(
                    maxScale: 5,
                    child: Center(child: _photo(context, index)),
                  ),
            ),
            Positioned(
              top: InkSpacing.s8,
              right: InkSpacing.s8,
              child: InkIconButton(
                key: const ValueKey<String>('diary-photo-close'),
                icon: InkIcons.x,
                tooltip: context.l10n.commonClose,
                color: Colors.white,
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
            if (total > 1)
              Positioned(
                left: 0,
                right: 0,
                bottom: InkSpacing.block,
                child: Center(
                  child: Text(
                    position,
                    key: const ValueKey<String>('diary-photo-position'),
                    style: AppTypography.data.copyWith(color: Colors.white),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
