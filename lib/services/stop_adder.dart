import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/new_stop.dart';
import '../util/app_log.dart';

/// Sends a [NewStop] to the backend and waits for its answer.
///
/// Writes `stop_additions/{id}` and watches that document until the add-stop
/// function (`application/add_stop.py`) writes `added` or `refused` onto it -
/// the same request-and-answer shape as "Start this route today"
/// (route_starter.dart), because the app may not create stops itself.
class StopAdder {
  StopAdder({FirebaseFirestore? firestore}) : _db = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  /// Looking an address up and placing it takes a few seconds; a cold
  /// function start, a few more.
  static const timeout = Duration(seconds: 45);

  Future<StopAdditionResult> add(
    NewStop stop, {
    required String ownerUid,
    required String runId,
    required String requestedBy,
    required List<String> order,
  }) async {
    try {
      final request = await _db.collection('stop_additions').add({
        ...stop.toRequest(ownerUid: ownerUid, runId: runId, requestedBy: requestedBy, order: order),
        'requested_at': FieldValue.serverTimestamp(),
      });
      AppLog.owner('stop addition requested', {'runId': runId, 'placement': stop.placement.wire});
      final answer = await request
          .snapshots()
          .map((snap) => StopAdditionResult.fromAnswer(snap.data()))
          .firstWhere((result) => result != null)
          .timeout(timeout);
      return answer!;
    } on TimeoutException {
      return const StopRefused('No answer yet - check your connection and try again.');
    } on FirebaseException catch (error, stack) {
      AppLog.owner.error('stop addition failed', error, stack);
      return StopRefused(
        error.code == 'permission-denied'
            ? 'Adding stops needs the latest backend rules deployed.'
            : "Couldn't add the stop (${error.code}). Check your connection and try again.",
      );
    }
  }
}
