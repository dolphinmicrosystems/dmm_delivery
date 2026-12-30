import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/auto_deliver.dart';
import '../../theme/app_colors.dart';
import '../../widgets/surface_card.dart';

/// How far around a stop others are marked delivered with it: ready-made
/// distances, or one typed in. The owner's Settings and the driver's both use
/// it; the driver's also offers [business], the owner's distance, as the
/// choice of not choosing.
class AutoDeliverCard extends StatelessWidget {
  const AutoDeliverCard({
    super.key,
    required this.subtitle,
    required this.meters,
    required this.onChanged,
    this.business,
  });

  final String subtitle;

  /// Null on the driver's card while they follow [business].
  final int? meters;

  /// The owner's distance, on the driver's card only.
  final int? business;

  /// Null while the setting is still loading. Called with null for "Same as
  /// the business".
  final void Function(int? meters)? onChanged;

  @override
  Widget build(BuildContext context) {
    final owners = business, chosen = meters, change = onChanged;
    final custom = chosen != null && !AutoDeliver.presets.contains(chosen);

    Widget chip(String label, {required bool selected, required VoidCallback onTap}) => ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: change == null ? null : (_) => onTap(),
    );

    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Mark nearby stops automatically',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(subtitle, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted, height: 1.4)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (owners != null)
                chip(
                  'Same as the business (${AutoDeliver.label(owners)})',
                  selected: chosen == null,
                  onTap: () {
                    if (chosen != null) change!(null);
                  },
                ),
              for (final preset in AutoDeliver.presets)
                chip(
                  AutoDeliver.label(preset),
                  selected: preset == chosen,
                  onTap: () {
                    if (preset != chosen) change!(preset);
                  },
                ),
              chip(
                custom ? 'Custom: ${AutoDeliver.label(chosen)}' : 'Custom',
                selected: custom,
                onTap: () async {
                  final typed = await showDialog<int>(
                    context: context,
                    builder: (_) => _DistanceDialog(initial: custom ? chosen : null),
                  );
                  if (typed != null && typed != chosen) change!(typed);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DistanceDialog extends StatefulWidget {
  const _DistanceDialog({this.initial});

  final int? initial;

  @override
  State<_DistanceDialog> createState() => _DistanceDialogState();
}

class _DistanceDialogState extends State<_DistanceDialog> {
  late final _text = TextEditingController(text: widget.initial?.toString());
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final meters = AutoDeliver.parse(int.tryParse(_text.text));
    if (meters != null) return Navigator.pop(context, meters);
    setState(() => _error = 'Enter ${AutoDeliver.minMeters} to ${AutoDeliver.maxMeters} metres');
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Custom distance'),
    content: TextField(
      controller: _text,
      autofocus: true,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(
        suffixText: 'metres',
        helperText: 'Up to ${AutoDeliver.maxMeters}',
        errorText: _error,
      ),
      onSubmitted: (_) => _save(),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}
