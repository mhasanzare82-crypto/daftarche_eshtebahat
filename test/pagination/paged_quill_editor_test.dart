import 'package:material_ui/material_ui.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';

import 'package:daftarche_eshtebahat/pagination/paged_quill_editor.dart';

void main() {
  testWidgets('measures multiple pages and navigates the same Quill document',
      (tester) async {
    final document = quill.Document()
      ..insert(
        0,
        List.generate(90, (index) => 'این یک خط آزمایشی شماره $index است.')
            .join('\n'),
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

    // Paged mode must reject user-driven scrolling. Page controls perform
    // programmatic jumps while the document remains a single Quill document.
    final scrollables = tester.widgetList<Scrollable>(find.byType(Scrollable));
    expect(
      scrollables.any((scrollable) =>
          scrollable.physics is NeverScrollableScrollPhysics),
      isTrue,
    );

    final pageLabel = find.textContaining('برگه 1 از');
    expect(pageLabel, findsOneWidget);
    final label = tester.widget<Text>(pageLabel).data!;
    expect(label, isNot('برگه 1 از 1'));

    await tester.tap(find.byTooltip('برگه بعدی'));
    await tester.pumpAndSettle();
    expect(find.textContaining('برگه 2 از'), findsOneWidget);

    // Page navigation must not create a second document/controller.
    expect(controller.document.toPlainText(), contains('شماره 89'));
    controller.dispose();
  });
}
