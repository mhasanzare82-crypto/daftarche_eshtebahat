import 'package:material_ui/material_ui.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';

import 'package:daftarche_eshtebahat/pagination/paged_quill_editor.dart';

void main() {
  testWidgets('measures pages and navigates the same document with a swipe',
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

    // A horizontal left swipe advances one RTL page without navigation buttons.
    await tester.drag(find.byType(PagedQuillEditor), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.textContaining('برگه 2 از'), findsOneWidget);

    // Footer controls provide a reliable fallback to swipe navigation.
    await tester.tap(find.text('برگه قبلی'));
    await tester.pumpAndSettle();
    expect(find.textContaining('برگه 1 از'), findsOneWidget);
    expect(controller.selection.extentOffset, 0);

    await tester.tap(find.text('برگه بعدی'));
    await tester.pumpAndSettle();
    expect(find.textContaining('برگه 2 از'), findsOneWidget);
    expect(controller.selection.extentOffset, greaterThan(0));

    // The visible editor must move with the page index; changing only the
    // footer label is not sufficient navigation.
    final editorScrollable = tester.widgetList<Scrollable>(
      find.descendant(
        of: find.byType(PagedQuillEditor),
        matching: find.byType(Scrollable),
      ),
    ).first;
    expect(editorScrollable.physics, isA<NeverScrollableScrollPhysics>());
    final scrollableState = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(PagedQuillEditor),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(scrollableState.position.pixels, greaterThan(0));

    // Page navigation must not create a second document/controller.
    expect(controller.document.toPlainText(), contains('شماره 89'));
    controller.dispose();
  });
}
