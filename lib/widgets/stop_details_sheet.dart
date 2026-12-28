import 'package:flutter/material.dart';

import '../models/run_stop.dart';
import '../models/run_time.dart';
import '../theme/app_colors.dart';
import 'drop_off_photo.dart';
import 'photo_viewer.dart';
import 'pod_photo.dart';

/// One stop, read-only: who, where, what to deliver, the instructions and the
/// owner's photo of where to leave it ([placePhotoUrl]) - and, once delivered,
/// when and the driver's photo ([photoUrl]). Opened by tapping a stop on a
/// driver's map or list. [actionLabel] / [onAction] add one button at the
/// bottom (the driving screen's "Go here next"); the sheet closes first.
Future<void> showStopDetails(
  BuildContext context, {
  required int number,
  required String customerName,
  required String address,
  List<StopItem> items = const [],
  String? instructions,
  String? placePhotoUrl,
  String? phone,
  DateTime? deliveredAt,
  String? photoUrl,
  String? deliveryNote,
  String? missingItemsNote,
  String? actionLabel,
  VoidCallback? onAction,
  IconData actionIcon = Icons.navigation_rounded,
}) {
  final caption = customerName.isEmpty ? address : customerName;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Colors.white,
    builder: (sheetContext) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.8),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text('Stop $number', style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
            const SizedBox(height: 2),
            Text(customerName, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(address, style: const TextStyle(fontSize: 14, color: AppColors.inkMuted)),
            if (phone != null && phone.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(phone, style: const TextStyle(fontSize: 14)),
            ],
            const SizedBox(height: 16),
            const Text('Deliver', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            if (items.isEmpty)
              Text(
                missingItemsNote ?? 'Nothing listed for this stop.',
                style: const TextStyle(fontSize: 13, color: AppColors.inkMuted),
              )
            else
              for (final item in items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(item.label, style: const TextStyle(fontSize: 15)),
                ),
            if (instructions != null && instructions.trim().isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text('Instructions', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(instructions.trim(), style: const TextStyle(fontSize: 15, height: 1.4)),
            ],
            if (placePhotoUrl != null) ...[
              const SizedBox(height: 16),
              const Text('Where to leave it', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              DropOffPhoto(url: placePhotoUrl, caption: caption),
            ],
            if (deliveredAt != null) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  const Icon(Icons.check_circle_rounded, color: AppColors.success, size: 18),
                  const SizedBox(width: 6),
                  Text(
                    'Delivered ${formatClock(deliveredAt.hour, deliveredAt.minute)}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ],
            // How, when it wasn't a tap at the door: "Marked delivered
            // automatically after driving away".
            if (deliveredAt != null && deliveryNote != null && deliveryNote.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(deliveryNote.trim(), style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
            ],
            if (deliveredAt != null && photoUrl == null) ...[
              const SizedBox(height: 4),
              const Text('No photo was taken.', style: TextStyle(fontSize: 13, color: AppColors.inkMuted)),
            ],
            if (photoUrl != null) ...[
              const SizedBox(height: 12),
              GestureDetector(
                onTap: () => openPhoto(sheetContext, url: photoUrl, caption: caption),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: AspectRatio(
                    aspectRatio: 4 / 3,
                    child: PodPhoto(url: photoUrl, fit: BoxFit.cover),
                  ),
                ),
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: () {
                  Navigator.of(sheetContext).pop();
                  onAction();
                },
                icon: Icon(actionIcon),
                label: Text(actionLabel),
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
