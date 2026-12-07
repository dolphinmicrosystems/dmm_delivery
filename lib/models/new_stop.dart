/// A stop the owner is adding to a route by hand (the "+" on the review and
/// route screens), before it is sent.
///
/// The app can't create a stop itself - `firestore.rules` refuses it - so this
/// becomes a `stop_additions/{id}` request that the backend's add-stop function
/// answers (`application/add_stop.py`): it finds the address (the drivers' drop
/// point when there is one, else the geocoder near the depot) and places the
/// stop. The stop then stays on the route on every later upload until the
/// owner removes it.
///
/// The length limits mirror `firestore.rules` (stop_additions) and
/// `add_stop.py`, the way `RouteName.maxLength` does: over the limit, the
/// rules answer a bare permission-denied, which reads as a sign-in problem.
class NewStop {
  const NewStop({
    required this.address,
    this.customerName = '',
    this.phone = '',
    this.instructions = '',
    this.placement = StopPlacement.auto,
    this.afterStopId,
  });

  static const maxAddressLength = 200;
  static const maxNameLength = 120;
  static const maxPhoneLength = 40;
  static const maxInstructionsLength = 1000;

  final String address;
  final String customerName;
  final String phone;
  final String instructions;
  final StopPlacement placement;

  /// With [StopPlacement.after]: the stop it follows. Null means first.
  final String? afterStopId;

  /// The first thing wrong with it, worded for the form, or null.
  String? get error {
    final address = this.address.trim();
    if (address.isEmpty) return 'Enter the address to deliver to.';
    if (address.length > maxAddressLength) return 'Keep the address under $maxAddressLength characters.';
    if (customerName.trim().length > maxNameLength) return 'Keep the name under $maxNameLength characters.';
    if (phone.trim().length > maxPhoneLength) return 'Keep the phone number under $maxPhoneLength characters.';
    if (instructions.trim().length > maxInstructionsLength) {
      return 'Keep the instructions under $maxInstructionsLength characters.';
    }
    return null;
  }

  /// The request's fields, apart from `requested_at` (the server's clock,
  /// which only the service can stamp).
  ///
  /// [order] is the stop list exactly as the owner sees it. On the review
  /// screen it can differ from what is saved - drags and removals wait for
  /// Confirm - and the backend places the stop against this list, so the
  /// position it answers with is a position in it.
  Map<String, Object?> toRequest({
    required String ownerUid,
    required String runId,
    required String requestedBy,
    required List<String> order,
  }) {
    String? optional(String value) => value.trim().isEmpty ? null : value.trim();
    return {
      'owner_uid': ownerUid,
      'run_id': runId,
      'address': address.trim(),
      'customer_name': ?optional(customerName),
      'phone': ?optional(phone),
      'instructions': ?optional(instructions),
      'placement': placement.wire,
      if (placement == StopPlacement.after) 'after_stop_id': afterStopId,
      'order': order,
      'requested_by': requestedBy,
    };
  }
}

/// Where the new stop goes in the route.
enum StopPlacement {
  /// Between its nearest neighbours: the least detour, never simply last.
  auto('auto'),

  /// After a stop the owner picks, or first.
  after('after');

  const StopPlacement(this.wire);

  /// The backend's spelling.
  final String wire;
}

/// What the backend answered.
sealed class StopAdditionResult {
  const StopAdditionResult();

  /// Reads the answer written onto the request; null while there is none.
  static StopAdditionResult? fromAnswer(Map<String, dynamic>? data) {
    switch (data?['status']) {
      case 'added':
        final stopId = data!['stop_id'];
        if (stopId is! String) return const StopRefused("The stop was added, but the answer was incomplete.");
        return StopAdded(stopId: stopId, position: (data['position'] as num?)?.toInt() ?? 0);
      case 'refused':
        return StopRefused(data!['reason'] as String? ?? "Couldn't add that stop.");
      default:
        return null;
    }
  }
}

class StopAdded extends StopAdditionResult {
  const StopAdded({required this.stopId, required this.position});

  final String stopId;

  /// Where it went in the list that was sent: 0 is first.
  final int position;
}

class StopRefused extends StopAdditionResult {
  const StopRefused(this.reason);

  final String reason;
}
