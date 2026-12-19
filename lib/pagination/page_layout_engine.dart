import 'dart:math' as math;
import 'package:flutter/painting.dart';

/// A content block measured by Flutter using the same width and text style
/// as the editor. Text may split only at laid-out line boundaries; embeds,
/// images, rules and other atomic blocks are moved intact to the next page.
enum PaginationBlockKind { paragraph, atomic }

class MeasuredPaginationBlock {
  const MeasuredPaginationBlock({
    required this.id,
    required this.kind,
    this.text = '',
    this.height = 0,
    this.style = const TextStyle(fontSize: 16, height: 1.45),
    this.spacingAfter = 0,
  });

  final String id;
  final PaginationBlockKind kind;
  final String text;
  final double height;
  final TextStyle style;
  final double spacingAfter;
}

class PaginationFragment {
  const PaginationFragment({
    required this.blockId,
    required this.start,
    required this.end,
    required this.height,
    required this.isAtomic,
  });

  final String blockId;
  final int start;
  final int end;
  final double height;
  final bool isAtomic;
}

class PaginationPage {
  const PaginationPage(this.fragments, this.usedHeight);
  final List<PaginationFragment> fragments;
  final double usedHeight;
}

class PaginationResult {
  const PaginationResult(this.pages);
  final List<PaginationPage> pages;
  int get pageCount => pages.length;
}

/// Layout engine. It consumes real Flutter-measured dimensions; it never
/// estimates page count from word or image totals.
class PageLayoutEngine {
  const PageLayoutEngine();

  PaginationResult paginate({
    required List<MeasuredPaginationBlock> blocks,
    required double pageHeight,
    required double textWidth,
    TextDirection textDirection = TextDirection.rtl,
    TextScaler textScaler = TextScaler.noScaling,
    double pageSpacing = 0,
  }) {
    if (!pageHeight.isFinite || pageHeight <= 0) {
      throw ArgumentError.value(pageHeight, 'pageHeight');
    }
    if (!textWidth.isFinite || textWidth <= 0) {
      throw ArgumentError.value(textWidth, 'textWidth');
    }

    final pages = <PaginationPage>[];
    var fragments = <PaginationFragment>[];
    var used = 0.0;

    void finishPage() {
      if (fragments.isEmpty) return;
      pages.add(PaginationPage(List.unmodifiable(fragments), used));
      fragments = <PaginationFragment>[];
      used = 0;
    }

    void ensureRoom(double height) {
      if (used > 0 && used + height > pageHeight) finishPage();
    }

    for (final block in blocks) {
      if (block.kind == PaginationBlockKind.atomic) {
        final blockHeight = math.max(0, block.height);
        ensureRoom(blockHeight);
        // An object taller than a page is kept intact on its own overflowing
        // page. It is never split and the loop always advances.
        fragments.add(PaginationFragment(
          blockId: block.id,
          start: 0,
          end: 1,
          height: blockHeight,
          isAtomic: true,
        ));
        used += blockHeight + block.spacingAfter;
        continue;
      }

      if (block.text.isEmpty) {
        if (block.spacingAfter > 0) {
          ensureRoom(block.spacingAfter);
          used += block.spacingAfter;
        }
        continue;
      }

      final painter = TextPainter(
        text: TextSpan(text: block.text, style: block.style),
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout(maxWidth: textWidth);

      final lines = painter.computeLineMetrics();
      if (lines.isEmpty) {
        painter.dispose();
        continue;
      }

      var lineStart = 0;
      var fragmentStart = 0;
      var fragmentHeight = 0.0;

      for (var index = 0; index < lines.length; index++) {
        final line = lines[index];
        final lineEnd = index + 1 < lines.length
            ? lines[index + 1].hardBreak
                ? lines[index + 1].baseline.toInt()
                : _lineEndOffset(painter, index)
            : block.text.length;

        // LineMetrics does not expose source offsets. Use the line's
        // position to recover a stable UTF-16 boundary from TextPainter.
        final startOffset = _lineStartOffset(painter, index);
        final endOffset = index + 1 == lines.length
            ? block.text.length
            : _lineStartOffset(painter, index + 1);
        final safeStart = math.max(lineStart, startOffset);
        final safeEnd = math.max(safeStart, endOffset);
        final lineHeight = line.height;

        if (fragmentHeight > 0 && used + fragmentHeight + lineHeight > pageHeight) {
          fragments.add(PaginationFragment(
            blockId: block.id,
            start: fragmentStart,
            end: safeStart,
            height: fragmentHeight,
            isAtomic: false,
          ));
          used += fragmentHeight;
          finishPage();
          fragmentStart = safeStart;
          fragmentHeight = 0;
        } else if (fragmentHeight == 0 && used > 0 && used + lineHeight > pageHeight) {
          finishPage();
          fragmentStart = safeStart;
        }

        fragmentHeight += lineHeight;
        lineStart = safeEnd;
      }

      if (fragmentHeight > 0) {
        ensureRoom(fragmentHeight);
        fragments.add(PaginationFragment(
          blockId: block.id,
          start: fragmentStart,
          end: block.text.length,
          height: fragmentHeight,
          isAtomic: false,
        ));
        used += fragmentHeight;
      }

      painter.dispose();
      if (block.spacingAfter > 0) {
        ensureRoom(block.spacingAfter);
        used += block.spacingAfter;
      }
    }

    finishPage();
    if (pages.isEmpty) pages.add(const PaginationPage([], 0));
    return PaginationResult(List.unmodifiable(pages));
  }

  // TextPainter's line boundary APIs are version-dependent. The caret APIs
  // return UTF-16 offsets and correctly account for RTL and mixed scripts.
  int _lineStartOffset(TextPainter painter, int lineIndex) {
    final metrics = painter.computeLineMetrics();
    final target = metrics[lineIndex];
    final position = painter.getPositionForOffset(Offset(
      painter.textDirection == TextDirection.rtl ? painter.width : 0,
      target.baseline - target.height / 2,
    ));
    return position.offset.clamp(0, painter.text?.toPlainText().length ?? 0);
  }

  int _lineEndOffset(TextPainter painter, int lineIndex) =>
      _lineStartOffset(painter, lineIndex + 1);
}
