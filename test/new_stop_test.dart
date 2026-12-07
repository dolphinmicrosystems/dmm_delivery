import 'package:dmm_delivery/models/new_stop.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NewStop.error', () {
    test('an address is the one thing required', () {
      expect(const NewStop(address: '  ').error, 'Enter the address to deliver to.');
      expect(const NewStop(address: '18 Orari Street, South Dunedin').error, isNull);
    });

    test('lengths stop where firestore.rules does, so a long field never reads as permission denied', () {
      expect(NewStop(address: 'x' * NewStop.maxAddressLength).error, isNull);
      expect(NewStop(address: 'x' * (NewStop.maxAddressLength + 1)).error, isNotNull);
      expect(NewStop(address: 'a', customerName: 'x' * (NewStop.maxNameLength + 1)).error, isNotNull);
      expect(NewStop(address: 'a', phone: '1' * (NewStop.maxPhoneLength + 1)).error, isNotNull);
      expect(NewStop(address: 'a', instructions: 'x' * (NewStop.maxInstructionsLength + 1)).error, isNotNull);
    });

    test('the limits are the backend\'s (add_stop.py, firestore.rules)', () {
      expect(NewStop.maxAddressLength, 200);
      expect(NewStop.maxNameLength, 120);
      expect(NewStop.maxPhoneLength, 40);
      expect(NewStop.maxInstructionsLength, 1000);
    });
  });

  group('NewStop.toRequest', () {
    Map<String, Object?> request(NewStop stop) =>
        stop.toRequest(ownerUid: 'A', runId: 'run1', requestedBy: 'ownerA', order: const ['s1', 's2']);

    test('carries what the rules accept, trimmed, and leaves out what was left blank', () {
      final sent = request(const NewStop(address: ' 18 Orari Street ', customerName: 'Otago Glass '));

      expect(sent, {
        'owner_uid': 'A',
        'run_id': 'run1',
        'address': '18 Orari Street',
        'customer_name': 'Otago Glass',
        'placement': 'auto',
        'order': ['s1', 's2'],
        'requested_by': 'ownerA',
      });
    });

    test('instructions and phone go with it when given', () {
      final sent = request(const NewStop(address: 'a', phone: '027 455 1234', instructions: 'Side door'));

      expect(sent['phone'], '027 455 1234');
      expect(sent['instructions'], 'Side door');
    });

    test('a chosen place names the stop it follows', () {
      final sent = request(const NewStop(address: 'a', placement: StopPlacement.after, afterStopId: 's2'));

      expect(sent['placement'], 'after');
      expect(sent['after_stop_id'], 's2');
    });

    test('"start of the route" is an explicit null, not a missing field', () {
      final sent = request(const NewStop(address: 'a', placement: StopPlacement.after));

      expect(sent.containsKey('after_stop_id'), isTrue);
      expect(sent['after_stop_id'], isNull);
    });

    test('automatic placement sends no stop to follow', () {
      final sent = request(const NewStop(address: 'a', afterStopId: 's2'));

      expect(sent.containsKey('after_stop_id'), isFalse);
    });

    test('requested_at is left to the service, which stamps the server\'s clock', () {
      expect(request(const NewStop(address: 'a')).containsKey('requested_at'), isFalse);
    });
  });

  group('StopAdditionResult.fromAnswer', () {
    test('no answer yet is null, so the service keeps waiting', () {
      expect(StopAdditionResult.fromAnswer(null), isNull);
      expect(StopAdditionResult.fromAnswer({'owner_uid': 'A'}), isNull);
    });

    test('added: the new stop and where it went in the list sent', () {
      final result = StopAdditionResult.fromAnswer({'status': 'added', 'stop_id': 'new', 'position': 3});

      expect(result, isA<StopAdded>());
      expect((result as StopAdded).stopId, 'new');
      expect(result.position, 3);
    });

    test('refused: the backend\'s reason, shown as it stands', () {
      final result = StopAdditionResult.fromAnswer({
        'status': 'refused',
        'reason': "Couldn't find 12 Nowhere St near the depot.",
      });

      expect((result as StopRefused).reason, "Couldn't find 12 Nowhere St near the depot.");
    });

    test('an added answer with no stop id is treated as a failure, not a crash', () {
      expect(StopAdditionResult.fromAnswer({'status': 'added'}), isA<StopRefused>());
    });
  });
}
