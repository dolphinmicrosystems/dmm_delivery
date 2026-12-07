import 'package:flutter/material.dart';

import '../models/new_stop.dart';
import '../models/run_stop.dart';
import '../services/stop_adder.dart';
import '../state/auth_state.dart';
import '../theme/app_colors.dart';
import 'primary_button.dart';

/// The "+" on the review screen and the route screen: a new delivery, its
/// instructions, and where it goes in the route.
///
/// [stops] is the route exactly as the owner sees it, in order. The backend
/// places the stop against that list and answers with its position in it.
/// Resolves to the added stop, or null when the owner backs out.
Future<StopAdded?> showAddStopSheet(
  BuildContext context, {
  required AuthState authState,
  required String runId,
  required List<RunStop> stops,
}) {
  return showModalBottomSheet<StopAdded>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _AddStopSheet(authState: authState, runId: runId, stops: stops),
  );
}

class _AddStopSheet extends StatefulWidget {
  const _AddStopSheet({required this.authState, required this.runId, required this.stops});

  final AuthState authState;
  final String runId;
  final List<RunStop> stops;

  @override
  State<_AddStopSheet> createState() => _AddStopSheetState();
}

class _AddStopSheetState extends State<_AddStopSheet> {
  final _address = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _instructions = TextEditingController();
  StopPlacement _placement = StopPlacement.auto;

  /// With "Choose": the stop it follows. Null is the start of the route.
  String? _afterStopId;

  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // "After the last stop" is the likeliest manual choice to start from: the
    // owner then moves it up the list if it belongs earlier.
    _afterStopId = widget.stops.isEmpty ? null : widget.stops.last.id;
  }

  @override
  void dispose() {
    _address.dispose();
    _name.dispose();
    _phone.dispose();
    _instructions.dispose();
    super.dispose();
  }

  NewStop get _stop => NewStop(
        address: _address.text,
        customerName: _name.text,
        phone: _phone.text,
        instructions: _instructions.text,
        placement: _placement,
        afterStopId: _afterStopId,
      );

  Future<void> _send() async {
    final stop = _stop;
    final problem = stop.error;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final uid = widget.authState.user?.uid, ownerUid = widget.authState.ownerUid;
    if (uid == null || ownerUid == null) return;

    setState(() {
      _sending = true;
      _error = null;
    });
    final result = await StopAdder().add(
      stop,
      ownerUid: ownerUid,
      runId: widget.runId,
      requestedBy: uid,
      order: [for (final s in widget.stops) s.id],
    );
    if (!mounted) return;
    switch (result) {
      case StopAdded():
        Navigator.of(context).pop(result);
      case StopRefused(:final reason):
        // Stay open with everything typed still there: the usual fix is one
        // word of the address.
        setState(() {
          _sending = false;
          _error = reason;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Add a stop', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            const Text(
              'It stays on this route on future run sheets until you remove it.',
              style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _address,
              enabled: !_sending,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              maxLength: NewStop.maxAddressLength,
              decoration: const InputDecoration(
                labelText: 'Address',
                hintText: 'e.g. 12 Gordon Rd, Mosgiel',
                prefixIcon: Icon(Icons.place_outlined),
                border: OutlineInputBorder(),
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              enabled: !_sending,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              maxLength: NewStop.maxNameLength,
              decoration: const InputDecoration(
                labelText: 'Customer or business (optional)',
                prefixIcon: Icon(Icons.storefront_outlined),
                border: OutlineInputBorder(),
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _phone,
              enabled: !_sending,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              maxLength: NewStop.maxPhoneLength,
              decoration: const InputDecoration(
                labelText: 'Phone (optional)',
                prefixIcon: Icon(Icons.call_outlined),
                border: OutlineInputBorder(),
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _instructions,
              enabled: !_sending,
              minLines: 2,
              maxLines: 4,
              maxLength: NewStop.maxInstructionsLength,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Delivery instructions (optional)',
                hintText: 'e.g. Leave at the side door, ring bell',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
                counterText: '',
              ),
            ),
            const SizedBox(height: 20),
            const Text('Where in the route', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            SegmentedButton<StopPlacement>(
              segments: const [
                ButtonSegment(
                  value: StopPlacement.auto,
                  icon: Icon(Icons.auto_awesome_outlined),
                  label: Text('Automatic'),
                ),
                ButtonSegment(
                  value: StopPlacement.after,
                  icon: Icon(Icons.format_list_numbered_rounded),
                  label: Text("I'll choose"),
                ),
              ],
              selected: {_placement},
              onSelectionChanged: _sending ? null : (picked) => setState(() => _placement = picked.first),
            ),
            const SizedBox(height: 10),
            if (_placement == StopPlacement.auto)
              const Text(
                "Placed between its nearest stops. Its pin is the drivers' usual drop point for that "
                'address when there is one, otherwise the address found on the map.',
                style: TextStyle(fontSize: 12, color: AppColors.inkMuted),
              )
            else
              DropdownButtonFormField<String?>(
                initialValue: _afterStopId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Goes after', border: OutlineInputBorder()),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Start of the route (first stop)')),
                  for (final (index, stop) in widget.stops.indexed)
                    DropdownMenuItem<String?>(
                      value: stop.id,
                      child: Text(
                        '${index + 1}. ${stop.customerName.isEmpty ? stop.address : stop.customerName}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _sending ? null : (id) => setState(() => _afterStopId = id),
              ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 13)),
            ],
            const SizedBox(height: 20),
            PrimaryButton(label: _sending ? 'Finding the address…' : 'Add stop', onPressed: _sending ? null : _send),
          ],
        ),
      ),
    );
  }
}
