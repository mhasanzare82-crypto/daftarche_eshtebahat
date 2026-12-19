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
