import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;

import 'page_layout_engine.dart';

/// Presents one Quill document in page-sized viewports.
class PagedQuillEditor extends StatefulWidget {
  const PagedQuillEditor({
    super.key,
    required this.controller,
    required this.embedBuilders,
    required this.pageMargin,
  });

  final quill.QuillController controller;
  final List<quill.EmbedBuilder> embedBuilders;
  final double pageMargin;

  @override
  State<PagedQuillEditor> createState() => _PagedQuillEditorState();
}

class _PagedQuillEditorState extends State<PagedQuillEditor> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<quill.EditorState> _editorKey =
      GlobalKey<quill.EditorState>();

  List<int> _pageStarts = const [0];
  List<double> _pageScrollOffsets = const [0];
  int _currentPage = 0;
  double _viewportHeight = 0;
  double _horizontalDragDistance = 0;
  bool _measureQueued = false;
  bool _caretVisibilityQueued = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_scheduleMeasure);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measurePages());
  }

  @override
  void didUpdateWidget(covariant PagedQuillEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_scheduleMeasure);
      widget.controller.addListener(_scheduleMeasure);
    }
    if (oldWidget.pageMargin != widget.pageMargin ||
        oldWidget.embedBuilders != widget.embedBuilders) {
      _scheduleMeasure();
    }
  }

  void _scheduleMeasure() {
    if (_measureQueued || !mounted) return;
    _measureQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureQueued = false;
      if (mounted) _measurePages();
    });
  }

  void _measurePages() {
    final editorState = _editorKey.currentState;
    if (editorState == null || _viewportHeight <= 0) return;

    final render = editorState.renderEditor;
    if (!render.hasSize) return;

    final measuredLines = <MeasuredCaretLine>[];
    final topByStart = <int, double>{};

    // RenderEditor exposes one child per Quill line/block. A paragraph may
    // contain several visual lines, so measure each RenderParagraph line
    // separately instead of treating the complete paragraph as atomic.
    for (final child in render.getChildrenAsList()) {
      if (!child.hasSize) continue;

      final node = child.container;
      final documentStart = node.offset;
      final blockTop = (child.parentData as BoxParentData).offset.dy;
      final blockHeight = child.size.height;
      if (blockHeight <= 0) continue;

      // Quill's text blocks are RenderEditableBox instances rather than
      // RenderParagraph. Sample the laid-out render object vertically and use
      // its line-boundary API to discover each distinct visual line. This
      // measures the actual editor layout (including RTL and mixed scripts)
      // without depending on RenderParagraph-only APIs.
      final discoveredLines = <int, ({int end, double top})>{};
      for (var y = 0.0; y < blockHeight; y += 1.0) {
        final probe = child.getPositionForOffset(
          Offset(child.size.width / 2, y),
        );
        final range = child.getLineBoundary(probe);
        final localStart = range.start.clamp(0, node.length).toInt();
        final localEnd = range.end.clamp(localStart, node.length).toInt();
        if (localEnd <= localStart) continue;
        discoveredLines.putIfAbsent(
          localStart,
          () => (end: localEnd, top: y),
        );
      }

      if (discoveredLines.isNotEmpty) {
        final entries = discoveredLines.entries.toList()
          ..sort((a, b) => a.value.top.compareTo(b.value.top));
        for (var index = 0; index < entries.length; index++) {
          final entry = entries[index];
          final localStart = entry.key;
          final localEnd = entry.value.end;
          final lineBottom = index + 1 < entries.length
              ? entries[index + 1].value.top
              : blockHeight;
          final lineHeight = math.max(1.0, lineBottom - entry.value.top);
          final globalStart = documentStart + localStart;
          final globalEnd = documentStart + localEnd;
          if (globalEnd <= globalStart) continue;
          measuredLines.add(MeasuredCaretLine(
            start: globalStart,
            end: globalEnd,
            height: lineHeight,
          ));
          topByStart[globalStart] = blockTop + entry.value.top;
        }
      } else {
        // Images, embeds and non-text render objects remain indivisible.
        measuredLines.add(MeasuredCaretLine(
          start: documentStart,
          end: documentStart + node.length,
          height: blockHeight,
          isAtomic: true,
        ));
        topByStart[documentStart] = blockTop;
      }
    }

    final usablePageHeight = math.max(
      1.0,
      _viewportHeight - (widget.pageMargin * 2),
    ).toDouble();

    final pagination = const PageLayoutEngine().paginateCaretLines(
      lines: measuredLines,
      pageHeight: usablePageHeight,
    );

    final starts = pagination.pages
        .map((page) => page.fragments.isEmpty ? 0 : page.fragments.first.start)
        .toList();
    final offsets = pagination.pages
        .map((page) => page.fragments.isEmpty
            ? 0.0
            : topByStart[page.fragments.first.start] ?? 0.0)
        .toList();

    // The first viewport is always the beginning of the Quill document.
    // RenderEditableBox can report a non-zero first line boundary for a
    // partially visible RTL paragraph during initial layout; do not let that
    // transient caret hit-test result redefine page one.
    if (starts.isNotEmpty) {
      starts[0] = 0;
      offsets[0] = 0;
    }
    final normalizedStarts = starts.isEmpty ? <int>[0] : starts;
    final normalizedOffsets = offsets.isEmpty ? <double>[0] : offsets;

    final selectionOffset = widget.controller.selection.extentOffset;
    var selectedPage = 0;
    for (var index = 0; index < normalizedStarts.length; index++) {
      if (normalizedStarts[index] <= selectionOffset) selectedPage = index;
    }

    final layoutChanged = !_sameOffsets(normalizedStarts, _pageStarts) ||
        !_sameDoubles(normalizedOffsets, _pageScrollOffsets);
    final nextPage =
        selectedPage.clamp(0, normalizedStarts.length - 1).toInt();

    if (layoutChanged || nextPage != _currentPage) {
      setState(() {
        _pageStarts = List.unmodifiable(normalizedStarts);
        _pageScrollOffsets = List.unmodifiable(normalizedOffsets);
        _currentPage = nextPage;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpToPage(_currentPage);
      });
    }

    _scheduleCaretVisibility();
  }

  bool _sameOffsets(List<int> first, List<int> second) {
    if (first.length != second.length) return false;
    for (var index = 0; index < first.length; index++) {
      if (first[index] != second[index]) return false;
    }
    return true;
  }

  bool _sameDoubles(List<double> first, List<double> second) {
    if (first.length != second.length) return false;
    for (var index = 0; index < first.length; index++) {
      if ((first[index] - second[index]).abs() > 0.5) return false;
    }
    return true;
  }

  void _jumpToPage(int index) {
    if (!_scrollController.hasClients ||
        index < 0 ||
        index >= _pageScrollOffsets.length) {
      return;
    }

    final target = math.max(
      0.0,
      _pageScrollOffsets[index] - widget.pageMargin,
    ).toDouble();
    final position = _scrollController.position;
    _scrollController.jumpTo(
      target.clamp(0.0, position.maxScrollExtent).toDouble(),
    );
  }

  void _scheduleCaretVisibility() {
    if (_caretVisibilityQueued || !mounted) return;
    _caretVisibilityQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _caretVisibilityQueued = false;
      if (mounted) _keepCaretVisible();
    });
  }

  void _keepCaretVisible() {
    if (!_scrollController.hasClients) return;
    final editorState = _editorKey.currentState;
    if (editorState == null) return;

    final render = editorState.renderEditor;
    if (!render.hasSize) return;

    final documentLength = widget.controller.document.length;
    if (documentLength <= 0) return;

    // Query only the active caret offset. Unlike measuring every document
    // offset, this position belongs to the current Quill selection.
    final rawOffset = widget.controller.selection.extentOffset;
    final caretOffset = rawOffset.clamp(0, documentLength - 1).toInt();
    final caretRect = render.getLocalRectForCaret(
      TextPosition(offset: caretOffset),
    );

    final position = _scrollController.position;
    // Caret geometry is in the editor's content coordinates. Convert it
    // to viewport coordinates before deciding whether a scroll is needed.
    final caretTopInViewport = caretRect.top - position.pixels;
    final caretBottomInViewport = caretRect.bottom - position.pixels;
    final visibleTop = widget.pageMargin;
    final visibleBottom = position.viewportDimension - widget.pageMargin;
    var target = position.pixels;

    if (caretBottomInViewport > visibleBottom) {
      target += caretBottomInViewport - visibleBottom;
    } else if (caretTopInViewport < visibleTop) {
      target -= visibleTop - caretTopInViewport;
    } else {
      return;
    }

    _scrollController.jumpTo(
      target.clamp(0.0, position.maxScrollExtent).toDouble(),
    );
  }

  // A horizontal drag recognizer participates in Flutter's gesture arena.
  // It wins against vertical scrolling only for a deliberate horizontal swipe,
  // while taps and long-press text selection remain handled by Quill.
  void _handleHorizontalDragStart(DragStartDetails details) {
    _horizontalDragDistance = 0;
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    _horizontalDragDistance += details.delta.dx;
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    const minimumDistance = 48.0;
    const minimumVelocity = 250.0;
    final distance = _horizontalDragDistance;
    final velocity = details.primaryVelocity ?? 0;
    _horizontalDragDistance = 0;

    if (distance.abs() < minimumDistance &&
        velocity.abs() < minimumVelocity) {
      return;
    }

    // In the RTL notebook, dragging left advances and dragging right returns.
    final direction = distance.abs() >= minimumDistance ? distance : velocity;
    _changePage(direction < 0 ? 1 : -1);
  }

  void _changePage(int delta) {
    final next =
        (_currentPage + delta).clamp(0, _pageStarts.length - 1).toInt();
    if (next == _currentPage) return;

    final destinationOffset = _pageStarts[next]
        .clamp(0, widget.controller.document.length - 1)
        .toInt();
    setState(() => _currentPage = next);

    // Keep the active insertion point on the page the user just opened.
    widget.controller.updateSelection(
      TextSelection.collapsed(offset: destinationOffset),
      quill.ChangeSource.local,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _jumpToPage(next);
        _scheduleCaretVisibility();
      }
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scheduleMeasure);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const footerHeight = 72.0;
        const verticalOuterPadding = 16.0;
        final contentHeight =
            math.max(1.0, constraints.maxHeight - verticalOuterPadding)
                .toDouble();
        final editorHeight =
            math.max(1.0, contentHeight - footerHeight).toDouble();

        if ((_viewportHeight - editorHeight).abs() > 0.5) {
          _viewportHeight = editorHeight;
          _scheduleMeasure();
        }

        return Container(
          color: const Color(0xFFE5E7EB),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: SizedBox(
            height: contentHeight,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xFFFFFEFC),
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: const Color(0xFFD8D8D8)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x22000000),
                    blurRadius: 7,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragStart: _handleHorizontalDragStart,
                      onHorizontalDragUpdate: _handleHorizontalDragUpdate,
                      onHorizontalDragEnd: _handleHorizontalDragEnd,
                      child: quill.QuillEditor.basic(
                        controller: widget.controller,
                        scrollController: _scrollController,
                        config: quill.QuillEditorConfig(
                          editorKey: _editorKey,
                          // Disable manual vertical scrolling while retaining
                          // programmatic caret/page positioning.
                          scrollPhysics: const NeverScrollableScrollPhysics(),
                          padding: EdgeInsets.all(widget.pageMargin),
                          placeholder: 'تایپ را آغاز کنید ...',
                          embedBuilders: widget.embedBuilders,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: footerHeight,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: _currentPage > 0
                                        ? () => _changePage(-1)
                                        : null,
                                    child: const Text('برگه قبلی'),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: _currentPage < _pageStarts.length - 1
                                        ? () => _changePage(1)
                                        : null,
                                    child: const Text('برگه بعدی'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'برگه ${_currentPage + 1} از ${_pageStarts.length}',
                            textDirection: TextDirection.rtl,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
