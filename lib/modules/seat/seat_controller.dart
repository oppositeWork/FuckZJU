import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../account/account_service.dart';
import '../common/native_bridge.dart';
import '../common/task_notifier.dart';
import 'seat_client.dart';
import 'seat_config.dart';

class SeatAreaStat {
  final int area;
  final int total;
  final int free;
  final String slot;
  final String? error;

  const SeatAreaStat({
    required this.area,
    this.total = 0,
    this.free = 0,
    this.slot = '',
    this.error,
  });
}

class SeatController extends ChangeNotifier {
  SeatController._();

  static final SeatController instance = SeatController._();
  static const String boxName = 'fzju_seat';
  Box? _box;
  SeatConfig config = SeatConfig();
  bool loaded = false;
  bool running = false;
  bool listBusy = false;
  bool areaStatsBusy = false;
  int areaStatsDone = 0;
  int areaStatsTotal = 0;
  final Map<int, SeatAreaStat> areaStats = {};
  String? areaStatsMessage;
  final List<String> logs = [];
  String? lastResult;
  bool? lastOk;
  SeatClient? _client;
  DateTime _lastFgUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> init() async {
    if (loaded) return;
    _box = await Hive.openBox(boxName);
    final raw = _box!.get('config');
    if (raw is Map) {
      config = SeatConfig.fromJson(Map<String, dynamic>.from(raw));
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> save() async {
    _box ??= await Hive.openBox(boxName);
    await _box!.put('config', config.toJson());
  }

  Future<void> updateConfig(SeatConfig next) async {
    config = next;
    await save();
    notifyListeners();
  }

  Future<SeatConfig> effectiveConfig() async {
    final c = SeatConfig.fromJson(config.toJson());
    if (c.useUnifiedAccount && c.cookie.trim().isEmpty) {
      final zju = await AccountService.instance.loadZju();
      if (zju.username.trim().isNotEmpty) {
        c.username = zju.username;
        c.password = zju.password;
      }
    }
    return c;
  }

  /// 查询若干馆区在目标日期/时段的座位总数与空闲数（用于可视化选馆区）。
  Future<void> fetchAreaStats(List<int> areas) async {
    if (areaStatsBusy || areas.isEmpty) return;
    areaStatsBusy = true;
    areaStatsMessage = null;
    areaStatsDone = 0;
    areaStatsTotal = areas.length;
    notifyListeners();
    try {
      final cfg = await effectiveConfig();
      final client = SeatClient(cfg);
      try {
        await client.login();
      } catch (e) {
        areaStatsMessage = '登录失败，空闲数据可能不可用：$e';
      }
      for (final area in areas) {
        try {
          final slot = await client.pickSlot(area, force: true);
          if (slot == null) {
            areaStats[area] = SeatAreaStat(area: area, error: '暂无目标时段的号');
          } else {
            final seats = await client.seats(area, slot);
            areaStats[area] = SeatAreaStat(
              area: area,
              total: seats.length,
              free: seats.where(SeatClient.isFree).length,
              slot: '${slot.day} ${slot.start}-${slot.end}',
            );
          }
        } catch (e) {
          areaStats[area] = SeatAreaStat(area: area, error: '查询失败：$e');
        }
        areaStatsDone++;
        notifyListeners();
      }
    } finally {
      areaStatsBusy = false;
      notifyListeners();
    }
  }

  void _addLog(String line) {
    logs.add(line);
    if (logs.length > 400) logs.removeAt(0);
    final now = DateTime.now();
    if (now.difference(_lastFgUpdate) > const Duration(seconds: 1)) {
      _lastFgUpdate = now;
      NativeBridge.updateForeground('FuckZJU · 图书馆抢座', line);
    }
    notifyListeners();
  }

  void clearLogs() {
    logs.clear();
    notifyListeners();
  }

  Future<void> startQueue() async {
    if (running) return;
    final cfg = await effectiveConfig();
    running = true;
    lastResult = null;
    lastOk = null;
    logs.clear();
    notifyListeners();
    await NativeBridge.startForeground('FuckZJU · 图书馆抢座', '抢座任务运行中…');
    final client = SeatClient(cfg, onLog: _addLog, onFinish: (ok, msg) {
      lastOk = ok;
      lastResult = msg;
      running = false;
      _client = null;
      NativeBridge.stopForeground();
      TaskNotifier.show(ok ? '图书馆抢座成功' : '图书馆抢座结束', msg);
      notifyListeners();
    });
    _client = client;
    unawaited(client.runQueue());
  }

  Future<void> stop() async {
    _client?.stop();
  }

  Future<String> listAvailability() async {
    if (listBusy) return '正在查询中…';
    listBusy = true;
    notifyListeners();
    try {
      final cfg = await effectiveConfig();
      final client = SeatClient(cfg);
      return await client.listText();
    } catch (e) {
      return '查询失败: $e';
    } finally {
      listBusy = false;
      notifyListeners();
    }
  }

  Future<String> testLogin() async {
    if (listBusy) return '正在查询中…';
    listBusy = true;
    notifyListeners();
    try {
      final cfg = await effectiveConfig();
      final client = SeatClient(cfg);
      return await client.checkText();
    } catch (e) {
      return '失败: $e';
    } finally {
      listBusy = false;
      notifyListeners();
    }
  }

  Future<List<Map<String, dynamic>>> mySeats() async {
    final cfg = await effectiveConfig();
    final client = SeatClient(cfg);
    await client.login();
    return client.mySeats();
  }

  Future<String> cancel(String id) async {
    try {
      final cfg = await effectiveConfig();
      final client = SeatClient(cfg);
      await client.login();
      final r = await client.cancel(id);
      return '取消 $id: code=${r['code']} ${r['msg'] ?? ''}';
    } catch (e) {
      return '取消失败: $e';
    }
  }
}
