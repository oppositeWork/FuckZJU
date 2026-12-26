import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:workmanager/workmanager.dart';

import '../common/native_bridge.dart';
import '../../worker/background_app_refresh.dart' show callbackDispatcher;
import 'run_auto_submit.dart';
import 'run_client.dart';

class RunSportCredential {
  final String sportId;
  final String timestamp;
  bool used;

  RunSportCredential({
    required this.sportId,
    required this.timestamp,
    this.used = false,
  });

  Map<String, dynamic> toJson() => {
        'sport_id': sportId,
        'timestamp': timestamp,
        'used': used,
      };

  factory RunSportCredential.fromJson(Map<String, dynamic> j) =>
      RunSportCredential(
        sportId: '${j['sport_id'] ?? ''}',
        timestamp: '${j['timestamp'] ?? ''}',
        used: j['used'] == true,
      );
}

class RunAutoSchedule {
  final String sportId;
  final String rawTimestamp;
  final DateTime submitAt;
  final bool custom;

  const RunAutoSchedule({
    required this.sportId,
    required this.rawTimestamp,
    required this.submitAt,
    this.custom = false,
  });

  Map<String, dynamic> toJson() => {
        'sport_id': sportId,
        'raw_timestamp': rawTimestamp,
        'submit_at': submitAt.toIso8601String(),
        'custom': custom,
      };

  factory RunAutoSchedule.fromJson(Map<String, dynamic> j) {
    final parsed = DateTime.tryParse('${j['submit_at'] ?? ''}');
    return RunAutoSchedule(
      sportId: '${j['sport_id'] ?? ''}',
      rawTimestamp: '${j['raw_timestamp'] ?? ''}',
      submitAt: parsed ?? DateTime.now(),
      custom: j['custom'] == true,
    );
  }
}

class RunStepState {
  final String key;
  final String title;
  String status; // idle | active | success | error
  String detail;

  RunStepState(this.key, this.title)
      : status = 'idle',
        detail = '';
}

const List<List<String>> _kStepDefs = [
  ['auth', '认证'],
  ['route', '获取路线信息'],
  ['term', '获取学期'],
  ['generate', '生成轨迹'],
  ['compute', '计算运动数据'],
  ['prejudgment', '运动预判 [1/3]'],
  ['savesports', '提交记录 [2/3]'],
  ['sensor', '上传传感器数据 [3/3]'],
];

bool _truthy(dynamic v) {
  if (v == null) return false;
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final s = v.trim().toLowerCase();
    return s.isNotEmpty && s != 'false' && s != '0';
  }
  if (v is Iterable) return v.isNotEmpty;
  if (v is Map) return v.isNotEmpty;
  return true;
}

/// 校园跑（NeverRun）状态管理：直连演示站后端，无需自建服务器。
class RunController extends ChangeNotifier {
  RunController._();

  static final RunController instance = RunController._();
  static const String _boxName = 'fzju_run';

  Box? _box;
  bool loaded = false;

  String baseUrl = kDefaultRunBaseUrl;
  String username = '';
  String token = '';
  List<RunSportCredential> credentials = [];
  String? selectedSportId;

  bool customEnabled = false;
  double distanceKm = 3.1;
  double paceMinPerKm = 8;
  bool ignorePrejudgement = false;

  bool autoSubmitEnabled = false;
  RunAutoSchedule? autoSchedule;
  Timer? _autoTimer;
  bool _autoFiring = false;

  bool loggingIn = false;
  bool busy = false;
  bool requesting = false;
  bool submitting = false;
  bool finished = false;

  int? alreadyRuns;
  bool? inSportTime;
  dynamic inSportTimeRaw;
  String? error;
  List<RunStepState> steps = _freshSteps();
  final List<String> logs = [];

  StreamSubscription<Map<String, dynamic>>? _sub;
  Completer<void>? _submitDone;

  bool get isLoggedIn => token.isNotEmpty;

  static List<RunStepState> _freshSteps() =>
      [for (final d in _kStepDefs) RunStepState(d[0], d[1])];

