import 'package:flutter/material.dart';

import '../models/delivery_estimate.dart';
import '../models/run_listing.dart';
import '../models/run_time.dart';
import '../models/run_timing.dart';
import '../util/business_clock.dart';
import 'stat_tile.dart';

/// A run on the road in three figures: how many delivered, how long it has
/// taken so far, and when it should be finished.
class RunProgressStrip extends StatelessWidget {
  const RunProgressStrip({super.key, required this.run, required this.timing, required this.now});

  final RunListing run;
  final RunTiming timing;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final started = run.started?.onBusinessClock;
    // At this pace; the schedule's own finish when there is no pace to go by.
    final finish = timing.projectedFinish ?? timing.expectedFinish;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: StatTile(value: '${run.deliveredCount} of ${run.stopCount}', label: 'Delivered'),
        ),
        Expanded(
          child: StatTile(
            value: started == null ? '-' : DeliveryEstimate.format(now.difference(started)),
            label: 'Time taken',
          ),
        ),
        Expanded(
          child: StatTile(
            value: finish == null ? '-' : formatClock(finish.hour, finish.minute),
            label: 'Expected finish',
          ),
        ),
      ],
    );
  }
}
