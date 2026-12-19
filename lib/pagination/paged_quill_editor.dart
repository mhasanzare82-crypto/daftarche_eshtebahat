import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;

import 'page_layout_engine.dart';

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
    final document = widget.controller.document;
    final documentLength = document.length;
    final plainText = document.toPlainText();
    final lines = <MeasuredCaretLine>[];

    var lineStart = 0;
    var lineRect = render.getLocalRectForCaret(
      const TextPosition(offset: 0),
    );

    for (var offset = 1; offset <= documentLength; offset++) {
      final rect = render.getLocalRectForCaret(TextPosition(offset: offset));
      if ((rect.top - lineRect.top).abs() > 0.5) {
        final safeEnd = offset.clamp(lineStart + 1, documentLength).toInt();
        final endForText = safeEnd.clamp(0, plainText.length).toInt();
        final startForText = lineStart.clamp(0, endForText).toInt();
        final containsEmbed = plainText
            .substring(startForText, endForText)
            .contains('\uFFFC');
        lines.add(MeasuredCaretLine(
          start: lineStart,
          end: safeEnd,
          height: math.max(rect.top - lineRect.top, lineRect.height).toDouble(),
          isAtomic: containsEmbed,
        ));
        lineStart = offset;
        lineRect = rect;
      }
    }

    if (lineStart <= documentLength) {
      final endForText = documentLength.clamp(0, plainText.length).toInt();
      final startForText = lineStart.clamp(0, endForText).toInt();
      lines.add(MeasuredCaretLine(
        start: lineStart,
        end: documentLength,
        height: math.max(lineRect.height, 1.0).toDouble(),
        isAtomic: plainText.substring(startForText, endForText).contains('\uFFFC'),
      ));
    }

    final usablePageHeight = math.max(
      1.0,
      _viewportHeight - (widget.pageMargin * 2),
    ).toDouble();
    final pagination = const PageLayoutEngine().paginateCaretLines(
      lines: lines,
      pageHeight: usablePageHeight,
    );
    final starts = pagination.pages
        .map((page) => page.fragments.isEmpty ? 0 : page.fragments.first.start)
        .toList();

    final normalizedStarts = starts.isEmpty ? <int>[0] : starts;
    final selectionOffset = widget.controller.selection.baseOffset;
    var selectedPage = 0;
    for (var i = 0; i < normalizedStarts.length; i++) {
      if (normalizedStarts[i] <= selectionOffset) selectedPage = i;
    }

    if (!_sameOffsets(normalizedStarts, _pageStarts)) {
      setState(() {
        _pageStarts = List.unmodifiable(normalizedStarts);
        _currentPage = selectedPage.clamp(0, normalizedStarts.length - 1).toInt();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpToPage(_currentPage);
      });
    } else if (selectedPage != _currentPage) {
      setState(() => _currentPage = selectedPage);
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
