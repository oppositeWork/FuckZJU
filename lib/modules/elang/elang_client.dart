import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fuckzju/http/zjuServices/exceptions.dart';
import 'package:fuckzju/http/zjuServices/zjuam.dart';
import 'package:fuckzju/modules/common/web_client.dart';

import 'elang_crypto.dart';
import 'elang_models.dart';

enum ElangErrorKind { auth, network, http, parse, cancelled }

class ElangException implements Exception {
  final String message;
  final ElangErrorKind kind;
  final int? code;

  const ElangException(this.message,
      {this.kind = ElangErrorKind.http, this.code});

  @override
  String toString() => message;
}

class ElangCancelled extends ElangException {
  const ElangCancelled([String message = '已停止'])
      : super(message, kind: ElangErrorKind.cancelled);
}

class ElangClient {
  ElangClient({
    this.token = '',
    this.sid = 0,
    WebClient? webClient,
  }) : _web = webClient ??
            WebClient(
              headers: {'User-Agent': elangUserAgent},
              timeout: const Duration(seconds: 30),
            );

  final String token;
  final int sid;
  final WebClient _web;

  Map<String, String> _headers(Map<String, dynamic> data) => {
        ...elangSignHeaders(data),
        'User-Agent': elangUserAgent,
        if (token.isNotEmpty) 'authorization': token,
      };

  dynamic _decode(HttpResult result, String path) {
    if (result.statusCode < 200 || result.statusCode >= 300) {
      final summary = result.body.length > 200
          ? result.body.substring(0, 200)
          : result.body;
      throw ElangException(
        '$path 请求失败（HTTP ${result.statusCode}）：$summary',
        kind: result.statusCode == 401 || result.statusCode == 403
            ? ElangErrorKind.auth
            : ElangErrorKind.http,
      );
    }
    dynamic body;
    try {
      body = jsonDecode(result.body);
    } catch (_) {
      final summary = result.body.length > 200
          ? result.body.substring(0, 200)
          : result.body;
      throw ElangException('$path 返回非 JSON：$summary',
          kind: ElangErrorKind.parse);
    }
    if (body is! Map) {
      throw ElangException('$path 响应格式异常', kind: ElangErrorKind.parse);
    }
    final code = body['code'];
    if (code != 100) {
      final msg = '${body['msg'] ?? body['message'] ?? '请求失败'}';
      final isAuth = code == 401 ||
          code == 403 ||
          msg.toLowerCase().contains('token') ||
          msg.contains('登录') ||
          msg.contains('授权');
      throw ElangException(
        '$path 失败（$code）：$msg',
        kind: isAuth ? ElangErrorKind.auth : ElangErrorKind.http,
        code: int.tryParse('$code'),
      );
    }
    return body['data'];
  }

  Future<dynamic> _get(String path, Map<String, dynamic> params) async {
    try {
      final result = await _web.get(
        '$elangBaseUrl$path',
        query: params,
        headers: _headers(params),
      );
      return _decode(result, path);
    } on ElangException {
      rethrow;
    } on Object catch (e) {
      throw _wrapNetwork(e, path);
    }
  }

  Future<dynamic> _post(String path, Map<String, dynamic> data) async {
    try {
      final result = await _web.post(
        '$elangBaseUrl$path',
        form: data,
        headers: _headers(data),
      );
      return _decode(result, path);
    } on ElangException {
      rethrow;
    } on Object catch (e) {
      throw _wrapNetwork(e, path);
    }
  }

  static ElangException _wrapNetwork(Object e, String path) {
    if (e is ElangException) return e;
    if (e is TimeoutException ||
        e is SocketException ||
        e is HandshakeException ||
        e is HttpException) {
      return ElangException('$path 网络请求失败：$e', kind: ElangErrorKind.network);
    }
    return ElangException('$path 请求异常：$e');
  }

