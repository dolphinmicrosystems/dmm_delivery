/// How far around the customer the van stopped for others are marked
/// delivered with it, when the van drives away without them being marked
/// (`StopWatcher`).
///
/// The owner sets it for the business (`business_profile.auto_deliver_meters`);
/// a driver may choose their own (`user_settings.auto_deliver_meters`), which
/// then wins for the runs they drive. The bounds mirror firestore.rules.
class AutoDeliver {
  const AutoDeliver._();

  static const fallbackMeters = 100;
  static const minMeters = 0;
  static const maxMeters = 500;

  /// 0 is the stop itself, with any other order at the same door.
  static const presets = [0, 25, 50, 100, 200];

  /// Null for a value that isn't set, or isn't one the rules would accept.
  static int? parse(Object? raw) {
    final meters = raw is num ? raw.toInt() : null;
    return meters == null || meters < minMeters || meters > maxMeters ? null : meters;
  }

  /// The distance a run is driven with.
  static int resolve({int? driver, int? business}) => driver ?? business ?? fallbackMeters;

  static String label(int meters) => meters == 0 ? 'Only that stop' : '$meters m';
}