  Future<void> init() async {
    if (loaded) return;
    try {
      _box = await Hive.openBox(_boxName);
      final raw = _box!.get('config');
      if (raw is Map) {
        final m = Map<String, dynamic>.from(raw);
        baseUrl =
            RunClient.normalizeBaseUrl('${m['baseUrl'] ?? kDefaultRunBaseUrl}');
        username = '${m['username'] ?? ''}';
        token = '${m['token'] ?? ''}';
        final list = m['sportIds'];
        if (list is List) {
          credentials = [
            for (final e in list)
              if (e is Map)
                RunSportCredential.fromJson(Map<String, dynamic>.from(e)),
          ];
        }
        customEnabled = m['customEnabled'] == true;
        final dist = m['distanceKm'];
        distanceKm =
            dist is num ? dist.toDouble() : (double.tryParse('$dist') ?? 3.1);
        final pace = m['paceMinPerKm'];
        paceMinPerKm =
            pace is num ? pace.toDouble() : (double.tryParse('$pace') ?? 8);
        ignorePrejudgement = m['ignorePrejudgement'] == true;
        autoSubmitEnabled = m['autoSubmitEnabled'] == true;
        final sc = m['autoSchedule'];
        if (sc is Map) {
          autoSchedule =
              RunAutoSchedule.fromJson(Map<String, dynamic>.from(sc));
        }
      }
    } catch (e) {
      debugPrint('RunController init failed: $e');
    }
    loaded = true;
    await checkAutoSubmitResult();
    if (autoSchedule != null) {
      _armAutoTimer();
      unawaited(_syncBackgroundSchedule());
    }
    notifyListeners();
  }

  Future<void> persist() async {
    try {
      _box ??= await Hive.openBox(_boxName);
      await _box!.put('config', {
        'baseUrl': baseUrl,
        'username': username,
        'token': token,
        'sportIds': credentials.map((e) => e.toJson()).toList(),
        'customEnabled': customEnabled,
        'distanceKm': distanceKm,
        'paceMinPerKm': paceMinPerKm,
        'ignorePrejudgement': ignorePrejudgement,
        'autoSubmitEnabled': autoSubmitEnabled,
        'autoSchedule': autoSchedule?.toJson(),
      });
    } catch (e) {
      debugPrint('RunController persist failed: $e');
    }
  }

  void _addLog(String line) {
    final now = DateTime.now();
    final ts = '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    logs.add('[$ts] $line');
    if (logs.length > 400) logs.removeAt(0);
  }

  void clearLogs() {
    logs.clear();
    notifyListeners();
  }

  void _fail(String message) {
    error = message;
    _addLog(message);
    notifyListeners();
  }

  void updateBaseUrl(String v) {
    baseUrl = v;
  }

  Future<void> saveBaseUrl() async {
    baseUrl = RunClient.normalizeBaseUrl(baseUrl);
    await persist();
    notifyListeners();
  }

  void setCustomEnabled(bool v) {
    customEnabled = v;
    unawaited(persist());
    notifyListeners();
  }

  void setIgnorePrejudgement(bool v) {
    ignorePrejudgement = v;
    unawaited(persist());
    notifyListeners();
  }

  void updateDistance(String text) {
    final v = double.tryParse(text.trim());
    if (v != null && v > 0) {
      distanceKm = v;
      unawaited(persist());
    }
  }

  void updatePace(String text) {
    final v = double.tryParse(text.trim());
    if (v != null && v > 0) {
      paceMinPerKm = v;
      unawaited(persist());
    }
  }

  RunSportCredential? get selectedCredential {
    for (final c in credentials) {
      if (c.sportId == selectedSportId && !c.used) return c;
    }
    final unused = credentials.where((c) => !c.used).toList();
    if (unused.isNotEmpty) return unused.last;
    return null;
  }

  RunSportCredential? _credentialById(String sportId) {
    for (final c in credentials) {
      if (c.sportId == sportId) return c;
    }
    return null;
  }

  void selectCredential(String sportId) {
    if (submitting) return;
    selectedSportId = sportId;
    notifyListeners();
  }

  DateTime? _parseTimestamp(String raw) => DateTime.tryParse(raw.trim());

