import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';

import 'run_client.dart';

const String kRunAutoSubmitTask = 'fuckzju.runAutoSubmit';

Future<Directory> _markerDir() async {
  Directory? base;
  try {
    base = await getApplicationDocumentsDirectory();
  } catch (_) {}
  final root = base?.path ?? Directory.systemTemp.path;
  final dir = Directory('$root/fuckzju_run_auto');
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

String _safeId(String raw) => raw.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');

/// 抢占某次自动提交的执行权，保证前台定时器和后台任务只有一个真正提交。
Future<bool> claimAutoSubmit(String sportId) async {
  try {
    final dir = await _markerDir();
    final f = File('${dir.path}/claim_${_safeId(sportId)}');
    try {
      await f.create(exclusive: true);
      await f.writeAsString('${DateTime.now().toIso8601String()}\n');
      return true;
    } on FileSystemException {
      return false;
    }
  } catch (_) {
    return true;
  }
}

Future<void> writeAutoSubmitResult({
  required String sportId,
  required bool ok,
  required String message,
}) async {
  try {
    final dir = await _markerDir();
    final f = File('${dir.path}/result.json');
    await f.writeAsString(jsonEncode({
      'sport_id': sportId,
      'ok': ok,
      'message': message,
      'at': DateTime.now().toIso8601String(),
    }));
  } catch (_) {}
}

Future<Map<String, dynamic>?> readAutoSubmitResult() async {
  try {
    final dir = await _markerDir();
    final f = File('${dir.path}/result.json');
    if (!await f.exists()) return null;
    final txt = await f.readAsString();
    final j = jsonDecode(txt);
    if (j is Map) return Map<String, dynamic>.from(j);
  } catch (_) {}
  return null;
}

Future<void> deleteAutoSubmitResult() async {
  try {
    final dir = await _markerDir();
    final f = File('${dir.path}/result.json');
    if (await f.exists()) await f.delete();
  } catch (_) {}
}

Future<void> showRunAutoNotification(bool ok, String message) async {
  try {
    final plugin = FlutterLocalNotificationsPlugin();
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(),
    );
    await plugin.initialize(settings);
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
    await plugin.show(
      DateTime.now().millisecondsSinceEpoch ~/ 1000 % 100000,
      ok ? '校园跑自动提交成功' : '校园跑自动提交失败',
      message,
      details,
    );
  } catch (_) {}
}

/// WorkManager 后台一次性任务：到点自动提交运动记录。
Future<bool> runAutoSubmitInBackground(Map<String, dynamic>? inputData) async {
  final data = inputData ?? const <String, dynamic>{};
  final sportId = '${data['sportId'] ?? ''}';
  final username = '${data['username'] ?? ''}';
  final token = '${data['token'] ?? ''}';
  if (sportId.isEmpty || token.isEmpty) return true;

  final submitAt = DateTime.tryParse('${data['submitAt'] ?? ''}');
  if (submitAt != null) {
    // 系统时钟异常导致明显提前时交给 WorkManager 稍后重试。
    if (submitAt.difference(DateTime.now()) > const Duration(minutes: 5)) {
      return false;
    }
  }

  if (!await claimAutoSubmit(sportId)) return true;

  final baseUrl =
      RunClient.normalizeBaseUrl('${data['baseUrl'] ?? kDefaultRunBaseUrl}');
  final payload = <String, dynamic>{
    'sport_id': sportId,
    'username': username,
    'token': token,
    'timestamp': formatRunSubmitTimestamp(data['rawTimestamp']),
    if (data['customEnabled'] == true) ...{
      'distance_km': data['distanceKm'],
      'pace_min_per_km': data['paceMinPerKm'],
      'ignore_prejudgement': data['ignorePrejudgement'] == true,
    },
  };

  var ok = false;
  var message = '';
  try {
    final client = RunClient(baseUrl: baseUrl);
    final done = Completer<void>();
    late StreamSubscription<Map<String, dynamic>> sub;
    sub = client.submitSport(payload).listen(
      (ev) {
        final type = '${ev['type'] ?? ''}';
        if (type == 'error') {
          final m = '${ev['message'] ?? ''}';
          message = m.isNotEmpty ? m : '提交失败';
        } else if (type == 'done') {
          ok = true;
        }
      },
      onError: (Object e) {
        if (message.isEmpty) message = '$e';
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    await done.future.timeout(
      const Duration(minutes: 4),
      onTimeout: () async {
        if (message.isEmpty) message = '提交超时';
        try {
          await sub.cancel();
        } catch (_) {}
      },
    );
  } catch (e) {
    if (message.isEmpty) message = '$e';
  }

  final finalMessage = message.isNotEmpty ? message : (ok ? '提交成功' : '提交失败');
  await writeAutoSubmitResult(
    sportId: sportId,
    ok: ok,
    message: finalMessage,
  );
  await showRunAutoNotification(ok, finalMessage);
  return true;
}
