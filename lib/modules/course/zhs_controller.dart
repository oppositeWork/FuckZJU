import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:path_provider/path_provider.dart';

import 'package:fuckzju/modules/common/native_bridge.dart';
import 'package:fuckzju/modules/common/task_notifier.dart';
import 'package:fuckzju/modules/course/zhs_client.dart';
import 'package:fuckzju/modules/course/zhs_models.dart';

/// 智慧树模块状态管理：多账号、Cookie 持久化、课程列表、任务运行与日志。
class ZhsController extends ChangeNotifier {
  ZhsController._();

  static final ZhsController instance = ZhsController._();
  static const String _boxName = 'fzju_zhs';
  static const String _aiApiKey = 'ai_api';

  Box? _box;
  Directory? _docsDir;

  bool loaded = false;
  bool running = false;
  bool fetching = false;
  bool fetchingAi = false;
  bool loggingIn = false;
  String statusText = '未登录';
  String? progressLabel;
  double progressRatio = 0;
  Uint8List? qrImage;
  String qrStatus = '';
  List<ZhsAccount> accounts = [];
  int activeIndex = 0;
  final List<String> logs = [];
  List<ZhsAiCourse> aiCourses = [];
  int aiDetectTick = 0;

  ZhsFucker? _client;
  ZhsFucker? _loginClient;
  DateTime _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastFgUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  ZhsAccount get account =>
      accounts.isEmpty ? (accounts..add(ZhsAccount(label: '账号 1'))).first : accounts[activeIndex.clamp(0, accounts.length - 1)];

  bool get isLoggedIn => account.cookies.isNotEmpty;

  Future<void> init() async {
    if (loaded) return;
    try {
      _box = await Hive.openBox(_boxName);
      _docsDir = await getApplicationDocumentsDirectory();
      final raw = _box!.get('accounts');
      if (raw is List && raw.isNotEmpty) {
        accounts = [
          for (final a in raw)
            if (a is Map) ZhsAccount.fromJson(Map<String, dynamic>.from(a))
        ];
      }
      activeIndex = (_box!.get('active_index') as int?) ?? 0;
      if (accounts.isEmpty) accounts = [ZhsAccount(label: '账号 1')];
      if (activeIndex < 0 || activeIndex >= accounts.length) activeIndex = 0;
      final rawAi = _box!.get(_aiApiKey);
      if (rawAi is Map) {
        _applyAiApi(
            ZhsAiConfig.fromJson(Map<String, dynamic>.from(rawAi)));
      } else {
        await _box!.put(_aiApiKey, account.config.ai.toJson());
      }
    } catch (e) {
      if (accounts.isEmpty) accounts = [ZhsAccount(label: '账号 1')];
      debugPrint('ZhsController init failed: $e');
    }
    statusText = isLoggedIn ? '已保存登录状态' : '未登录';
    loaded = true;
    notifyListeners();
  }

  Future<void> persist() async {
    try {
      await _box?.put('accounts', accounts.map((e) => e.toJson()).toList());
      await _box?.put('active_index', activeIndex);
    } catch (e) {
      debugPrint('ZhsController persist failed: $e');
    }
  }

  /// 全局 AI API 配置（OpenAI 兼容接口 / Moonshot），所有账号共用。
  ZhsAiConfig get aiApi => account.config.ai;

  void _applyAiApi(ZhsAiConfig shared) {
    for (final a in accounts) {
      final ai = a.config.ai;
      ai.useStream = shared.useStream;
      ai.openaiBase = shared.openaiBase;
      ai.openaiKey = shared.openaiKey;
      ai.openaiModel = shared.openaiModel;
      ai.moonshotBase = shared.moonshotBase;
      ai.moonshotKey = shared.moonshotKey;
      ai.deleteAfterConvert = shared.deleteAfterConvert;
    }
  }

