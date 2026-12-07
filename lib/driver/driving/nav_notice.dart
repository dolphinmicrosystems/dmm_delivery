import '../../models/run_time.dart';
import 'driving_logic.dart';

/// What the navigation notification says while a run is driven - the line
/// the driver reads on the lock screen or over another app, as a navigation
/// app's does:
///
///   with directions   "300 m · Turn left onto Gordon Rd"
///                     "Corner Cafe · 4.0 km · arrive 3:58 pm"
///   without           "Next: Corner Cafe"
///                     "1.2 km north-east · Stop 3 of 73"
///   at the stop       "At Corner Cafe"
///                     "Stop 3 of 73 · 2 × Trim 2L"
///
/// Pure, so it is tested without a phone; BackgroundNavigation shows it.
class NavNotice {
  const NavNotice(this.title, this.text);

  final String title;
  final String text;

  factory NavNotice.of({
    required String stopName,
    required int number,
    required int total,
    required DateTime now,
    bool atStop = false,
    String items = '',
    double? metersToTurn,
    String? instruction,
    double? roadMeters,
    Duration? roadTime,
    double? straightMeters,
    String? direction,
  }) {
    final stopOf = 'Stop $number of $total';
    if (atStop) {
      return NavNotice('At $stopName', [stopOf, if (items.isNotEmpty) items].join(' · '));
    }
    if (metersToTurn != null && instruction != null && instruction.trim().isNotEmpty) {
      final parts = [stopName];
      if (roadMeters != null) parts.add(DrivingLogic.distanceLabel(roadMeters));
      if (roadTime != null) {
        final arrive = now.add(roadTime);
        parts.add('arrive ${formatClock(arrive.hour, arrive.minute)}');
      }
      return NavNotice(
        '${DrivingLogic.distanceLabel(metersToTurn)} · ${instruction.replaceAll('\n', ' ').trim()}',
        parts.join(' · '),
      );
    }
    final where = straightMeters == null
        ? null
        : [DrivingLogic.distanceLabel(straightMeters), ?direction].join(' ');
    return NavNotice('Next: $stopName', [?where, stopOf].join(' · '));
  }

  @override
  bool operator ==(Object other) => other is NavNotice && other.title == title && other.text == text;

  @override
  int get hashCode => Object.hash(title, text);

  @override
  String toString() => 'NavNotice($title | $text)';
}