  bool isTooEarly(RunSportCredential c) {
    final t = _parseTimestamp(c.timestamp);
    if (t == null) return false;
    return DateTime.now().difference(t) < const Duration(minutes: 30);
  }

  bool get selectedTooEarly {
    final c = selectedCredential;
    return c == null ? false : isTooEarly(c);
  }

  DateTime credentialReadyTime(RunSportCredential c) {
    final t = _parseTimestamp(c.timestamp)?.toLocal();
    final ready =
        (t ?? DateTime.now()).add(const Duration(minutes: 30, seconds: 15));
    final minTime = DateTime.now().add(const Duration(seconds: 5));
    return ready.isBefore(minTime) ? minTime : ready;
  }

  DateTime? get selectedReadyAt {
    final c = selectedCredential;
    if (c == null) return null;
    final t = _parseTimestamp(c.timestamp)?.toLocal();
    return t?.add(const Duration(minutes: 30));
  }

  String get selectedWaitText {
    final c = selectedCredential;
    if (c == null) return '';
    final t = _parseTimestamp(c.timestamp)?.toLocal();
    if (t == null) return '';
    final ready = t.add(const Duration(minutes: 30));
    final remain = ready.difference(DateTime.now());
    if (remain.isNegative) return '已满足 30 分钟间隔，建议提交';
    final m = remain.inMinutes;
    final s = remain.inSeconds % 60;
    return '距离建议提交还有 $m 分 ${s.toString().padLeft(2, '0')} 秒';
  }

  bool get autoScheduleTooEarly {
    final s = autoSchedule;
    if (s == null) return false;
    final t = _parseTimestamp(s.rawTimestamp)?.toLocal();
    if (t == null) return false;
    return s.submitAt.difference(t) < const Duration(minutes: 30);
  }

  String get submitProgressText {
    if (finished) return '提交完成';
    final done = steps.where((s) => s.status == 'success').length;
    for (final s in steps) {
      if (s.status == 'active') {
        return '${s.title}（${done + 1}/${steps.length}）';
      }
    }
    return '正在提交（$done/${steps.length}）';
  }

  void _armAutoTimer() {
    _autoTimer?.cancel();
    _autoTimer = null;
    final s = autoSchedule;
    if (s == null) return;
    var delay = s.submitAt.difference(DateTime.now());
    if (delay.isNegative) delay = const Duration(seconds: 1);
    _autoTimer = Timer(delay, () => unawaited(_runAutoSubmit()));
  }

  Future<void> _syncBackgroundSchedule() async {
    try {
      await Workmanager().initialize(callbackDispatcher);
      await Workmanager().cancelByUniqueName(kRunAutoSubmitTask);
      final s = autoSchedule;
      if (s == null || token.isEmpty) return;
      final delay = s.submitAt.difference(DateTime.now());
      if (delay <= Duration.zero) return;
      final cred = _credentialById(s.sportId);
      await Workmanager().registerOneOffTask(
        kRunAutoSubmitTask,
        kRunAutoSubmitTask,
        existingWorkPolicy: ExistingWorkPolicy.replace,
        initialDelay: delay,
        constraints: Constraints(networkType: NetworkType.connected),
        inputData: {
          'baseUrl': baseUrl,
          'username': username,
          'token': token,
          'sportId': s.sportId,
          'rawTimestamp': s.rawTimestamp.isNotEmpty
              ? s.rawTimestamp
              : (cred?.timestamp ?? ''),
          'submitAt': s.submitAt.toIso8601String(),
          'customEnabled': customEnabled,
          'distanceKm': distanceKm,
          'paceMinPerKm': paceMinPerKm,
          'ignorePrejudgement': ignorePrejudgement,
        },
      );
    } catch (e) {
      debugPrint('Run auto schedule failed: $e');
    }
  }