  Future<void> updateAiApi({
    required bool useStream,
    required String openaiBase,
    required String openaiKey,
    required String openaiModel,
    required String moonshotBase,
    required String moonshotKey,
    required bool deleteAfterConvert,
  }) async {
    final shared = ZhsAiConfig(
      useStream: useStream,
      openaiBase: openaiBase.trim().isEmpty
          ? 'https://api.openai.com'
          : openaiBase.trim(),
      openaiKey: openaiKey.trim(),
      openaiModel: openaiModel.trim(),
      moonshotBase: moonshotBase.trim().isEmpty
          ? 'https://api.moonshot.cn/v1'
          : moonshotBase.trim(),
      moonshotKey: moonshotKey.trim(),
      deleteAfterConvert: deleteAfterConvert,
    );
    _applyAiApi(shared);
    await persist();
    try {
      await _box?.put(_aiApiKey, shared.toJson());
    } catch (_) {}
    notifyListeners();
  }

  Future<void> save() async {
    await persist();
    notifyListeners();
  }

  void setActive(int index) {
    if (running || loggingIn) return;
    if (index < 0 || index >= accounts.length) return;
    activeIndex = index;
    aiCourses = [];
    statusText = isLoggedIn ? '已保存登录状态' : '未登录';
    unawaited(persist());
    notifyListeners();
  }

  void addAccount() {
    if (running) return;
    accounts.add(ZhsAccount(label: '账号 ${accounts.length + 1}'));
    activeIndex = accounts.length - 1;
    aiCourses = [];
    statusText = '未登录';
    unawaited(persist());
    notifyListeners();
  }

  void removeAccount(int index) {
    if (running || accounts.length <= 1) return;
    if (index < 0 || index >= accounts.length) return;
    accounts.removeAt(index);
    if (activeIndex >= accounts.length) activeIndex = accounts.length - 1;
    if (activeIndex < 0) activeIndex = 0;
    aiCourses = [];
    statusText = isLoggedIn ? '已保存登录状态' : '未登录';
    unawaited(persist());
    notifyListeners();
  }

  void clearLogs() {
    logs.clear();
    notifyListeners();
  }

  void _addLog(String line) {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    logs.add('[${two(now.hour)}:${two(now.minute)}:${two(now.second)}] $line');
    if (logs.length > 600) {
      logs.removeRange(0, logs.length - 600);
    }
    notifyListeners();
  }

  void _onProgress(String label, double ratio) {
    progressLabel = label;
    progressRatio = ratio;
    final now = DateTime.now();
    if (now.difference(_lastProgressNotify).inMilliseconds >= 500) {
      _lastProgressNotify = now;
      notifyListeners();
    }
    if (now.difference(_lastFgUpdate).inMilliseconds >= 2000) {
      _lastFgUpdate = now;
      unawaited(NativeBridge.updateForeground(
          'FuckZJU 刷课中', '$label ${(ratio * 100).toStringAsFixed(0)}%'));
    }
  }

  ZhsFucker _newClient() => ZhsFucker(
        cfg: account.config,
        onLog: _addLog,
        onProgress: _onProgress,
        cacheDir: _docsDir ?? Directory.systemTemp,
      );

  /// 准备一个可用客户端：优先使用已保存的 Cookie，否则尝试用账号密码登录。
  Future<ZhsFucker> _ensureClient() async {
    final acc = account;
    final client = _newClient();
    if (acc.cookies.isNotEmpty) {
      try {
        client.useCookies(Map<String, String>.from(acc.cookies));
        statusText = '已登录';
        return client;
      } catch (e) {
        acc.cookies = {};
        await persist();
        _addLog('保存的 Cookie 无效：$e');
      }
    }
    if (acc.username.isEmpty || acc.password.isEmpty) {
      throw Exception('请先登录智慧树（密码或扫码）');
    }
    await client.loginPassword(acc.username, acc.password);
    if (acc.saveCookies) {
      acc.cookies = client.exportCookies();
      await persist();
    }
    statusText = '已登录';
    return client;
  }

  Future<void> loginWithPassword() async {
    if (loggingIn || running) return;
    final acc = account;
    if (acc.username.trim().isEmpty || acc.password.isEmpty) {
      _addLog('请先填写智慧树账号和密码');
      return;
    }
    loggingIn = true;
    qrStatus = '';
    notifyListeners();
    try {
      final client = _newClient();
      _addLog('正在使用账号密码登录 ${acc.username} ...');
      await client.loginPassword(acc.username.trim(), acc.password);
      if (acc.saveCookies) {
        acc.cookies = client.exportCookies();
        await persist();
      }
      statusText = '已登录';
      _addLog('登录成功');
      unawaited(fetchAiCourses(client: client));
    } on ZhsCancelled {
      _addLog('登录已取消');
    } catch (e) {
      _addLog('登录失败：$e');
      statusText = '登录失败';
    } finally {
      loggingIn = false;
      notifyListeners();
    }
  }

