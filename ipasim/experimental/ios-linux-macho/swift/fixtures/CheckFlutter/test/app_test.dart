// The app's own logic, in Flutter's test environment and without a device: `flutter test`. What check.py taps has to be in the tree of semantics.
import 'package:check_flutter/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('everything that check.py does', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(786, 1704);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const CheckApp());
    for (final label in ['CheckFlutter', 'Count 0', 'Add one', 'Nobody', 'Level 50', 'Ask', 'Four squares', 'שלום, 12 תפוחים', 'Show the rows']) {
      expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
    }
    await tester.tap(find.text('Add one'));
    await tester.enterText(find.byType(TextField), 'Ada');
    await tester.pump();
    expect(find.text('Count 1'), findsOneWidget);
    expect(find.text('Hello, Ada'), findsOneWidget);
    await tester.drag(find.byType(Slider), const Offset(100, 0));
    await tester.pumpAndSettle();
    expect(find.text('Level 50'), findsNothing);
    await tester.tap(find.text('Ask'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(find.text('Answer: yes'), findsOneWidget);
    await tester.tap(find.text('Move the bar'));
    await tester.pumpAndSettle();
    expect(find.text('The bar is wide'), findsOneWidget);
    await tester.tap(find.text('Show the rows'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -560));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Row 12'));
    await tester.pumpAndSettle();
    expect(find.text('Chosen: 12'), findsOneWidget);
    semantics.dispose();
  });
}
