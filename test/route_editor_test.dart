import 'package:dmm_delivery/services/route_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RouteEditor.runFields', () {
    test('a removal bumps the revision by one and names the stop for the drivers', () {
      expect(RouteEditor.runFields(3, RouteChange.removed, stopId: 's1'), {
        'order_revision': 4,
        'order_source': 'owner',
        'last_change': {'kind': 'removed', 'stop_id': 's1', 'revision': 4},
      });
    });

    test('Undo says the stop is back on', () {
      final change = RouteEditor.runFields(4, RouteChange.restored, stopId: 's1')['last_change'] as Map;
      expect(change['kind'], 'restored');
      expect(change['revision'], 5);
    });

    test('a reorder names no stop, so the drivers hear only that the route changed', () {
      expect(RouteEditor.runFields(0, RouteChange.reordered)['last_change'], {'kind': 'reordered', 'revision': 1});
    });

    test('the change always carries the new revision: the backend ignores one that does not', () {
      for (final change in RouteChange.values) {
        final fields = RouteEditor.runFields(7, change, stopId: 'x');
        expect((fields['last_change'] as Map)['revision'], fields['order_revision']);
      }
    });

    test('the kinds are the ones firestore.rules accepts from the app (never "added")', () {
      expect(RouteChange.values.map((c) => c.wire), ['reordered', 'removed', 'restored']);
    });
  });
}