  /// 使用原生 WebView 完成网页登录并导入 Cookie。
  Future<void> loginWithWeb() async {
    if (loggingIn || running) return;
    final acc = account;
    loggingIn = true;
    qrStatus = '';
    notifyListeners();
    try {
      _addLog('打开智慧树网页登录...');
      final cookies = await NativeBridge.zhsWebLogin(
        username: acc.username.trim(),
        password: acc.password,
      );
      if (cookies == null || cookies.isEmpty) {
        _addLog('网页登录已取消或未获取到 Cookie');
        return;
      }
      final client = _newClient();
      client.useCookies(cookies);
      if (acc.saveCookies) {
        acc.cookies = client.exportCookies();
        await persist();
      }
      statusText = '已登录';
      _addLog('网页登录成功（已获取 ${cookies.length} 个 Cookie）');
      unawaited(fetchAiCourses(client: client));
    } on ZhsLoginException catch (e) {
      _addLog('网页登录失败：$e');
      statusText = '登录失败';
    } catch (e) {
      _addLog('网页登录失败：$e');
      statusText = '登录失败';
    } finally {
      loggingIn = false;
      notifyListeners();
    }
  }

  Future<void> loginWithQr() async {
    if (loggingIn || running) return;
    final acc = account;
    loggingIn = true;
    qrImage = null;
    qrStatus = '正在获取二维码...';
    _loginClient?.cancel();
    final client = _newClient();
    _loginClient = client;
    notifyListeners();
    try {
      _addLog('开始扫码登录');
      await client.loginQr(        onQr: (Uint8List img, String token) async {
          qrImage = img;
          notifyListeners();
        },
        onStatus: (s) {
          qrStatus = s;
          _addLog(s);
          notifyListeners();
        },
      );
      if (acc.saveCookies) {
        acc.cookies = client.exportCookies();
        await persist();
      }
      statusText = '已登录';
      qrStatus = '登录成功';
      unawaited(fetchAiCourses(client: client));
    } on ZhsCancelled {
      qrStatus = '已取消';
      _addLog('扫码登录已取消');
    } catch (e) {
      qrStatus = '登录失败：$e';
      _addLog('扫码登录失败：$e');
    } finally {
      loggingIn = false;
      qrImage = null;
      if (_loginClient == client) _loginClient = null;
      notifyListeners();
    }
  }

  void cancelQrLogin() {
    _loginClient?.cancel();
  }

  Future<void> logout() async {
    if (running) return;
    final acc = account;
    acc.cookies = {};
    await persist();
    statusText = '未登录';
    _addLog('已退出登录');
    notifyListeners();
  }

  /// 校验当前登录状态（Cookie 或重新自动登录）。
  Future<void> verifyLogin() async {
    if (running || fetching) return;
    fetching = true;
    notifyListeners();
    try {
      final client = await _ensureClient();
      final list = await client.getZhidaoList();
      _addLog('登录有效，知到课程 ${list.length} 门');
    } catch (e) {
      _addLog('登录校验失败：$e');
      statusText = '登录已失效';
    } finally {
      fetching = false;
      notifyListeners();
    }
  }

