import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:fuckzju/http/zjuServices/exceptions.dart';
import 'package:fuckzju/http/zjuServices/zdbk.dart';
import 'package:fuckzju/http/zjuServices/zjuam.dart';
import 'package:fuckzju/modules/selection/selection_models.dart';

enum ZdbkErrorKind { auth, http, network, parse, cancelled }

class ZdbkException implements Exception {
  final String message;
  final ZdbkErrorKind kind;

  const ZdbkException(this.message, {this.kind = ZdbkErrorKind.http});

  @override
  String toString() => message;
}

class JxbFetchResult {
  final Map<String, List<TeachingClass>> classes;
  final Map<String, String> errors;

  JxbFetchResult(
      {Map<String, List<TeachingClass>>? classes, Map<String, String>? errors})
      : classes = classes ?? {},
        errors = errors ?? {};
}

/// 选课助手薄适配层：复用 Celechron 现有的 ZjuAm（CAS 登录）与 Zdbk
/// （JSESSIONID/route 会话、自动重登、站点限流），不另建登录协议。
class ZdbkClient {
  HttpClient? _httpClient;
  Zdbk? _zdbk;
  Future<void>? _loginFuture;

  HttpClient _client() => _httpClient ??= (HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..userAgent =
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36');

  Zdbk _service() => _zdbk ??= Zdbk();

  static bool _isAuthError(Object error, [int depth = 0]) {
    if (error is AuthenticationExpiredException || error is LoginException) {
      return true;
    }
    if (error is ExceptionWithMessage) {
      final original = error.originalError;
      if (original != null && !identical(original, error) && depth < 3) {
        if (_isAuthError(original, depth + 1)) return true;
      }
    }
    final text = shortErrorText(error);
    return text.contains('统一身份认证失败') ||
        text.contains('学号或密码') ||
        text.contains('登录态失效') ||
        text.contains('会话已过期') ||
        text.contains('凭据无效') ||
        text.contains('未获得 cas ticket') ||
        text.contains('重新登录');
  }

  static bool _isNetworkError(Object error, [int depth = 0]) {
    if (error is TimeoutException ||
        error is SocketException ||
        error is HandshakeException ||
        error is HttpException) {
      return true;
    }
    if (error is ExceptionWithMessage) {
      final original = error.originalError;
      if (original != null && !identical(original, error) && depth < 3) {
        if (_isNetworkError(original, depth + 1)) return true;
      }
    }
    final text = shortErrorText(error);
    return text.contains('网络连接失败') || text.contains('请求超时');
  }

  static ZdbkException _mapError(Object error) {
    final message = shortErrorText(error);
    if (_isAuthError(error)) {
      return ZdbkException(message, kind: ZdbkErrorKind.auth);
    }
    if (_isNetworkError(error)) {
      return ZdbkException(message, kind: ZdbkErrorKind.network);
    }
    return ZdbkException(message);
  }

  /// 用统一账号完成 CAS 登录并换取教务会话；同一次登录任务单飞。
  Future<void> login(String username, String password,
      {void Function(String)? onLog}) {
    final pending = _loginFuture;
    if (pending != null) return pending;
    final future = _doLogin(username, password, onLog);
    _loginFuture = future;
    return future.whenComplete(() {
      if (identical(_loginFuture, future)) _loginFuture = null;
    });
  }

  Future<void> _doLogin(
      String username, String password, void Function(String)? onLog) async {
    final u = username.trim();
    if (u.isEmpty || password.isEmpty) {
      throw const ZdbkException('请先在账号中心绑定统一身份认证账号', kind: ZdbkErrorKind.auth);
    }
    final client = _client();
    final zdbk = _service();
    onLog?.call('正在登录统一身份认证…');
    try {
      await ZjuAm.clearCachedSsoCookie(u);
      final cookie = await ZjuAm.getSsoCookie(client, u, password);
      if (cookie == null) {
        throw const ZdbkException('统一身份认证未返回有效会话', kind: ZdbkErrorKind.auth);
      }
      onLog?.call('统一身份认证通过，正在登录教务网…');
      await zdbk.login(client, cookie);
      onLog?.call('教务网登录成功');
    } on ZdbkException {
      rethrow;
    } on Object catch (error) {
      throw _mapError(error);
    }
  }

  Future<List<SelectedCourse>> fetchKb({
    String xnm = '2026-2027',
    String xqm = '2|春',
    String xqmmc = '春',
  }) async {
    try {
      final result = await _service().getTimetableRaw(
        _client(),
        xnm,
        xqm,
        semesterName: xqmmc,
      );
      final error = result.item1;
      if (error != null) throw _mapError(error);
      return result.item2
          .map(SelectedCourse.fromKb)
          .where((e) => e.kcdm.isNotEmpty)
          .toList();
    } on ZdbkException {
      rethrow;
    } on Object catch (error) {
      throw _mapError(error);
    }
  }

  /// 候选教学班：每批 4 门并发，底层由 Zdbk 的站点限流控制实际并发。
  Future<JxbFetchResult> fetchJxb(
    List<String> codes, {
    String xnm = '2026-2027',
    int xq = 2,
    String dl = 'xk_b',
    Map<String, String> names = const {},
    Map<String, String> xkkhByCode = const {},
    Map<String, String> dlByCode = const {},
    void Function(int done, int total)? onProgress,
  }) async {
    final result = JxbFetchResult();
    final list = codes.toList();
    const batchSize = 4;
    for (var i = 0; i < list.length; i += batchSize) {
      final batch = list.sublist(i, min(i + batchSize, list.length));
      ZdbkException? authError;
      await Future.wait(batch.map((code) async {
        if (authError != null) return;
        try {
          final isPe = code.toUpperCase().startsWith('PPAE') ||
              (dlByCode[code] ?? dl) == 'xk_8';
          final codeDl = dlByCode[code] ?? (isPe ? 'xk_8' : dl);
          final template = xkkhByCode[code] ??
              (isPe ? '4($xnm-$xq)-$code' : 'T($xnm-$xq)-$code');
          final res = await _service().getJxbList(
            _client(),
            code,
            year: xnm,
            term: xq,
            dl: codeDl,
            xkkh: template,
          );
          final error = res.item1;
          if (error != null) {
            final mapped = _mapError(error);
            if (mapped.kind == ZdbkErrorKind.auth) {
              authError ??= mapped;
            } else {
              result.errors[code] = mapped.message;
            }
            return;
          }
          result.classes[code] = res.item2
              .map((e) => TeachingClass.fromJxb(code, e, names[code] ?? ''))
              .toList();
        } on ZdbkException catch (e) {
          if (e.kind == ZdbkErrorKind.auth) {
            authError ??= e;
          } else {
            result.errors[code] = e.message;
          }
        } on Object catch (e) {
          final mapped = _mapError(e);
          if (mapped.kind == ZdbkErrorKind.auth) {
            authError ??= mapped;
          } else {
            result.errors[code] = mapped.message;
          }
        }
      }));
      if (authError != null) throw authError!;
      onProgress?.call(min(i + batchSize, list.length), list.length);
      if (i + batchSize < list.length) {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    }
    return result;
  }

  static String _text(dynamic v) => v == null ? '' : v.toString();

  static String _kcCode(Map<String, dynamic> row) {
    for (final key in const ['kcdm', 'kch', 'courseCode', 'kch_id', 'code']) {
      final v = _text(row[key]).trim();
      if (v.isNotEmpty) return v.toUpperCase();
    }
    final xkkh = _text(row['xkkh']).trim();
    if (xkkh.contains('-')) {
      final tail = xkkh.split('-').last.trim();
      if (tail.isNotEmpty) return tail.toUpperCase();
    }
    return '';
  }

  static double? _kcCredits(dynamic raw) {
    final text = _text(raw).trim();
    if (text.isEmpty) return null;
    final parts = text.split('~');
    final candidate = parts.length >= 2 ? parts[1] : parts.first;
    return double.tryParse(candidate.trim());
  }

  /// 本学期全部可选体育课程（来源：自主选课「体育课程」分类）。
  Future<List<CourseInfo>> fetchPeCourses({
    String xnm = '2026-2027',
    int xq = 2,
  }) async {
    try {
      final res = await _service().getKcList(
        _client(),
        year: xnm,
        term: xq,
        dl: 'xk_8',
        lx: 'bl',
        xkmc: '体育课程',
        kspage: '1',
        jspage: '300',
      );
      final error = res.item1;
      if (error != null) throw _mapError(error);
      final out = <String, CourseInfo>{};
      for (final row in res.item2) {
        final code = _kcCode(row);
        if (code.isEmpty || !code.startsWith('PPAE')) continue;
        final rawName = _text(row['kcmc']).trim();
        final name = rawName.replaceAll(RegExp(r'\s+（'), '（');
        final template = _text(row['xkkh']).trim();
        final isRequired = code == 'PPAE1100G';
        out[code] = CourseInfo(
          code: code,
          name: name.isNotEmpty ? name : code,
          credits: isRequired ? 0.5 : _kcCredits(row['kcxx']),
          term: _text(row['xxq']).trim(),
          category: isRequired ? '体育必修' : '体育专项',
          required: isRequired,
          selectable: true,
          xkkhTemplate: template.isNotEmpty ? template : '4($xnm-$xq)-$code',
          enrollDl: 'xk_8',
        );
      }
      return out.values.toList();
    } on ZdbkException {
      rethrow;
    } on Object catch (error) {
      throw _mapError(error);
    }
  }

  void close() {
    _zdbk?.logout();
    _zdbk = null;
    _httpClient?.close(force: true);
    _httpClient = null;
  }
}
