import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// On-phone notifications (local, no Firebase needed):
///  - "You have N visits today" once a day + a reminder before each planned visit
///  - instant "visit planned today" when an executive plans one in the app
///  - after check-in: "you can check out now" at the minimum time, then a nag
///    every 15 minutes (up to 3) until they check out.
/// Scheduled with the phone's own alarm clock so they fire even if the app is closed.
class NotificationService {
  static final NotificationService instance = NotificationService._();
  NotificationService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'b2b_field',
      'B2B Field App',
      channelDescription: 'Visit and check-out reminders',
      importance: Importance.high,
      priority: Priority.high,
    ),
  );

  Future<void> init() async {
    if (_ready) return;
    try {
      tzdata.initializeTimeZones();
      tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
      await _plugin.initialize(const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ));
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      _ready = true;
    } catch (_) {
      // notifications must never break the app
    }
  }

  // visit: plan_id*10 + n ; seminar: 5,000,000 + plan_id*10 + n
  int _base(String kind, int planId) => (kind == 'seminar' ? 5000000 : 0) + planId * 10;

  DateTime? _utc(String? s) => s == null ? null : DateTime.tryParse('${s.replaceFirst(' ', 'T')}Z');

  Future<void> showNow(int id, String title, String body) async {
    if (!_ready) return;
    try {
      await _plugin.show(id, title, body, _details);
    } catch (_) {}
  }

  Future<void> _at(int id, DateTime when, String title, String body) async {
    if (!_ready || !when.isAfter(DateTime.now())) return;
    try {
      await _plugin.zonedSchedule(
        id, title, body, tz.TZDateTime.from(when, tz.local), _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      );
    } catch (_) {}
  }

  /// Call after check-in (and when re-syncing an open check-in).
  Future<void> scheduleCheckoutReminders({
    required String kind,
    required int planId,
    required String name,
    required String? checkinUtc,
    required int minMinutes,
  }) async {
    final t = _utc(checkinUtc);
    if (t == null) return;
    final ready = t.add(Duration(minutes: minMinutes));
    final b = _base(kind, planId);
    await _at(b + 1, ready, 'Time to check out', 'You can now check out from $name.');
    for (var i = 1; i <= 3; i++) {
      await _at(b + 1 + i, ready.add(Duration(minutes: 15 * i)), 'Please check out',
          'You are still checked in at $name. Check out and enter the details.');
    }
  }

  Future<void> cancelCheckoutReminders(String kind, int planId) async {
    if (!_ready) return;
    final b = _base(kind, planId);
    for (var i = 1; i <= 4; i++) {
      try {
        await _plugin.cancel(b + i);
      } catch (_) {}
    }
  }

  /// Re-syncs from today's visit list: once-a-day summary, a reminder 15 min
  /// before each planned visit that has an expected time, and open check-ins.
  Future<void> syncVisits(List<dynamic> visits) async {
    if (!_ready) return;
    final pending = visits.where((v) => v['state'] == 'planned' || v['state'] == 'draft').toList();
    final prefs = await SharedPreferences.getInstance();
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (pending.isNotEmpty && prefs.getString('notif_summary_day') != today) {
      await prefs.setString('notif_summary_day', today);
      await showNow(1, 'Visits today',
          'You have ${pending.length} visit${pending.length == 1 ? '' : 's'} planned today.');
    }
    final now = DateTime.now();
    for (final v in visits) {
      final id = v['plan_id'] as int;
      final name = (v['institution'] as Map)['name'] ?? '';
      if ((v['state'] == 'planned') && (v['expected_time'] as num? ?? 0) > 0) {
        final et = (v['expected_time'] as num).toDouble();
        final when = DateTime(now.year, now.month, now.day, et.floor(), ((et - et.floor()) * 60).round())
            .subtract(const Duration(minutes: 15));
        await _at(_base('visit', id) + 6, when, 'Visit soon', '$name - visit planned at the scheduled time.');
      }
      if (v['state'] == 'in_progress' && v['checkin_time'] != null && v['checkout_time'] == null) {
        await scheduleCheckoutReminders(
          kind: 'visit',
          planId: id,
          name: name,
          checkinUtc: v['checkin_time'] as String?,
          minMinutes: (v['min_checkout_minutes'] as num?)?.toInt() ?? 15,
        );
      }
    }
  }

  Future<void> syncSeminars(List<dynamic> seminars) async {
    if (!_ready) return;
    for (final s in seminars) {
      if (s['checkin_time'] != null && s['checkout_time'] == null) {
        await scheduleCheckoutReminders(
          kind: 'seminar',
          planId: s['plan_id'] as int,
          name: (s['institution'] as Map)['name'] ?? '',
          checkinUtc: s['checkin_time'] as String?,
          minMinutes: (s['min_checkout_minutes'] as num?)?.toInt() ?? 30,
        );
      }
    }
  }
}
