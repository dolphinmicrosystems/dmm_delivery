import 'package:dmm_delivery/driver/driving/left_stop_card.dart';
import 'package:dmm_delivery/models/run_listing.dart';
import 'package:dmm_delivery/models/run_timing.dart';
import 'package:dmm_delivery/widgets/run_progress_strip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const one = [(id: 'a', name: 'Harbour Glass', items: '2 x Trim 2L')];
  const three = [...one, (id: 'b', name: 'Corner Cafe', items: ''), (id: 'c', name: 'Moray Bakery', items: '')];

  Future<List<String>> pump(
    WidgetTester tester, {
    Duration? countdown = const Duration(seconds: 15),
    List<({String id, String name, String items})> stops = one,
    bool choosing = false,
  }) async {
    final taps = <String>[];
    tester.view
      ..physicalSize = const Size(360, 740)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(child: GestureDetector(onTap: () => taps.add('map'), child: const ColoredBox(color: Colors.grey))),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LeftStopCard(
                  stops: stops,
                  choosing: choosing,
                  notDelivered: const {'b'},
                  onToggle: taps.add,
                  countdown: countdown,
                  onYes: () => taps.add('yes'),
                  onNo: () => taps.add('no'),
                  onPhoto: () => taps.add('photo'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return taps;
  }

  testWidgets('asks without covering the map, with big Yes and No', (tester) async {
    final taps = await pump(tester);

    expect(find.text('Delivered to Harbour Glass?'), findsOneWidget);
    expect(tester.getSize(find.byType(LeftStopCard)).height, lessThan(180));
    await tester.tapAt(const Offset(180, 200));
    await tester.tap(find.text('No'));
    await tester.tap(find.text('Yes'));
    expect(taps, ['map', 'no', 'yes']);
    expect(tester.getSize(find.widgetWithText(FilledButton, 'Yes')).height, greaterThanOrEqualTo(56));
  });

  testWidgets('several stops at one parking spot are one question', (tester) async {
    final taps = await pump(tester, stops: three);

    expect(find.text('Delivered to Harbour Glass and 2 nearby?'), findsOneWidget);
    expect(find.text('Corner Cafe, Moray Bakery'), findsOneWidget);
    await tester.tap(find.text('Not all'));
    await tester.tap(find.text('Yes, all'));
    expect(taps, ['no', 'yes']);
  });

  testWidgets('"Not all" lists them to untick', (tester) async {
    final taps = await pump(tester, stops: three, choosing: true);

    expect([for (final box in tester.widgetList<Checkbox>(find.byType(Checkbox))) box.value], [true, false, true]);
    await tester.tap(find.text('Moray Bakery'));
    await tester.tap(find.text('Done'));
    expect(taps, ['c', 'yes']);
  });

  testWidgets('with a photo required there is no countdown and no plain Yes', (tester) async {
    final taps = await pump(tester, countdown: null);

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Yes'), findsNothing);
    await tester.tap(find.text('Add photo'));
    expect(taps, ['photo']);
  });

  testWidgets('a run on the road in three figures', (tester) async {
    final now = DateTime(2026, 10, 10, 6);
    final run = RunListing.fromMap('r', {
      'delivery_date': '10/10/2026',
      'stop_count': 60,
      'delivered_count': 30,
      'estimated_total_s': 7200,
      'started_at': DateTime(2026, 10, 10, 4, 48),
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RunProgressStrip(
            run: run,
            timing: RunTiming.of(run: run, startTime: '05:00', endTime: '07:00', lastSeen: now, now: now),
            now: now,
          ),
        ),
      ),
    );
    for (final text in ['30 of 60', '1 h 12 min', '7:00 am']) {
      expect(find.text(text), findsOneWidget);
    }
  });
}
