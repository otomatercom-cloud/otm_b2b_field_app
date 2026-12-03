import 'package:flutter/material.dart';
import '../api_client.dart';
import '../notification_service.dart';

class PlanVisitScreen extends StatefulWidget {
  const PlanVisitScreen({super.key});

  @override
  State<PlanVisitScreen> createState() => _PlanVisitScreenState();
}

class _PlanVisitScreenState extends State<PlanVisitScreen> {
  final _search = TextEditingController();
  final _purpose = TextEditingController();
  List<dynamic> _results = [];
  Map<String, dynamic>? _institution;
  DateTime _date = DateTime.now();
  TimeOfDay? _time;
  String _priority = 'medium';
  bool _busy = false;
  String? _error;

  Future<void> _find() async {
    try {
      final r = await ApiClient.instance.searchInstitutions(q: _search.text.trim());
      setState(() => _results = r);
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  Future<void> _save() async {
    if (_institution == null) {
      setState(() => _error = 'Select an institution.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final d = '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}';
      await ApiClient.instance.planVisit(
        institutionId: _institution!['id'] as int,
        visitDate: d,
        expectedTime: _time == null ? null : _time!.hour + _time!.minute / 60.0,
        purpose: _purpose.text.trim(),
        priority: _priority,
      );
      final now = DateTime.now();
      if (_date.year == now.year && _date.month == now.month && _date.day == now.day) {
        await NotificationService.instance.showNow(
            2, 'Visit planned for today', '${_institution!['name']} - open the app to check in.');
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Visit planned. You will get a Telegram notification.')));
      Navigator.of(context).pop(true);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Plan a Visit')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
        if (_institution != null)
          Card(
            child: ListTile(
              title: Text(_institution!['name'] ?? ''),
              subtitle: Text(_institution!['address'] ?? ''),
              trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _institution = null)),
            ),
          )
        else ...[
          TextField(
            controller: _search,
            decoration: InputDecoration(
              labelText: 'Search institution (name / city)',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(icon: const Icon(Icons.search), onPressed: _find),
            ),
            onSubmitted: (_) => _find(),
          ),
          for (final i in _results)
            ListTile(
              title: Text('${i['name']}'),
              subtitle: Text('${i['address'] ?? ''}'),
              onTap: () => setState(() {
                _institution = (i as Map).cast<String, dynamic>();
                _results = [];
              }),
            ),
        ],
        const SizedBox(height: 12),
        ListTile(
          shape: RoundedRectangleBorder(side: const BorderSide(color: Colors.grey), borderRadius: BorderRadius.circular(4)),
          leading: const Icon(Icons.event),
          title: Text('Date: ${_date.day}/${_date.month}/${_date.year}'),
          onTap: () async {
            final p = await showDatePicker(
                context: context,
                initialDate: _date,
                firstDate: DateTime.now().subtract(const Duration(days: 0)),
                lastDate: DateTime.now().add(const Duration(days: 365)));
            if (p != null) setState(() => _date = p);
          },
        ),
        const SizedBox(height: 8),
        ListTile(
          shape: RoundedRectangleBorder(side: const BorderSide(color: Colors.grey), borderRadius: BorderRadius.circular(4)),
          leading: const Icon(Icons.schedule),
          title: Text(_time == null ? 'Expected time (optional)' : 'Time: ${_time!.format(context)}'),
          onTap: () async {
            final p = await showTimePicker(context: context, initialTime: TimeOfDay.now());
            if (p != null) setState(() => _time = p);
          },
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: _priority,
          decoration: const InputDecoration(labelText: 'Priority', border: OutlineInputBorder()),
          items: const [
            DropdownMenuItem(value: 'low', child: Text('Low')),
            DropdownMenuItem(value: 'medium', child: Text('Medium')),
            DropdownMenuItem(value: 'high', child: Text('High')),
          ],
          onChanged: (v) => setState(() => _priority = v ?? 'medium'),
        ),
        const SizedBox(height: 12),
        TextField(controller: _purpose, decoration: const InputDecoration(labelText: 'Purpose', border: OutlineInputBorder())),
        const SizedBox(height: 20),
        FilledButton.icon(
          icon: const Icon(Icons.check),
          label: const Text('Plan Visit'),
          onPressed: _busy ? null : _save,
        ),
      ]),
    );
  }
}
