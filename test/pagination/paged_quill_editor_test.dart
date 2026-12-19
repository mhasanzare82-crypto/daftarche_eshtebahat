import 'package:material_ui/material_ui.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';

import 'package:daftarche_eshtebahat/pagination/paged_quill_editor.dart';

void main() {
  testWidgets('paginates the document with swipe and has no navigation controls',
      (tester) async {
    final document = quill.Document()
      ..insert(
        0,
        List.generate(90, (index) => 'این یک خط آزمایشی شماره $index است.')
            .join('\\n'),
      );
    final controller = quill.QuillController(
      document: document,
      selection: const TextSelection.collapsed(offset: 0),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 320,
            width: 360,
            child: PagedQuillEditor(
              controller: controller,
              embedBuilders: const [],
              pageMargin: 14,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scrollables = tester.widgetList<Scrollable>(find.byType(Scrollable));
    expect(
      scrollables.any((scrollable) =>
          scrollable.physics is NeverScrollableScrollPhysics),
      isTrue,
    );

    // Page controls and page counters are intentionally absent.
    expect(find.text('برگه قبلی'), findsNothing);
    expect(find.text('برگه بعدی'), findsNothing);
    expect(find.textContaining('برگه '), findsNothing);

    // A horizontal left swipe advances one RTL page.
    await tester.drag(find.byType(PagedQuillEditor), const Offset(-120, 0));
    await tester.pumpAndSettle();

    expect(controller.selection.extentOffset, greaterThan(0));
    expect(find.text('برگه قبلی'), findsNothing);
    expect(find.text('برگه بعدی'), findsNothing);
    expect(find.textContaining('برگه '), findsNothing);

    // Pagination must preserve the original Quill document/controller.
    expect(controller.document.toPlainText(), contains('شماره 89'));
    controller.dispose();
  });
}
