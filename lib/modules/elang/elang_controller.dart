import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import 'package:fuckzju/modules/account/account_service.dart';
import 'package:fuckzju/modules/course/zhs_controller.dart';
import 'package:fuckzju/modules/elang/elang_ai.dart';
import 'package:fuckzju/modules/elang/elang_captcha.dart';
import 'package:fuckzju/modules/elang/elang_captcha_dialog.dart';
import 'package:fuckzju/modules/elang/elang_client.dart';
import 'package:fuckzju/modules/elang/elang_crypto.dart';
import 'package:fuckzju/modules/elang/elang_models.dart';
import 'package:fuckzju/utils/global.dart';

/// 慧学外语（elang）阅读自动练习：统一身份认证登录、批量队列、120s 会话门禁。
class ElangController extends ChangeNotifier {
  ElangController._();

  static final ElangController instance = ElangController._();
  static const String _boxName = 'fzju_elang';
  static const int minSessionSeconds = 120;
  static const int maxConcurrency = 5;
  static const List<int> concurrencyOptions = [1, 2, 3, 4, 5];

  Box? _box;
  bool loaded = false;

  String token = '';
  int sid = 0;
  DateTime? tokenExpiry;

  bool useAi = true;
  bool useOcr = true;
  int concurrency = 3;

  bool loggingIn = false;
  bool loadingSubjects = false;
  bool running = false;
  bool _stopRequested = false;
  bool _abortAll = false;

  String? progressLabel;
  double progressRatio = 0;
  int countdownSeconds = 0;
  String? error;

  final Map<int, String> _activeStatuses = {};
  int _batchTotal = 0;
  int _completedCount = 0;
  int _workerCount = 0;
  Future<void> _captchaTail = Future<void>.value();

  List<ElangSubject> subjects = [];
  List<ElangResultItem> results = [];
  final List<String> logs = [];

  ElangClient? _client;

  List<String> get activeTaskStatuses =>
      List.unmodifiable(_activeStatuses.values);

  bool get hasToken => token.isNotEmpty;
  bool get isTokenExpired =>
      hasToken && tokenExpiry != null && !DateTime.now().isBefore(tokenExpiry!);
  bool get isLoggedIn => hasToken && !isTokenExpired;

  String get statusText {
    if (loggingIn) return '登录中…';
    if (running) return progressLabel ?? '运行中…';
    if (isLoggedIn) return '已登录';
    if (hasToken && isTokenExpired) return '登录已过期';
    return '未登录';
  }

  bool get canRunTasks => isLoggedIn && !running;

