import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;

/// A single Quill document presented through a page-sized viewport.
/// The document/controller are never split; page boundaries are measured from
/// Quill's laid-out render object so formatting and embeds remain in one Delta.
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
    final renderState = _editorKey.currentState;
    if (renderState == null || _viewportHeight <= 0) return;

    final render = renderState.renderEditor;
    final documentLength = widget.controller.document.length;
    final pageHeight = math.max(1.0, _viewportHeight).toDouble();
    final starts = <int>[0];
    var pageStartOffset = 0;
    var pageStartRect = render.getLocalRectForCaret(
      const TextPosition(offset: 0),
    );
    var offset = 1;

    // Measure real caret geometry from the mounted Quill render tree. A page
    // starts at the first complete visual line that would cross the page edge.
    while (offset <= documentLength && starts.length < 10000) {
      final rect = render.getLocalRectForCaret(TextPosition(offset: offset));
      final boundary = pageStartRect.top + pageHeight;
      if (rect.bottom > boundary && offset > pageStartOffset) {
        var lineStart = offset;
        final lineTop = rect.top;
        while (lineStart > pageStartOffset) {
          final previous = render.getLocalRectForCaret(
            TextPosition(offset: lineStart - 1),
          );
          if ((previous.top - lineTop).abs() > 0.5) break;
          lineStart--;
        }

        // If a line/block itself is taller than a page, allow it to occupy
        // one page rather than creating a non-advancing pagination loop.
        if (lineStart <= pageStartOffset) {
          lineStart = offset;
        }
        if (lineStart > pageStartOffset) {
          starts.add(lineStart);
          pageStartOffset = lineStart;
          pageStartRect = render.getLocalRectForCaret(
            TextPosition(offset: lineStart),
          );
          offset = lineStart + 1;
          continue;
        }
      }
      offset++;
    }

    if (starts.length != _pageStarts.length ||
        !_sameOffsets(starts, _pageStarts)) {
      final selectionOffset = widget.controller.selection.baseOffset;
      var selectedPage = 0;
      for (var i = 0; i < starts.length; i++) {
        if (starts[i] <= selectionOffset) selectedPage = i;
      }
      setState(() {
        _pageStarts = List.unmodifiable(starts);
        _currentPage = selectedPage.clamp(0, starts.length - 1).toInt();
      });
      _jumpToPage(_currentPage, render);
    } else {
      final selectionOffset = widget.controller.selection.baseOffset;
      var selectedPage = 0;
      for (var i = 0; i < starts.length; i++) {
        if (starts[i] <= selectionOffset) selectedPage = i;
      }
      if (selectedPage != _currentPage) {
        setState(() => _currentPage = selectedPage);
      }
    }
  }

  bool _sameOffsets(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _jumpToPage(int index, [dynamic renderOverride]) {
    if (!_scrollController.hasClients || index < 0 ||
        index >= _pageStarts.length) return;
    final render = renderOverride ?? _editorKey.currentState?.renderEditor;
    if (render == null) return;
    final rect = render.getLocalRectForCaret(
      TextPosition(offset: _pageStarts[index]),
    );
    final target = math.max(0.0, rect.top - widget.pageMargin).toDouble();
    final maxExtent = _scrollController.position.maxScrollExtent;
    _scrollController.jumpTo(target.clamp(0.0, maxExtent).toDouble());
  }

  void _changePage(int delta) {
    final next = (_currentPage + delta).clamp(0, _pageStarts.length - 1).toInt();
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
        final footerHeight = 42.0;
        final double editorHeight = math.max(1.0, constraints.maxHeight - footerHeight).toDouble();
        if ((_viewportHeight - editorHeight).abs() > 0.5) {
          _viewportHeight = editorHeight;
          _scheduleMeasure();
        }
        return Container(
          color: const Color(0xFFE5E7EB),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
                        onPressed: _currentPage > 0
                            ? () => _changePage(-1)
                            : null,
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
        );
      },
    );
  }
}
