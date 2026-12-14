import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../api_client.dart';
import '../location_helper.dart';
import 'dart:async';
import '../tracking_service.dart';
import '../photo_helper.dart';
import '../notification_service.dart';
import 'complete_visit_screen.dart';
import 'trip_screen.dart';

class VisitDetailScreen extends StatefulWidget {
  final Map<String, dynamic> visit;
  const VisitDetailScreen({super.key, required this.visit});

  @override
  State<VisitDetailScreen> createState() => _VisitDetailScreenState();
}

class _VisitDetailScreenState extends State<VisitDetailScreen> {
  Timer? _ticker;
  int _wait = 0;

  int _calcWait() => checkoutWaitSeconds(
      _visit['checkin_time'] as String?, (_visit['min_checkout_minutes'] as num?)?.toInt() ?? 0);

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      final w = _calcWait();
      if (mounted) setState(() => _wait = w);
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  late Map<String, dynamic> _visit;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _visit = widget.visit;
    _wait = _calcWait();
    _startTicker();
  }

  Map<String, dynamic> get _institution => _visit['institution'] as Map<String, dynamic>;

  Future<void> _checkIn() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await LocationHelper.ensureReady(context)) {
        setState(() {
          _busy = false;
          _error = 'NOT CHECKED IN: location (GPS) is off or not allowed. Turn it on and try again.';
        });
        return;
      }
      final purpose = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Purpose of this check-in'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, 'visit'),
              child: const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Institution Visit', style: TextStyle(fontSize: 16))),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, 'seminar'),
              child: const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Seminar', style: TextStyle(fontSize: 16))),
            ),
          ],
        ),
      );
      if (purpose == null) {
        setState(() => _busy = false);
        return;
      }
      final photo = await PhotoHelper.takeCheckinPhoto();
      if (photo == null) {
        throw 'NOT CHECKED IN: a live photo is required.';
      }
      final pos = await LocationHelper.getCurrentPosition();
      if (pos == null) {
        throw LocationException('NOT CHECKED IN: could not get your location. Move to an open area and try again.');
      }
      final result = await ApiClient.instance.checkIn(
        planId: _visit['plan_id'] as int,
        visitPurpose: purpose,
        photo: photo,
        latitude: pos.latitude,
        longitude: pos.longitude,
      );
      setState(() {
        _visit = {
          ..._visit,
          'state': 'in_progress',
          'visit_record_id': result['visit_record_id'],
          'visit_purpose': result['visit_purpose'],
          'checkin_time': result['checkin_time'],
          'min_checkout_minutes': result['min_checkout_minutes'],
        };
      });
      await TrackingService.instance.setReason('visit', true);
      await NotificationService.instance.scheduleCheckoutReminders(
        kind: 'visit',
        planId: _visit['plan_id'] as int,
        name: _institution['name'] ?? '',
        checkinUtc: result['checkin_time'] as String?,
        minMinutes: (result['min_checkout_minutes'] as num?)?.toInt() ?? 15,
      );
      await NotificationService.instance.showNow(
          3, 'Checked in', '${_institution['name']} - check-out opens in ${(result['min_checkout_minutes'] ?? 15)} min.');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Checked in - location captured.')),
        );
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Asks for the meter reading / KM at college check-out. Returns null if
  /// no KM is needed (no open trip or setting OFF) or the user chose Skip;
  /// check-out itself is never blocked by this.
  Future<Map<String, dynamic>?> _askKm() async {
    Map<String, dynamic>? trip;
    try {
      final info = await ApiClient.instance.getTripInfo();
      trip = (info['trip'] as Map?)?.cast<String, dynamic>();
      if (trip == null && info['checkout_km_on'] == true && mounted) {
        // KM is needed but no day trip is running: say so instead of silently skipping.
        final go = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: const Text('KM not started'),
            content: const Text('No day trip is running, so KM cannot be recorded for this college. '
                'Start the trip (enter start meter) from the Trip screen, or check out without KM.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Check out without KM')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Open Trip')),
            ],
          ),
        );
        if (go == true && mounted) {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TripScreen()));
          return _askKm();
        }
        return null;
      }
    } catch (_) {
      return null;
    }
    if (trip == null || trip['checkout_km_on'] != true) return null;
    final manualOn = trip['manual_km_on'] == true;
    final ctrl = TextEditingController();
    // Trip started with a broken meter (start 0, no readings): default to typing KM.
    var manual = manualOn && ((trip['start_meter'] as num?) ?? 0) == 0;
    final last = (trip['end_meter'] as num?)?.toDouble() ?? 0;
    return showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('KM at ${_institution['name'] ?? 'college'}'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Last meter reading: ${last.toStringAsFixed(1)}'),
            if (manualOn)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Enter KM instead of meter'),
                value: manual,
                onChanged: (v) => setD(() => manual = v),
              ),
            TextField(
              controller: ctrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: manual ? 'KM travelled from last stop' : 'Meter reading now'),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Skip KM')),
            FilledButton(
              onPressed: () {
                final v = double.tryParse(ctrl.text.trim());
                Navigator.pop(ctx, v == null ? null : {'mode': manual ? 'km' : 'meter', 'value': v});
              },
              child: const Text('Check Out'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _checkOut() async {
    final km = await _askKm();
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      double? lat, lng;
      try {
        final pos = await LocationHelper.getCurrentPosition();
        lat = pos?.latitude;
        lng = pos?.longitude;
      } catch (_) {
        // check-out must never be blocked by GPS
      }
      final r = await ApiClient.instance.checkOut(
        visitRecordId: _visit['visit_record_id'] as int,
        latitude: lat,
        longitude: lng,
        entryMode: km?['mode'] as String?,
        meterReading: km != null && km['mode'] == 'meter' ? (km['value'] as double) : null,
        manualKm: km != null && km['mode'] == 'km' ? (km['value'] as double) : null,
        clientUuid: '${DateTime.now().microsecondsSinceEpoch}-${_visit['visit_record_id']}-app0000',
      );
      setState(() => _visit = {..._visit, 'checkout_time': r['checkout_time']});
      await TrackingService.instance.setReason('visit', false);
      await NotificationService.instance.cancelCheckoutReminders('visit', _visit['plan_id'] as int);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(r['km_error'] != null
                ? 'Checked out, but KM not saved: ${r['km_error']}'
                : 'Checked out. Now enter the visit details.')));
        // Straight into the details form after check-out.
        final done = await Navigator.of(context).push<bool>(
          MaterialPageRoute(builder: (_) => CompleteVisitScreen(visit: _visit)),
        );
        if (done == true && mounted) Navigator.of(context).pop();
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _call(String phone) async {
    if (phone.isEmpty) return;
    await launchUrl(Uri.parse('tel:$phone'));
  }

  Future<void> _openMap(double lat, double lng) async {
    if (lat == 0 && lng == 0) return;
    await launchUrl(Uri.parse('https://www.google.com/maps?q=$lat,$lng'));
  }

  @override
  Widget build(BuildContext context) {
    final state = _visit['state'] as String? ?? 'draft';
    final phone = (_institution['phone'] ?? '') as String;
    final lat = (_institution['latitude'] ?? 0.0) as num;
    final lng = (_institution['longitude'] ?? 0.0) as num;

    return Scaffold(
      appBar: AppBar(title: Text(_institution['name'] ?? 'Visit')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(
                        child: Text(_institution['name'] ?? '',
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
                    if (_institution['is_high_priority'] == true) const Icon(Icons.star, color: Colors.amber),
                  ]),
                  const SizedBox(height: 4),
                  Text(_institution['address'] ?? '', style: const TextStyle(color: Colors.grey)),
                  if ((_institution['location'] ?? '').toString().isNotEmpty)
                    Text(_institution['location'], style: const TextStyle(color: Colors.grey)),
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    if (phone.isNotEmpty)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.call, size: 18),
                        label: Text(phone),
                        onPressed: () => _call(phone),
                      ),
                    if (lat != 0 || lng != 0)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.map, size: 18),
                        label: const Text('Map'),
                        onPressed: () => _openMap(lat.toDouble(), lng.toDouble()),
                      ),
                  ]),
                  const SizedBox(height: 4),
                  Chip(label: Text('Status: $state')),
                  if (_visit['checkin_time'] != null)
                    Text('Checked in: ${fmtLocalTime(_visit['checkin_time'] as String?)}'),
                  if (_visit['checkout_time'] != null)
                    Text('Checked out: ${fmtLocalTime(_visit['checkout_time'] as String?)}',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_error != null) Padding(padding: const EdgeInsets.all(8), child: Text(_error!, style: const TextStyle(color: Colors.red))),
          if (state == 'draft' || state == 'planned')
            FilledButton.icon(
              icon: const Icon(Icons.location_on),
              label: const Text('Check In'),
              onPressed: _busy ? null : _checkIn,
            ),
          if (state == 'in_progress' && _visit['checkout_time'] == null) ...[
            const SizedBox(height: 12),
            const Chip(
              avatar: Icon(Icons.gps_fixed, color: Colors.green, size: 18),
              label: Text('GPS tracking active'),
            ),
          ],
          if (state == 'in_progress' && _visit['visit_record_id'] != null && _visit['checkout_time'] == null) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.logout),
              label: Text(_wait > 0 ? 'Check Out in ${fmtWait(_wait)}' : 'Check Out'),
              onPressed: (_busy || _wait > 0) ? null : _checkOut,
            ),
          ],
          // Only after check-out (details are entered then). Never before check-in.
          if (state == 'in_progress' && _visit['checkout_time'] != null) ...[
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.edit_note),
              label: const Text('Enter Visit Details'),
              onPressed: _busy
                  ? null
                  : () async {
                      final done = await Navigator.of(context).push<bool>(
                        MaterialPageRoute(builder: (_) => CompleteVisitScreen(visit: _visit)),
                      );
                      if (done == true) await TrackingService.instance.setReason('visit', false);
                      if (done == true && mounted) Navigator.of(context).pop();
                    },
            ),
          ],
          if (state == 'completed')
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: Text('This visit is already completed.', style: TextStyle(color: Colors.green)),
            ),
        ],
      ),
    );
  }
}
