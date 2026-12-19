import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daftarche_eshtebahat/pagination/page_layout_engine.dart';

void main() {
  const engine = PageLayoutEngine();

  test('keeps atomic blocks whole and moves them to the next page', () {
    final result = engine.paginate(
      blocks: const [
        MeasuredPaginationBlock(
          id: 'paragraph',
          kind: PaginationBlockKind.paragraph,
          text: 'A short paragraph.',
          style: TextStyle(fontSize: 12),
        ),
        MeasuredPaginationBlock(
          id: 'image',
          kind: PaginationBlockKind.atomic,
          height: 80,
        ),
      ],
      pageHeight: 45,
      textWidth: 240,
    );

    expect(result.pageCount, 2);
    expect(result.pages.last.fragments.single.blockId, 'image');
    expect(result.pages.last.fragments.single.isAtomic, isTrue);
  });


  test('paginates complete render-measured lines without splitting', () {
    final result = engine.paginateCaretLines(
      lines: const [
        MeasuredCaretLine(start: 0, end: 12, height: 20),
        MeasuredCaretLine(start: 12, end: 24, height: 20),
        MeasuredCaretLine(start: 24, end: 25, height: 70, isAtomic: true),
        MeasuredCaretLine(start: 25, end: 36, height: 20),
      ],
      pageHeight: 45,
    );

    expect(result.pageCount, 3);
    expect(result.pages[0].fragments.map((line) => line.start), [0, 12]);
    expect(result.pages[1].fragments.single.start, 24);
    expect(result.pages[1].fragments.single.isAtomic, isTrue);
    expect(result.pages[2].fragments.single.start, 25);
  });

  test('returns one empty page for an empty note', () {
    final result = engine.paginate(
      blocks: const [],
      pageHeight: 500,
      textWidth: 300,
    );
    expect(result.pageCount, 1);
  });

  test('rejects invalid page dimensions', () {
    expect(
      () => engine.paginate(blocks: const [], pageHeight: 0, textWidth: 300),
      throwsArgumentError,
    );
  });
}