  /// 拉取知到 / 翻转课程列表。
  Future<void> fetchCourses() async {
    if (running || fetching) return;
    fetching = true;
    notifyListeners();
    try {
      final client = await _ensureClient();
      final acc = account;
      final oldSelection = <String, bool>{
        for (final c in acc.courses) '${c.kind}:${c.id}': c.selected
      };
      final courses = <ZhsCourse>[];
      _addLog('正在获取知到课程列表...');
      try {
        final zhidao = await client.getZhidaoList();
        for (final c in zhidao) {
          final id = '${c['secret']}';
          final name = '${c['courseName'] ?? id}';
          courses.add(ZhsCourse(
            id: id,
            name: name,
            kind: 'zhidao',
            selected: oldSelection['zhidao:$id'] ?? false,
          ));
        }
      } catch (e) {
        _addLog('获取知到课程失败：$e');
      }
      _addLog('正在获取翻转课程列表...');
      try {
        final hike = await client.getHikeList();
        for (final c in hike) {
          final id = '${c['courseId']}';
          final name = '${c['courseName'] ?? id}';
          courses.add(ZhsCourse(
            id: id,
            name: name,
            kind: 'hike',
            selected: oldSelection['hike:$id'] ?? false,
          ));
        }
      } catch (e) {
        _addLog('获取翻转课程失败：$e');
      }
      acc.courses = courses;
      await persist();
      _addLog('课程列表更新完成，共 ${courses.length} 门');
    } catch (e) {
      _addLog('获取课程失败：$e');
    } finally {
      fetching = false;
      notifyListeners();
    }
  }

  /// 检测当前账号可用的 AI 课程，并自动填入课程 ID / 班级 ID。
  Future<void> fetchAiCourses({ZhsFucker? client}) async {
    if (running || fetching || fetchingAi) return;
    final acc = account;
    fetchingAi = true;
    notifyListeners();
    try {
      final c = client ?? await _ensureClient();
      _addLog('正在自动检测 AI 课程...');
      final raw = await c.getZhidaoAiList();
      if (!identical(acc, account)) return;
      final list = _parseAiCourses(raw);
      aiCourses = list;
      if (list.isEmpty) {
        _addLog('未检测到 AI 课程（返回：${_briefAiRaw(raw)}）');
        return;
      }
      _addLog('检测到 ${list.length} 门 AI 课程：'
          '${list.map((e) => '${e.name}（${e.courseId}/${e.classId}）').join('、')}');
      if (list.length == 1) {
        acc.aiCourseId = '${list.first.courseId}';
        acc.aiClassId = '${list.first.classId}';
        aiDetectTick++;
        await persist();
        _addLog('已自动填入 AI 课程 ID：${list.first.courseId} / ${list.first.classId}');
      }
    } on ZhsCaptchaRequired {
      _addLog('检测 AI 课程需要图形验证码，请先使用网页登录');
    } catch (e) {
      _addLog('自动检测 AI 课程失败：$e');
    } finally {
      fetchingAi = false;
      notifyListeners();
    }
  }