  Future<void> init() async {
    if (loaded) return;
    try {
      _box = await Hive.openBox(_boxName);
      final raw = _box!.get('config');
      if (raw is Map) {
        token = '${raw['token'] ?? ''}'.trim();
        sid = int.tryParse('${raw['sid'] ?? 0}') ?? 0;
        useAi = raw['use_ai'] != false;
        useOcr = raw['use_ocr'] != false;
        final c = int.tryParse('${raw['concurrency'] ?? 3}') ?? 3;
        concurrency = c < 1 ? 1 : (c > maxConcurrency ? maxConcurrency : c);
      }
      tokenExpiry = token.isEmpty ? null : elangTokenExpiry(token);
    } catch (e) {
      debugPrint('ElangController init failed: $e');
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> persist() async {
    try {
      _box ??= await Hive.openBox(_boxName);
      await _box!.put('config', {
        'token': token,
        'sid': sid,
        'use_ai': useAi,
        'use_ocr': useOcr,
        'concurrency': concurrency,
      });
    } catch (e) {
      debugPrint('ElangController persist failed: $e');
    }
  }

  void _addLog(String line) {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    logs.add('[${two(now.hour)}:${two(now.minute)}:${two(now.second)}] $line');
    if (logs.length > 500) {
      logs.removeRange(0, logs.length - 500);
    }
    notifyListeners();
  }

  void clearLogs() {
    logs.clear();
    notifyListeners();
  }

  void clearError() {
    if (error == null) return;
    error = null;
    notifyListeners();
  }

  String _err(Object e) => e is ElangException ? e.message : '$e';

  ElangClient _requireClient() {
    if (!isLoggedIn) {
      throw ElangException(
        isTokenExpired ? '登录已过期，请重新登录' : '请先登录 elang',
        kind: ElangErrorKind.auth,
      );
    }
    return _client ??= ElangClient(token: token, sid: sid);
  }

  Future<void> loginWithUnified() async {
    if (loggingIn || running) return;
    loggingIn = true;
    error = null;
    notifyListeners();
    try {
      final zju = await AccountService.instance.loadZju();
      final u = zju.username.trim();
      if (u.isEmpty || zju.password.isEmpty) {
        throw const ElangException(
          '账号中心尚未绑定统一身份认证账号，请先在账号中心保存学号和密码',
          kind: ElangErrorKind.auth,
        );
      }
      _addLog('正在使用统一身份认证登录 elang（$u）…');
      final res =
          await ElangClient.loginWithCas(u, zju.password, onLog: _addLog);
      token = res.token;
      sid = res.sid;
      tokenExpiry = elangTokenExpiry(token);
      _client = null;
      await persist();
      _addLog('elang 登录成功（sid=$sid）');
      loggingIn = false;
      notifyListeners();
      await loadSubjects();
    } catch (e) {
      error = _err(e);
      _addLog('登录失败：$error');
    } finally {
      loggingIn = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    if (running || loggingIn) return;
    token = '';
    sid = 0;
    tokenExpiry = null;
    _client = null;
    subjects = [];
    results = [];
    error = null;
    await persist();
    _addLog('已退出登录');
    notifyListeners();
  }

  Future<void> setUseAi(bool v) async {
    if (useAi == v) return;
    useAi = v;
    await persist();
    notifyListeners();
  }

  Future<void> setUseOcr(bool v) async {
    if (useOcr == v) return;
    useOcr = v;
    await persist();
    notifyListeners();
  }

  Future<void> setConcurrency(int value) async {
    if (running) return;
    final v = value < 1 ? 1 : (value > maxConcurrency ? maxConcurrency : value);
    if (concurrency == v) return;
    concurrency = v;
    await persist();
    notifyListeners();
  }

  Future<void> loadSubjects() async {
    if (!isLoggedIn || loadingSubjects) return;
    loadingSubjects = true;
    error = null;
    notifyListeners();
    try {
      final list = await _requireClient().fetchSubjects();
      subjects = list;
      _addLog('已加载 ${subjects.length} 个阅读主题');
    } catch (e) {
      error = _err(e);
      _addLog('加载主题失败：$error');
    } finally {
      loadingSubjects = false;
      notifyListeners();
    }
  }

  Future<List<ElangResource>> loadResources(int subjectId) async {
    return _requireClient().fetchResources(subjectId);
  }

  void stopRun() {
    if (!running || _stopRequested) return;
    _stopRequested = true;
    _syncProgressLabel();
    _addLog('收到停止请求，将停止所有进行中任务（未提交的资源不会写入记录）');
    notifyListeners();
  }

  void _checkStop() {
    if (_stopRequested) throw const ElangCancelled('用户停止');
    if (_abortAll) throw const ElangCancelled('登录态失效，中止');
  }

  Future<void> _cancelableDelay(Duration duration) async {
    final end = DateTime.now().add(duration);
    while (DateTime.now().isBefore(end)) {
      _checkStop();
      final left = end.difference(DateTime.now());
      final step = left > const Duration(milliseconds: 200)
          ? const Duration(milliseconds: 200)
          : left;
      if (step <= Duration.zero) break;
      await Future<void>.delayed(step);
    }
    _checkStop();
  }

  void _syncProgressLabel() {
    if (!running) {
      progressLabel = null;
      return;
    }
    if (_stopRequested) {
      progressLabel = '正在停止（等待当前步骤结束）…';
      return;
    }
    if (_activeStatuses.length == 1) {
      progressLabel = _activeStatuses.values.first;
    } else if (_activeStatuses.length > 1) {
      progressLabel = '并行运行中：${_activeStatuses.length}/$_workerCount 进行中 · '
          '已完成 $_completedCount/$_batchTotal';
    } else {
      progressLabel = '准备任务中…';
    }
  }

  void _setTaskStatus(int index, String label) {
    _activeStatuses[index] = label;
    _syncProgressLabel();
    notifyListeners();
  }

  Future<void> startBatch(List<ElangResource> resources) async {
    if (running) return;
    if (!isLoggedIn) {
      error = isTokenExpired ? '登录已过期，请重新登录' : '请先登录 elang';
      _addLog(error!);
      notifyListeners();
      return;
    }
    if (resources.isEmpty) return;
    if (useAi) {
      final ai = ZhsController.instance.aiApi;
      if (ai.openaiKey.trim().isEmpty || ai.openaiModel.trim().isEmpty) {
        error =
            '未配置 AI 接口：请在「设置 → 智慧树刷课 → AI 答题 API 设置」中填写，或关闭「使用 AI 作答」改用标准答案';
        _addLog(error!);
        notifyListeners();
        return;
      }
    }
    final workerCount = concurrency < 1
        ? 1
        : (concurrency > resources.length
            ? resources.length
            : (concurrency > maxConcurrency ? maxConcurrency : concurrency));
    running = true;
    _stopRequested = false;
    _abortAll = false;
    error = null;
    results = [];
    countdownSeconds = 0;
    _activeStatuses.clear();
    _batchTotal = resources.length;
    _completedCount = 0;
    _workerCount = workerCount;
    progressLabel = '准备并行任务…';
    progressRatio = 0;
    _addLog('开始批量练习：共 ${resources.length} 篇 | '
        '并发 $workerCount${workerCount > 1 ? '（并行）' : '（顺序）'} | '
        '答案来源：${useAi ? 'AI' : '标准答案'} | '
        '验证码：${useOcr ? '离线 OCR' : '人工输入'}');
    notifyListeners();
    final slots = List<ElangResultItem?>.filled(resources.length, null);
    var nextIndex = 0;
    Future<void> worker() async {
      while (true) {
        if (_stopRequested || _abortAll) break;
        if (!isLoggedIn) {
          if (!_abortAll) {
            _abortAll = true;
            _addLog('登录已过期，停止剩余任务');
          }
          break;
        }
        if (nextIndex >= resources.length) break;
        final index = nextIndex++;
        final r = resources[index];
        final prefix = '[${index + 1}/${resources.length}] ${r.name}';
        _activeStatuses[index] = '$prefix · 准备中';
        _syncProgressLabel();
        notifyListeners();
        try {
          final item = await _runOne(
            r,
            prefix: prefix,
            index: index,
          );
          slots[index] = item;
          _addLog('$prefix 完成：${item.rightCount}/${item.totalCount} 正确'
              '${item.createTime.isNotEmpty ? '（${item.createTime}）' : ''}');
        } on ElangCancelled catch (e) {
          _addLog('$prefix 已停止（未提交：${e.message}）');
          break;
        } on Object catch (e) {
          if (_stopRequested || _abortAll || e is ElangCancelled) {
            final reason = e is ElangCancelled ? e.message : '已停止';
            _addLog('$prefix 已停止（未提交：$reason）');
            break;
          }
          final msg = _err(e);
          _addLog('$prefix 失败：$msg');
          slots[index] = ElangResultItem(
            resourceId: r.id,
            name: r.name,
            ok: false,
            error: msg,
          );
          if (e is ElangException && e.kind == ElangErrorKind.auth) {
            _abortAll = true;
            _addLog('登录态无效，停止剩余任务');
          }
        } finally {
          _activeStatuses.remove(index);
          _syncProgressLabel();
          notifyListeners();
        }
        if (slots[index] != null) {
          _completedCount++;
          progressRatio = _batchTotal <= 0
              ? 1
              : (_completedCount / _batchTotal).clamp(0.0, 1.0);
        }
        results = [
          for (final s in slots)
            if (s != null) s,
        ];
        _syncProgressLabel();
        notifyListeners();
        if (nextIndex < resources.length && !_stopRequested && !_abortAll) {
          try {
            await _cancelableDelay(const Duration(seconds: 2));
          } on ElangCancelled {
            break;
          }
        }
      }
    }

    try {
      await Future.wait([
        for (var i = 0; i < workerCount; i++) worker(),
      ]);
    } finally {
      running = false;
      _stopRequested = false;
      _abortAll = false;
      progressLabel = null;
      progressRatio = 0;
      countdownSeconds = 0;
      _activeStatuses.clear();
      _batchTotal = 0;
      _completedCount = 0;
      _workerCount = 0;
      _addLog('批量练习结束：成功 ${results.where((e) => e.ok).length} 篇，'
          '失败 ${results.where((e) => !e.ok).length} 篇');
      notifyListeners();
    }
  }

  Future<ElangResultItem> _runOne(
    ElangResource r, {
    required String prefix,
    required int index,
  }) async {
    final client = _requireClient();
    _checkStop();
    _setTaskStatus(index, '$prefix · 拉取题目');
    final jobs = await client.fetchJobs(r.id);
    _checkStop();
    final questions = jobs.questions;
    final unsupported = questions.where((q) => !q.isSupported).toList();
    if (unsupported.isNotEmpty) {
      final types = unsupported.map((q) => q.typeId).toSet().join(',');
      throw ElangException('含不支持的题型：$types');
    }
    final article = elangStripHtml(jobs.articleHtml);
    final resourceName = (jobs.resource?.name.isNotEmpty ?? false)
        ? jobs.resource!.name
        : r.name;
    List<Map<String, dynamic>> payload;
    int expectedRight;
    if (questions.isEmpty) {
      payload = elangMarkerPayload(sid: sid, resourceId: r.id);
      expectedRight = 1;
      _addLog('$prefix · 无题目资源（正文 ${article.length} 字符）→ 999 标记');
    } else {
      _addLog('$prefix · 共 ${questions.length} 题，正文 ${article.length} 字符');
      _setTaskStatus(index, '$prefix · 作答中');
      final Map<int, String> answers;
      if (useAi) {
        final ai = ZhsController.instance.aiApi;
        answers = await ElangAiSolver.solve(
          articleText: article,
          questions: questions,
          baseUrl: ai.openaiBase,
          apiKey: ai.openaiKey,
          model: ai.openaiModel,
        );
        _addLog('$prefix · AI 作答完成');
      } else {
        try {
          answers = elangStandardAnswers(questions);
        } on FormatException catch (e) {
          throw ElangException('标准答案异常：${e.message}');
        }
        _addLog('$prefix · 已采用下发标准答案');
      }
      _checkStop();
      payload =
          elangBuildPayload(questions, answers, sid: sid, resourceId: r.id);
      expectedRight = payload.where((e) => e['is_right'] == 1).length;
      _addLog('$prefix · ${questions.length} 题 → ${payload.length} 条答案记录，'
          '预计 $expectedRight/${payload.length} 正确');
    }

    _setTaskStatus(index, '$prefix · 创建学习记录');
    final logId = await client.createStudyLog(r.id);
    final t0 = DateTime.now();
    _addLog('$prefix · 学习记录已创建（log_id=$logId）');

    _checkStop();
    _setTaskStatus(index, '$prefix · 风控校验');
    final access = await client.saveAccessLog(r.id);
    if ('${access ?? ''}'.trim() == '2') {
      final history = await client.fetchHistory(r.id);
      if (history.isEmpty) {
        _addLog('$prefix · 触发图形验证码');
        await _passCaptcha(client, prefix);
      } else {
        _addLog('$prefix · 风控返回 2，已有历史记录 → 放行');
      }
    }

    await _enforceMinSession(t0, prefix, index);
    _checkStop();

    _setTaskStatus(index, '$prefix · 提交答案');
    await client.saveAnswers(payload);
    _addLog('$prefix · 答案已提交');
    await client.updateUserStudy(logId);
    _addLog('$prefix · 已结束学习计时');

    _setTaskStatus(index, '$prefix · 核验历史');
    final history = await client.fetchHistory(r.id);
    final latest = history.isNotEmpty ? history.last : null;
    final right = latest?.rightCount ?? expectedRight;
    final totalCount = latest?.totalCount ?? payload.length;
    if (latest == null) {
      _addLog('$prefix · 历史核验未返回记录');
    }
    return ElangResultItem(
      resourceId: r.id,
      name: resourceName,
      ok: true,
      rightCount: right,
      totalCount: totalCount,
      logId: logId,
      createTime: latest?.createTime ?? '',
    );
  }

  Future<T> _withCaptchaLock<T>(Future<T> Function() action) async {
    final previous = _captchaTail;
    final gate = Completer<void>();
    _captchaTail = gate.future;
    await previous;
    try {
      _checkStop();
      return await action();
    } finally {
      gate.complete();
    }
  }

  Future<void> _passCaptcha(ElangClient client, String prefix) {
    return _withCaptchaLock(() => _passCaptchaInner(client, prefix));
  }

  Future<void> _passCaptchaInner(ElangClient client, String prefix) async {
    if (useOcr) {
      for (var i = 0; i < 3; i++) {
        _checkStop();
        final cap = await client.createCaptcha();
        final res = ElangCaptchaOcr.recognize(cap.bytes);
        if (res.code == null) {
          _addLog('$prefix · OCR 第 ${i + 1} 轮识别失败'
              '（置信度 ${res.confidence.toStringAsFixed(2)}，差值 ${res.margin.toStringAsFixed(2)}），换图重试');
          continue;
        }
        _addLog('$prefix · OCR 第 ${i + 1} 轮识别 ${res.code}'
            '（置信度 ${res.confidence.toStringAsFixed(2)}，差值 ${res.margin.toStringAsFixed(2)}）');
        final ok = await client.checkCaptcha(res.code!);
        if (ok) {
          _addLog('$prefix · 验证码通过 ✓');
          return;
        }
        _addLog('$prefix · 服务端拒绝，换图重试');
      }
      _addLog('$prefix · OCR 连续 3 轮未通过，回退人工输入');
    }
    for (var i = 0; i < 3; i++) {
      _checkStop();
      final cap = await client.createCaptcha();
      final navContext = navigatorKey.currentContext;
      if (navContext == null) {
        throw const ElangException('需要人工输入验证码，但当前无法显示输入框');
      }
      final code = await showElangCaptchaDialog(
        navContext,
        imageBytes: cap.bytes,
        subtitle: '$prefix · 第 ${i + 1}/3 次',
      );
      if (code == null || code.isEmpty) {
        throw const ElangCancelled('用户取消验证码输入');
      }
      _checkStop();
      final ok = await client.checkCaptcha(code.trim());
      if (ok) {
        _addLog('$prefix · 验证码通过 ✓');
        return;
      }
      _addLog('$prefix · 验证码错误，刷新重试');
    }
    throw const ElangException('验证码连续 3 次未通过');
  }

  Future<void> _enforceMinSession(DateTime t0, String prefix, int index) async {
    const baseMs = minSessionSeconds * 1000;
    final jitter = Random().nextInt((baseMs * 0.125).floor() + 1);
    final targetMs = baseMs + jitter;
    var remaining = targetMs - DateTime.now().difference(t0).inMilliseconds;
    if (remaining <= 0) {
      _addLog('$prefix · 会话时长已满足 ≥${(targetMs / 1000).round()}s');
      return;
    }
    _addLog('$prefix · 模拟阅读停留，需等待 ${(remaining + 999) ~/ 1000}s'
        '（目标 ${(targetMs / 1000).round()}s）');
    while (remaining > 0) {
      _checkStop();
      countdownSeconds = (remaining + 999) ~/ 1000;
      _setTaskStatus(index, '$prefix · 阅读停留中，剩余 ${(remaining + 999) ~/ 1000}s');
      final chunk = remaining > 1000 ? 1000 : remaining;
      await _cancelableDelay(Duration(milliseconds: chunk));
      remaining = targetMs - DateTime.now().difference(t0).inMilliseconds;
    }
    countdownSeconds = 0;
    _addLog('$prefix · 会话时长已满 '
        '${(DateTime.now().difference(t0).inMilliseconds / 1000).round()}s ✓');
  }
}
