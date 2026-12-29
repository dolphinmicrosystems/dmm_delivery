import 'package:dmm_delivery/models/auto_deliver.dart';
import 'package:dmm_delivery/settings/cards/auto_deliver_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("the driver's distance wins, then the owner's, then 100 m", () {
    expect(AutoDeliver.resolve(driver: 0, business: 50), 0);
    expect(AutoDeliver.resolve(business: 50), 50);
    expect(AutoDeliver.resolve(), 100);
  });

  test('a value the rules would refuse reads as not set', () {
    expect([for (final raw in [null, -1, 501, '50']) AutoDeliver.parse(raw)], everyElement(isNull));
    expect([for (final raw in [0, 75, 500]) AutoDeliver.parse(raw)], [0, 75, 500]);
  });

  Future<List<int?>> pump(WidgetTester tester, {int? meters, int? business}) async {
    final saved = <int?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AutoDeliverCard(subtitle: '', meters: meters, business: business, onChanged: saved.add),
        ),
      ),
    );
    return saved;
  }

  String selected(WidgetTester tester) => [
    for (final chip in tester.widgetList<ChoiceChip>(find.byType(ChoiceChip)))
      if (chip.selected) (chip.label as Text).data!,
  ].single;

  testWidgets('the owner picks a ready-made distance', (tester) async {
    final saved = await pump(tester, meters: 100);

    expect(selected(tester), '100 m');
    expect(find.textContaining('Same as the business'), findsNothing);
    await tester.tap(find.text('50 m'));
    await tester.tap(find.text('Only that stop'));
    await tester.tap(find.text('100 m')); // Already chosen: nothing to save.
    expect(saved, [50, 0]);
  });

  testWidgets("a driver follows the owner's until they choose, and can go back", (tester) async {
    await pump(tester, business: 50);
    expect(selected(tester), 'Same as the business (50 m)');

    final saved = await pump(tester, meters: 200, business: 50);
    expect(selected(tester), '200 m');
    await tester.tap(find.text('Same as the business (50 m)'));
    expect(saved, [null]);
  });

  testWidgets('a custom distance is typed in, within the limits', (tester) async {
    final saved = await pump(tester, meters: 75);

    expect(selected(tester), 'Custom: 75 m');
    await tester.tap(find.text('Custom: 75 m'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '900');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Enter 0 to 500 metres'), findsOneWidget);
    expect(saved, isEmpty);

    await tester.enterText(find.byType(TextField), '130');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved, [130]);
  });
}