  Future<bool> checkAutoSubmitResult() async {
    final res = await readAutoSubmitResult();
    if (res == null) return false;
    await deleteAutoSubmitResult();
    final sportId = '${res['sport_id'] ?? ''}';
    final ok = res['ok'] == true;
    final msg = '${res['message'] ?? ''}';
    var changed = false;
    if (sportId.isNotEmpty) {
      for (final c in credentials) {
        if (c.sportId == sportId && ok && !c.used) {
          c.used = true;
          changed = true;
        }
      }
      if (autoSchedule?.sportId == sportId) {
        autoSchedule = null;
        _armAutoTimer();
        changed = true;
      }
    }
    if (ok) {
      finished = true;
      error = null;
      _addLog('定时自动提交成功${msg.isNotEmpty ? '：$msg' : ''}');
    } else {
      error = msg.isNotEmpty ? '自动提交失败：$msg' : '自动提交失败';
      _addLog(error!);
    }
    if (changed) {
      await persist();
      unawaited(_syncBackgroundSchedule());
    }
    notifyListeners();
    return true;
  }

  Future<void> syncAfterResume() async {
    if (!loaded) return;
    await checkAutoSubmitResult();
    _armAutoTimer();
    notifyListeners();
  }

  Future<void> setAutoSubmitEnabled(bool v) async {
    if (submitting) return;
    autoSubmitEnabled = v;
    if (v) {
      final c = selectedCredential;
      if (c != null) {
        autoSchedule = RunAutoSchedule(
          sportId: c.sportId,
          rawTimestamp: c.timestamp,
          submitAt: credentialReadyTime(c),
        );
      } else {
        autoSchedule = null;
      }
    } else {
      autoSchedule = null;
    }
    await persist();
    _armAutoTimer();
    await _syncBackgroundSchedule();
    notifyListeners();
  }

  Future<void> setAutoSubmitTime(DateTime target) async {
    final c = selectedCredential;
    if (c == null || submitting) return;
    final now = DateTime.now();
    final time = target.isBefore(now.add(const Duration(seconds: 2)))
        ? now.add(const Duration(seconds: 3))
        : target;
    autoSubmitEnabled = true;
    autoSchedule = RunAutoSchedule(
      sportId: c.sportId,
      rawTimestamp: c.timestamp,
      submitAt: time,
      custom: true,
    );
    await persist();
    _armAutoTimer();
    await _syncBackgroundSchedule();
    notifyListeners();
  }

  Future<void> resetAutoSubmitTime() async {
    final c = selectedCredential;
    if (c == null || submitting) return;
    autoSubmitEnabled = true;
    autoSchedule = RunAutoSchedule(
      sportId: c.sportId,
      rawTimestamp: c.timestamp,
      submitAt: credentialReadyTime(c),
    );
    await persist();
    _armAutoTimer();
    await _syncBackgroundSchedule();
    notifyListeners();
  }

  Future<void> cancelAutoSubmit() async {
    if (submitting) return;
    autoSubmitEnabled = false;
    autoSchedule = null;
    await persist();
    _armAutoTimer();
    await _syncBackgroundSchedule();
    notifyListeners();
  }

  Future<void> _runAutoSubmit() async {
    final s = autoSchedule;
    if (s == null || submitting || _autoFiring) return;
    if (s.submitAt
        .isAfter(DateTime.now().add(const Duration(milliseconds: 800)))) {
      _armAutoTimer();
      return;
    }
    if (token.isEmpty) {
      _fail('自动提交失败：请先登录 NeverRun');
      autoSchedule = null;
      await persist();
      unawaited(_syncBackgroundSchedule());
      notifyListeners();
      return;
    }
    final cred = _credentialById(s.sportId);
    if (cred == null || cred.used) {
      autoSchedule = null;
      await persist();
      unawaited(_syncBackgroundSchedule());
      notifyListeners();
      return;
    }
    _autoFiring = true;
    try {
      final claimed = await claimAutoSubmit(s.sportId);
      if (!claimed) {
        _addLog('定时提交已交由后台任务执行');
        autoSchedule = null;
        await persist();
        notifyListeners();
        for (var i = 0; i < 40; i++) {
          await Future.delayed(const Duration(seconds: 3));
          if (await checkAutoSubmitResult()) break;
        }
        return;
      }
      autoSchedule = null;
      selectedSportId = cred.sportId;
      await persist();
      unawaited(_syncBackgroundSchedule());
      await NativeBridge.startForeground('FuckZJU · 校园跑', '正在自动提交运动记录…');
      try {
        await _submitCredential(cred);
      } finally {
        await NativeBridge.stopForeground();
      }
      final ok = finished && (error == null || error!.isEmpty);
      await showRunAutoNotification(
        ok,
        ok ? '运动记录已自动提交：${cred.sportId}' : (error ?? '请打开应用查看日志'),
      );
      notifyListeners();
    } finally {
      _autoFiring = false;
    }
  }

