import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

class NotificationService {
  NotificationService._internal();
  static final NotificationService instance = NotificationService._internal();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool _timezoneReady = false;

  Future<void> init() async {
    if (_initialized) return;

    await _ensureTimezone();

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosInit = DarwinInitializationSettings();
    const initSettings = InitializationSettings(android: androidInit, iOS: iosInit);

    await _plugin.initialize(initSettings);

    await _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
    await _plugin
        .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
        ?.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );

    _initialized = true;
  }

  Future<void> _ensureTimezone() async {
    if (_timezoneReady) return;
    tz.initializeTimeZones();
    final now = DateTime.now();
    tz.Location? resolved;

    // Try direct timezone name from Dart (may contain spaces)
    final cleanedName = now.timeZoneName.replaceAll(' ', '_');
    try {
      resolved = tz.getLocation(cleanedName);
    } catch (_) {
      resolved = null;
    }

    resolved ??= _matchLocationByOffset(now);
    resolved ??= tz.getLocation('UTC');

    tz.setLocalLocation(resolved);
    _timezoneReady = true;
  }

  tz.Location? _matchLocationByOffset(DateTime reference) {
    final targetOffset = reference.timeZoneOffset;
    for (final entry in tz.timeZoneDatabase.locations.entries) {
      final loc = entry.value;
      try {
        final tzDateTime = tz.TZDateTime.from(reference, loc);
        if (tzDateTime.timeZoneOffset == targetOffset) {
          return loc;
        }
      } catch (_) {
        // ignore malformed locations
      }
    }
    return null;
  }

  NotificationDetails _defaultDetails() => const NotificationDetails(
        android: AndroidNotificationDetails(
          'pending_activities',
          'Actividades pendientes',
          channelDescription: 'Recordatorios de actividades sin completar',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      );

  Future<void> showPendingActivityReminder({
    required String activityId,
    required String title,
  }) async {
    final notificationId = activityId.hashCode & 0x7fffffff;
    await _plugin.show(
      notificationId,
      'Tienes actividades pendientes',
      'Revisa "$title" y completa tus tareas.',
      _defaultDetails(),
    );
  }

  Future<void> scheduleDailyPendingActivityReminder({
    required String activityId,
    required String title,
    DateTime? startFrom,
  }) async {
    final notificationId = activityId.hashCode & 0x7fffffff;
    await _ensureTimezone();
    await _plugin.cancel(notificationId);
    final tz.TZDateTime now = tz.TZDateTime.now(tz.local);
    tz.TZDateTime scheduled = tz.TZDateTime.from(
      (startFrom ?? DateTime.now()).toLocal(),
      tz.local,
    ).add(const Duration(days: 1));
    while (!scheduled.isAfter(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }

    await _plugin.zonedSchedule(
      notificationId,
      'Tienes actividades pendientes',
      'Revisa "$title" y completa tus tareas.',
      scheduled,
      _defaultDetails(),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  Future<void> cancelActivityReminder(String activityId) async {
    final notificationId = activityId.hashCode & 0x7fffffff;
    await _plugin.cancel(notificationId);
  }
}