  /// 使用统一身份认证换取 elang 授权码，再换取 elang token。
  static Future<ElangLoginResult> loginWithCas(
    String username,
    String password, {
    void Function(String)? onLog,
  }) async {
    final u = username.trim();
    if (u.isEmpty || password.isEmpty) {
      throw const ElangException('请先在账号中心绑定统一身份认证账号',
          kind: ElangErrorKind.auth);
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..userAgent = elangUserAgent;
    try {
      await ZjuAm.clearCachedSsoCookie(u);
      onLog?.call('正在登录统一身份认证…');
      final cookie = await ZjuAm.getSsoCookie(client, u, password);
      if (cookie == null) {
        throw const ElangException('统一身份认证未返回有效会话', kind: ElangErrorKind.auth);
      }
      onLog?.call('统一身份认证通过，正在获取 elang 授权码…');
      final code = await _fetchOAuthCode(client, cookie);
      onLog?.call('已获取授权码，正在登录慧学外语…');
      final api = ElangClient();
      final data = await api._post('/login/auth', {'code': code});
      if (data is! Map) {
        throw const ElangException('登录响应格式异常', kind: ElangErrorKind.parse);
      }
      final raw = Map<String, dynamic>.from(data);
      final token = '${raw['token'] ?? raw['authorization'] ?? ''}'.trim();
      if (token.isEmpty) {
        throw const ElangException('登录响应缺少 token', kind: ElangErrorKind.parse);
      }
      var sid = int.tryParse('${raw['sid'] ?? raw['user_no'] ?? ''}') ??
          int.tryParse(u) ??
          0;
      if (sid == 0) {
        final info = await ElangClient(token: token).fetchUserInfo();
        sid = int.tryParse('${info?['sid'] ?? info?['user_no'] ?? ''}') ?? 0;
      }
      if (sid == 0) {
        sid = int.tryParse(u) ?? 0;
      }
      if (sid == 0) {
        throw const ElangException('登录响应缺少学号 sid', kind: ElangErrorKind.parse);
      }
      return ElangLoginResult(token: token, sid: sid, raw: raw);
    } on ElangException {
      rethrow;
    } on Object catch (e) {
      throw ElangException(
        shortErrorText(e),
        kind: ElangErrorKind.auth,
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _fetchOAuthCode(
      HttpClient client, Cookie ssoCookie) async {
    var uri = Uri.https('zjuam.zju.edu.cn', '/cas/oauth2.0/authorize', {
      'response_type': 'code',
      'client_id': elangOAuthClientId,
      'redirect_uri': elangOAuthRedirectUri,
    });
    final cookies = <String, String>{ssoCookie.name: ssoCookie.value};
    for (var hop = 0; hop < 8; hop++) {
      final request = await client.getUrl(uri).timeout(
            const Duration(seconds: 10),
            onTimeout: () => throw const ElangException('统一身份认证请求超时',
                kind: ElangErrorKind.network),
          );
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, elangUserAgent);
      if (uri.host == 'zjuam.zju.edu.cn' && cookies.isNotEmpty) {
        request.headers.set(HttpHeaders.cookieHeader,
            cookies.entries.map((e) => '${e.key}=${e.value}').join('; '));
      }
      final response = await request.close().timeout(
            const Duration(seconds: 10),
            onTimeout: () => throw const ElangException('统一身份认证响应超时',
                kind: ElangErrorKind.network),
          );
      final setCookies = response.headers[HttpHeaders.setCookieHeader];
      if (setCookies != null && uri.host == 'zjuam.zju.edu.cn') {
        for (final raw in setCookies) {
          final first = raw.split(';').first;
          final eq = first.indexOf('=');
          if (eq <= 0) continue;
          final name = first.substring(0, eq).trim();
          final value = first.substring(eq + 1).trim();
          if (value.isEmpty) {
            cookies.remove(name);
          } else {
            cookies[name] = value;
          }
        }
      }
      await response.drain<void>();
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (location == null || location.isEmpty) {
        throw ElangException(
          '统一身份认证未返回 OAuth 授权跳转（HTTP ${response.statusCode}）',
          kind: ElangErrorKind.auth,
        );
      }
      final next = uri.resolve(location);
      final code = extractOAuthCode(next);
      if (code != null) return code;
      if (next.host != 'zjuam.zju.edu.cn') {
        throw ElangException(
          '统一身份认证授权回调未携带授权码（${next.host}${next.path}）',
          kind: ElangErrorKind.auth,
        );
      }
      uri = next;
    }
    throw const ElangException('统一身份认证 OAuth 跳转过长，未获取授权码',
        kind: ElangErrorKind.auth);
  }

  static String? extractOAuthCode(Uri uri) {
    final queryCode = uri.queryParameters['code'];
    if (queryCode != null && queryCode.isNotEmpty) return queryCode;
    final fragment = uri.fragment;
    final q = fragment.indexOf('?');
    if (q >= 0) {
      final params = Uri.splitQueryString(fragment.substring(q + 1));
      final c = params['code'];
      if (c != null && c.isNotEmpty) return c;
    }
    final match = RegExp(r'[?&]code=([^&#]+)').firstMatch(uri.toString());
    if (match != null) {
      return Uri.decodeComponent(match.group(1)!);
    }
    return null;
  }

  Map<String, dynamic> get _sidParams => {'sid': sid};

  Future<Map<String, dynamic>?> fetchUserInfo() async {
    final data = await _get('/user/info', {'token': token});
    if (data is Map) return Map<String, dynamic>.from(data);
    return null;
  }

  Future<List<ElangSubject>> fetchSubjects() async {
    final data = await _get('/subject/gets', {
      'sid': sid,
      'category_id': 2,
      'level': '',
      'subject_cate_id': '',
      'keyword': '',
    });
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map) ElangSubject.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Future<List<ElangResource>> fetchResources(int subjectId) async {
    final data = await _get('/resources/gets', {
      ..._sidParams,
      'subject_id': subjectId,
    });
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map)
          ElangResource.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Future<ElangJobData> fetchJobs(int resourceId) async {
    final data = await _get('/job/gets', {
      ..._sidParams,
      'resource_id': resourceId,
    });
    if (data is! Map) {
      throw const ElangException('题目响应格式异常', kind: ElangErrorKind.parse);
    }
    final map = Map<String, dynamic>.from(data);
    final encrypted = map['jobList'];
    List<ElangQuestion> questions;
    if (encrypted == null ||
        (encrypted is String && encrypted.trim().isEmpty)) {
      questions = const [];
    } else if (encrypted is String) {
      try {
        questions = [
          for (final item in elangDecryptJobs(encrypted))
            ElangQuestion.fromJson(item),
        ];
      } on Object catch (e) {
        throw ElangException('题目解密失败：$e', kind: ElangErrorKind.parse);
      }
    } else {
      throw const ElangException('题目响应格式异常', kind: ElangErrorKind.parse);
    }
    final resourceRaw = map['resources'];
    ElangResource? resource;
    if (resourceRaw is Map) {
      resource = ElangResource.fromJson(Map<String, dynamic>.from(resourceRaw));
    }
    return ElangJobData(resource: resource, questions: questions);
  }

  Future<List<ElangHistory>> fetchHistory(int resourceId) async {
    final data = await _get('/jobAnswer/getHistoryList', {
      ..._sidParams,
      'resource_id': resourceId,
    });
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map) ElangHistory.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Future<String> createStudyLog(int resourceId) async {
    final data = await _post('/resources/saveUserStudyResource', {
      ..._sidParams,
      'resource_id': resourceId,
    });
    final id =
        data is Map ? '${data['id'] ?? data['log_id'] ?? ''}' : '${data ?? ''}';
    if (id.isEmpty || id == 'null') {
      throw const ElangException('创建学习记录失败：缺少 log_id',
          kind: ElangErrorKind.parse);
    }
    return id;
  }

  Future<dynamic> saveAccessLog(int resourceId) async {
    return _post('/yzm/saveAccessLog', {
      ..._sidParams,
      'res_id': resourceId,
    });
  }

  Future<ElangCaptcha> createCaptcha() async {
    final data = await _post('/yzm/createCaptcha', {'sid': sid});
    if (data is! Map) {
      throw const ElangException('验证码响应格式异常', kind: ElangErrorKind.parse);
    }
    final b64 = '${data['imageBase64'] ?? ''}';
    if (b64.isEmpty) {
      throw const ElangException('验证码响应缺少图片', kind: ElangErrorKind.parse);
    }
    final bytes = base64Decode(b64);
    return ElangCaptcha(imageBase64: b64, bytes: bytes);
  }

  Future<bool> checkCaptcha(String code) async {
    final data = await _post('/yzm/checkCaptcha', {
      'sid': sid,
      'captchaCode': code,
    });
    return '${data ?? ''}'.trim() == '1';
  }

  Future<void> saveAnswers(List<Map<String, dynamic>> payload) async {
    await _post('/jobAnswer/save', {'params': jsonEncode(payload)});
  }

  Future<void> updateUserStudy(String logId) async {
    await _post('/resources/updateUserStudy', {'id': logId});
  }
}