  Future<bool> loginWithPassword(String user, String pass) async {
    if (loggingIn) return false;
    user = user.trim();
    if (user.isEmpty || pass.isEmpty) {
      _fail('请输入学号和密码');
      return false;
    }
    loggingIn = true;
    error = null;
    notifyListeners();
    try {
      final client = RunClient(baseUrl: baseUrl);
      _addLog('请求 NeverRun token...');
      final tokenResp = await client.getToken(user, pass);
      final tUsername = '${tokenResp['username'] ?? user}';
      final tToken = '${tokenResp['token'] ?? ''}';
      if (tToken.isEmpty) {
        throw const RunApiException('getToken 未返回 token');
      }
      final verify = await client.verifyToken(tUsername, tToken);
      final xh = '${verify['xh'] ?? tUsername}';
      final vToken = '${verify['token'] ?? tToken}';
      username = xh;
      token = vToken;
      error = null;
      await persist();
      _addLog('登录成功：$username');
      return true;
    } catch (e) {
      error = '$e';
      _addLog('登录失败：$e');
      return false;
    } finally {
      loggingIn = false;
      notifyListeners();
    }
  }

  Future<bool> importToken(String html) async {
    if (loggingIn) return false;
    final parsed = parseRunTokenFromHtml(html);
    if (parsed == null) {
      _fail('无法从源码中提取 token，请确认已完整复制 HTML 源码');
      return false;
    }
    loggingIn = true;
    error = null;
    notifyListeners();
    try {
      final client = RunClient(baseUrl: baseUrl);
      _addLog('校验导入的 Token...');
      final verify = await client.verifyToken(parsed.username, parsed.token);
      username = '${verify['xh'] ?? parsed.username}';
      token = '${verify['token'] ?? parsed.token}';
      error = null;
      await persist();
      _addLog('Token 导入成功：$username');
      return true;
    } catch (e) {
      error = '$e';
      _addLog('Token 导入失败：$e');
      return false;
    } finally {
      loggingIn = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    if (submitting) return;
    token = '';
    username = '';
    alreadyRuns = null;
    inSportTime = null;
    inSportTimeRaw = null;
    error = null;
    autoSchedule = null;
    _autoTimer?.cancel();
    _autoTimer = null;
    _addLog('已退出 NeverRun 登录');
    await persist();
    await _syncBackgroundSchedule();
    notifyListeners();
  }

  Future<void> refreshStatus() async {
    if (busy) return;
    if (token.isEmpty) {
      _fail('请先登录 NeverRun');
      return;
    }
    busy = true;
    error = null;
    notifyListeners();
    try {
      final client = RunClient(baseUrl: baseUrl);
      final results = await Future.wait([
        client.alreadyRuns(username, token),
        client.inSportTime(username, token),
      ]);
      final cnt = results[0]['count'];
      alreadyRuns = cnt is int ? cnt : int.tryParse('$cnt');
      inSportTimeRaw = results[1]['data'];
      inSportTime = _truthy(inSportTimeRaw);
      _addLog('已跑次数：${alreadyRuns ?? '未知'}，'
          '运动时间：${inSportTime == true ? '是' : '否'}');
    } catch (e) {
      error = '$e';
      _addLog('查询状态失败：$e');
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> requestSportId() async {
    if (requesting || submitting) return;
    if (token.isEmpty) {
      _fail('请先登录 NeverRun');
      return;
    }
    requesting = true;
    error = null;
    finished = false;
    notifyListeners();
    try {
      final client = RunClient(baseUrl: baseUrl);
      final resp = await client.requestSportId(username, token);
      final sid = '${resp['sport_id'] ?? ''}';
      final ts = '${resp['timestamp'] ?? ''}';
      if (sid.isEmpty) {
        throw const RunApiException('未返回 sport_id');
      }
      final cred = RunSportCredential(sportId: sid, timestamp: ts);
      credentials.add(cred);
      selectedSportId = sid;
      if (autoSubmitEnabled) {
        autoSchedule = RunAutoSchedule(
          sportId: sid,
          rawTimestamp: ts,
          submitAt: credentialReadyTime(cred),
        );
      }
      await persist();
      _armAutoTimer();
      unawaited(_syncBackgroundSchedule());
      _addLog('已获取运动凭证：$sid（$ts）');
    } catch (e) {
      error = '$e';
      _addLog('获取运动凭证失败：$e');
    } finally {
      requesting = false;
      notifyListeners();
    }
  }

  Future<void> submitSelected() async {
    if (submitting) return;
    if (token.isEmpty) {
      _fail('请先登录 NeverRun');
      return;
    }
    final cred = selectedCredential;
    if (cred == null) {
      _fail('请先获取运动凭证');
      return;
    }
    if (autoSchedule != null) {
      autoSchedule = null;
      await persist();
      _armAutoTimer();
      unawaited(_syncBackgroundSchedule());
    }
    await _submitCredential(cred);
  }

  Future<void> _submitCredential(RunSportCredential cred) async {
    if (submitting) return;
    if (token.isEmpty) {
      _fail('请先登录 NeverRun');
      return;
    }
    error = null;
    finished = false;
    submitting = true;
    steps = _freshSteps();
    notifyListeners();
    final ts = formatRunSubmitTimestamp(cred.timestamp);
    final payload = <String, dynamic>{
      'sport_id': cred.sportId,
      'username': username,
      'token': token,
      'timestamp': ts,
      if (customEnabled) ...{
        'distance_km': distanceKm,
        'pace_min_per_km': paceMinPerKm,
        'ignore_prejudgement': ignorePrejudgement,
      },
    };
    _addLog('提交运动记录：sport_id=${cred.sportId}，timestamp=$ts');
    final client = RunClient(baseUrl: baseUrl);
    final done = Completer<void>();
    _submitDone = done;
    _sub = client.submitSport(payload).listen(
      (ev) => _handleSseEvent(ev, cred),
      onError: (Object e) {
        error = '$e';
        _addLog('提交流错误：$e');
        submitting = false;
        notifyListeners();
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        submitting = false;
        notifyListeners();
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    await done.future;
    if (identical(_submitDone, done)) _submitDone = null;
    _sub = null;
    submitting = false;
    notifyListeners();
  }

  Future<void> stopSubmit() async {
    final sub = _sub;
    _sub = null;
    try {
      await sub?.cancel();
    } catch (_) {}
    submitting = false;
    _addLog('已停止提交');
    notifyListeners();
    final done = _submitDone;
    if (done != null && !done.isCompleted) done.complete();
  }

  void _handleSseEvent(Map<String, dynamic> ev, RunSportCredential cred) {
    final type = '${ev['type'] ?? ''}';
    final stepKey = '${ev['step'] ?? ''}';
    final message = ev['message'] == null ? '' : '${ev['message']}';
    final idx = steps.indexWhere((s) => s.key == stepKey);
    if (idx >= 0) {
      final step = steps[idx];
      final wasActive = step.status == 'active';
      if (type == 'info') {
        step.status = 'active';
        if (!wasActive) _addLog('开始：${step.title}');
      } else if (type == 'success') {
        step.status = 'success';
        if (message.isNotEmpty) step.detail = message;
        _addLog('完成：${step.title}${message.isNotEmpty ? ' - $message' : ''}');
      } else if (type == 'error') {
        step.status = 'error';
        if (message.isNotEmpty) step.detail = message;
      }
    }
    if (type == 'error') {
      error = message.isNotEmpty ? message : '提交失败';
      _addLog('失败：$error');
    } else if (type == 'done') {
      finished = true;
      cred.used = true;
      unawaited(persist());
      _addLog('运动记录提交完成');
    }
    notifyListeners();
  }

  Future<void> clearUsedCredentials() async {
    if (submitting) return;
    credentials.removeWhere((c) => c.used);
    if (selectedCredential == null) selectedSportId = null;
    await persist();
    notifyListeners();
  }
}
