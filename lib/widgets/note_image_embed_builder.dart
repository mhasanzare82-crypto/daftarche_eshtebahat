import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;

/// Renders note images inside the width allocated by Flutter Quill.
/// Image dimensions are never stored as logical-pixel widths in the document.
class NoteImageEmbedBuilder extends quill.EmbedBuilder {
  const NoteImageEmbedBuilder({this.onImageTap});

  final Future<void> Function(BuildContext, quill.EmbedContext)? onImageTap;

  @override
  String get key => 'image';

  @override
  bool get expanded => true;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final imageData = embedContext.node.value.data;
    if (imageData is! String || imageData.isEmpty) {
      return const _NoteImageFailure(message: 'مسیر تصویر معتبر نیست');
    }

    final imageFile = File(imageData);

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        if (!availableWidth.isFinite || availableWidth <= 0) {
          return const _NoteImageFailure(message: 'عرض قابل نمایش تصویر مشخص نیست');
        }

        final image = Image.file(
          imageFile,
          width: availableWidth,
          cacheWidth: 1080,
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) {
            debugPrint('Note image render failed: $imageData; $error');
            return const _NoteImageFailure(message: 'بارگذاری تصویر ناموفق بود');
          },
        );

        return InteractiveViewer(
          constrained: true,
          clipBehavior: Clip.hardEdge,
          minScale: 1,
          maxScale: 4,
          boundaryMargin: const EdgeInsets.all(24),
          child: SizedBox(
            width: availableWidth,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onImageTap == null
                  ? null
                  : () => onImageTap!(context, embedContext),
              child: image,
            ),
          ),
        );
      },
    );
  }
}

class _NoteImageFailure extends StatelessWidget {
  const _NoteImageFailure({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 120,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.broken_image_outlined, size: 30),
            const SizedBox(height: 6),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