  static int? _firstAiInt(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v == null) continue;
      if (v is int) return v;
      if (v is num) return v.toInt();
      final parsed = int.tryParse('$v'.trim());
      if (parsed != null) return parsed;
    }
    return null;
  }

  static String? _firstAiString(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v == null) continue;
      final s = '$v'.trim();
      if (s.isNotEmpty && s != 'null') return s;
    }
    return null;
  }

  static List<ZhsAiCourse> _parseAiCourses(dynamic raw) {
    final out = <ZhsAiCourse>[];
    final seen = <String>{};

    void walk(dynamic node,
        {int? courseId, int? classId, String? name}) {
      if (node is List) {
        for (final e in node) {
          walk(e, courseId: courseId, classId: classId, name: name);
        }
        return;
      }
      if (node is! Map) return;
      final m = Map<String, dynamic>.from(node);
      final cid = _firstAiInt(m, const [
            'courseId',
            'course_id',
            'courseid',
            'courseID',
            'aiCourseId',
          ]) ??
          (courseId == null ? _firstAiInt(m, const ['id', 'cid']) : null) ??
          courseId;
      final kid = _firstAiInt(m, const [
            'classId',
            'class_id',
            'classid',
            'classID',
            'aiClassId',
          ]) ??
          classId;
      final cname = _firstAiString(m, const [
            'courseName',
            'course_name',
            'courseTitle',
            'course_title',
            'name',
            'title',
          ]) ??
          name;
      if (cid != null && kid != null) {
        final key = '$cid/$kid';
        if (seen.add(key)) {
          out.add(ZhsAiCourse(
            courseId: cid,
            classId: kid,
            name: cname ?? 'AI 课程 $cid',
          ));
        }
        return;
      }
      for (final v in m.values) {
        if (v is Map || v is List) {
          walk(v, courseId: cid, classId: kid, name: cname);
        }
      }
    }

    walk(raw);
    return out;
  }

  static String _briefAiRaw(dynamic raw) {
    if (raw == null) return 'null';
    if (raw is List) return 'list(${raw.length})';
    if (raw is Map) {
      final keys = raw.keys.take(8).map((k) => '$k').join(', ');
      final shown = keys.length > 160 ? '${keys.substring(0, 160)}…' : keys;
      return 'map{$shown}';
    }
    final s = '$raw';
    return s.length > 160 ? '${s.substring(0, 160)}…' : s;
  }

  void toggleCourse(ZhsCourse course, bool selected) {
    course.selected = selected;
    unawaited(persist());
    notifyListeners();
  }

  void selectAllCourses(bool selected) {
    for (final c in account.courses) {
      c.selected = selected;
    }
    unawaited(persist());
    notifyListeners();
  }

  Future<void> _runTask(String title, Future<void> Function(ZhsFucker client) body) async {
    if (running) return;
    running = true;
    progressLabel = null;
    progressRatio = 0;
    _lastFgUpdate = DateTime.fromMillisecondsSinceEpoch(0);
    unawaited(NativeBridge.startForeground('FuckZJU 刷课中', title));
    notifyListeners();
    final client = _newClient();
    _client = client;
    try {
      final acc = account;
      if (acc.cookies.isNotEmpty) {
        try {
          client.useCookies(Map<String, String>.from(acc.cookies));
          statusText = '已登录';
        } catch (e) {
          _addLog('保存的 Cookie 无效：$e');
          acc.cookies = {};
          await persist();
        }
      }
      await body(client);
    } on ZhsCancelled {
      _addLog('任务已停止');
    } catch (e) {
      _addLog('任务异常结束：$e');
    } finally {
      running = false;
      _client = null;
      progressLabel = null;
      unawaited(NativeBridge.stopForeground());
      unawaited(TaskNotifier.show(
        title,
        logs.isNotEmpty ? logs.last : '任务已结束',
      ));
      notifyListeners();
    }
  }

  Future<void> startSelectedCourses() async {
    if (running) return;
    final selected = account.courses.where((c) => c.selected).toList();
    if (selected.isEmpty) {
      _addLog('请先获取课程列表并勾选要刷的课程');
      return;
    }
    _addLog('开始刷课，共 ${selected.length} 门课程');
    await _runTask('智慧树刷课', (client) async {
      // 登录由客户端内部按需处理
      final acc = account;
      if (acc.cookies.isEmpty) {
        if (acc.username.isEmpty || acc.password.isEmpty) {
          throw Exception('请先登录智慧树');
        }
        await client.loginPassword(acc.username, acc.password);
        if (acc.saveCookies) {
          acc.cookies = client.exportCookies();
          await persist();
        }
        statusText = '已登录';
      }
      for (final c in selected) {
        _addLog('=== 开始课程：${c.name} ===');
        await client.fuckCourse(c.id);
      }
      _addLog('全部选中课程已处理完成');
    });
  }

  Future<void> startAiCourse() async {
    if (running) return;
    final acc = account;
    final courseId = int.tryParse(acc.aiCourseId.trim());
    final classId = int.tryParse(acc.aiClassId.trim());
    if (courseId == null || classId == null) {
      _addLog('请填写正确的 AI 课程 ID 和班级 ID');
      return;
    }
    _addLog('开始刷 AI 课程 ($courseId / $classId)');
    await _runTask('智慧树 AI 课程', (client) async {
      if (acc.cookies.isEmpty) {
        if (acc.username.isEmpty || acc.password.isEmpty) {
          throw Exception('请先登录智慧树');
        }
        await client.loginPassword(acc.username, acc.password);
        if (acc.saveCookies) {
          acc.cookies = client.exportCookies();
          await persist();
        }
        statusText = '已登录';
      }
      await client.fuckAiCourse(courseId, classId, noExam: acc.noExam);
      _addLog('AI 课程已处理完成');
    });
  }

  void stop() {
    _client?.cancel();
    _loginClient?.cancel();
  }

  Future<void> sendTestPush() async {
    final client = _newClient();
    await client.sendPush('FuckZJU 测试推送', '这是一条来自 FuckZJU 的测试推送');
    _addLog('已发送测试推送（如已启用 PushPlus / Bark）');
  }
}
