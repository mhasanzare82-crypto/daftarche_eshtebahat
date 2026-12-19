import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;

import 'page_layout_engine.dart';

/// Presents one Quill document in page-sized viewports.
///
/// Pagination reads the actual child boxes produced by Quill's RenderEditor.
/// It never probes arbitrary document offsets and never creates split
/// documents, so the controller, Delta, formatting and undo history stay intact.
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
  bool _measureQueued = false;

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

    // RenderEditor exposes one RenderEditableBox per Quill document segment.
    // These boxes already know their absolute document offsets and measured
    // layout sizes. Reading them avoids invalid caret offsets at node edges.
    final measuredBlocks = <MeasuredCaretLine>[];
    final topByStart = <int, double>{};

    for (final child in render.getChildrenAsList()) {
      if (!child.hasSize) continue;

      final node = child.container;
      final start = node.offset;
      final end = start + node.length;
      final top = (child.parentData as BoxParentData).offset.dy;
      final height = child.size.height;

      if (height <= 0) continue;

      measuredBlocks.add(MeasuredCaretLine(
        start: start,
        end: end,
        height: height,
        // A RenderEditableBox is kept as a whole layout segment. This also
        // keeps embeds and block widgets intact rather than cutting through them.
        isAtomic: true,
      ));
      topByStart[start] = top;
    }

    final usablePageHeight = math.max(
      1.0,
      _viewportHeight - (widget.pageMargin * 2),
    ).toDouble();

    final pagination = const PageLayoutEngine().paginateCaretLines(
      lines: measuredBlocks,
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

    final normalizedStarts = starts.isEmpty ? <int>[0] : starts;
    final normalizedOffsets = offsets.isEmpty ? <double>[0] : offsets;

    final selectionOffset = widget.controller.selection.baseOffset;
    var selectedPage = 0;
    for (var index = 0; index < normalizedStarts.length; index++) {
      if (normalizedStarts[index] <= selectionOffset) selectedPage = index;
    }

    final layoutChanged = !_sameOffsets(normalizedStarts, _pageStarts) ||
        !_sameDoubles(normalizedOffsets, _pageScrollOffsets);

    if (layoutChanged || selectedPage != _currentPage) {
      setState(() {
        _pageStarts = List.unmodifiable(normalizedStarts);
        _pageScrollOffsets = List.unmodifiable(normalizedOffsets);
        _currentPage =
            selectedPage.clamp(0, normalizedStarts.length - 1).toInt();
      });

      if (layoutChanged) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _jumpToPage(_currentPage);
        });
      }
    }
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
    final maxExtent = _scrollController.position.maxScrollExtent;
    _scrollController.jumpTo(target.clamp(0.0, maxExtent).toDouble());
  }

  void _changePage(int delta) {
    final next =
        (_currentPage + delta).clamp(0, _pageStarts.length - 1).toInt();
    if (next == _currentPage) return;

    setState(() => _currentPage = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _jumpToPage(next);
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
        const footerHeight = 42.0;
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
                  SizedBox(
                    height: editorHeight,
                    child: quill.QuillEditor.basic(
                      controller: widget.controller,
                      scrollController: _scrollController,
                      config: quill.QuillEditorConfig(
                        editorKey: _editorKey,
                        // User gestures must not move the continuous document freely.
                        // Page changes are driven by the explicit page controls.
                        scrollPhysics: const NeverScrollableScrollPhysics(),
                        padding: EdgeInsets.all(widget.pageMargin),
                        placeholder: 'تایپ را آغاز کنید ...',
                        embedBuilders: widget.embedBuilders,
                      ),
                    ),
                  ),
                  SizedBox(
                    height: footerHeight,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'برگه قبلی',
                          onPressed:
                              _currentPage > 0 ? () => _changePage(-1) : null,
                          icon: const Icon(Icons.chevron_right),
                        ),
                        Text(
                          'برگه ${_currentPage + 1} از ${_pageStarts.length}',
                          textDirection: TextDirection.rtl,
                        ),
                        IconButton(
                          tooltip: 'برگه بعدی',
                          onPressed: _currentPage < _pageStarts.length - 1
                              ? () => _changePage(1)
                              : null,
                          icon: const Icon(Icons.chevron_left),
                        ),
                      ],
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
