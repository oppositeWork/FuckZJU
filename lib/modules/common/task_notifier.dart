import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class TaskNotifier {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _inited = false;

  static Future<void> _ensureInit() async {
    if (_inited) return;
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(),
    );
    try {
      await _plugin.initialize(settings);
    } catch (_) {}
    _inited = true;
  }

  static Future<void> show(String title, String body) async {
    await _ensureInit();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'fuckzju_tasks',
        '自动化任务',
        channelDescription: '抢座、刷课等自动化任务的结果通知',
        importance: Importance.max,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(presentSound: true, presentBanner: true),
    );
    try {
      await _plugin.show(
        DateTime.now().millisecondsSinceEpoch ~/ 1000 % 100000,
        title,
        body,
        details,
      );
    } catch (_) {}
  }
}
