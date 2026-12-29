import 'package:dmm_delivery/notifications/live_run_art.dart';
import 'package:dmm_delivery/notifications/live_run_notification.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('the truck moves along the track', () {
    expect(LiveRunArt.truckX(0), 70);
    expect(LiveRunArt.truckX(1), LiveRunArt.width - 70);
    expect(LiveRunArt.truckX(0.5), LiveRunArt.width ~/ 2);
    // Never off either end.
    expect(LiveRunArt.truckX(1.2), LiveRunArt.width - 70);
    expect(LiveRunArt.truckX(-1), 70);
  });

  test('the picture is a PNG of the expected size', () {
    final picture = img.decodePng(LiveRunArt.track(0.4))!;
    expect((picture.width, picture.height), (LiveRunArt.width, LiveRunArt.height));
  });

  test('it sits where the van has got to, or by the deliveries alone from an older backend', () {
    // Push data is all strings. 23 of 60, and half way to the next.
    expect(LiveRunNotification.trackOf({'progress': '23', 'max': '60', 'track': '392'}), 392);
    expect(LiveRunNotification.trackOf({'progress': '30', 'max': '60'}), 500);
    expect(LiveRunNotification.trackOf({'progress': '3', 'max': '60', 'track': '4000'}), 1000);
    expect(LiveRunNotification.trackOf({'progress': '0', 'max': '0'}), isNull);
  });
}
