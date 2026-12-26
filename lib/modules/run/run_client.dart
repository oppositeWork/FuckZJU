import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../common/crypto_utils.dart';

const String kDefaultRunBaseUrl =
    'https://doomshriek.5dbwat4.top/neverrun-saas/';

class RunApiException implements Exception {
  final String message;
  final int? statusCode;

  const RunApiException(this.message, [this.statusCode]);

  @override
  String toString() => message;
}

String _p2(int n) => n.toString().padLeft(2, '0');

/// 将 sportId 的 timestamp 转为提交接口要求的本地时间 `yyyy-MM-dd HH:mm:ss`。
String formatRunSubmitTimestamp(dynamic raw) {
  final s = '${raw ?? ''}'.trim();
  final d = DateTime.tryParse(s);
  if (d == null) return s;
  final l = d.toLocal();
  return '${l.year.toString().padLeft(4, '0')}-${_p2(l.month)}-${_p2(l.day)} '
      '${_p2(l.hour)}:${_p2(l.minute)}:${_p2(l.second)}';
}

/// 从 ZJUAM 页面源码（`window.app.getUserName('...', '...')`）中提取学号与 token。
({String username, String token})? parseRunTokenFromHtml(String html) {
  final m = RegExp(r"window\.app\.getUserName\('(\d+)',\s*'([^']+)'\)")
      .firstMatch(html);
  if (m == null) return null;
  return (username: m.group(1)!, token: m.group(2)!);
}

/// NeverRun 站点后端客户端（直连 https://doomshriek.5dbwat4.top/neverrun-saas/）。
class RunClient {
  RunClient({String? baseUrl})
      : baseUrl = normalizeBaseUrl(baseUrl ?? kDefaultRunBaseUrl);

  final String baseUrl;

  static const String _passphrase = 'neverrun__';
  static const List<int> _salt = [110, 101, 118, 101, 114, 114, 117, 110];

  static String normalizeBaseUrl(String raw) {
    var u = raw.trim();
    if (u.isEmpty) return kDefaultRunBaseUrl;
    final hash = u.indexOf('#');
    if (hash >= 0) u = u.substring(0, hash);
    final q = u.indexOf('?');
    if (q >= 0) u = u.substring(0, q);
    if (!u.endsWith('/')) u += '/';
    return u;
  }

  String _url(String path) => '$baseUrl$path';

  /// 与前端 user store 一致的密码加密：PBKDF2-SHA256(100000) 派生 AES-256-CBC 密钥，
  /// 随机 IV 前置于密文，整体 base64。
  static String encryptPassword(String password) {
    final key = pbkdf2Sha256(
      utf8.encode(_passphrase),
      _salt,
      100000,
      32,
    );
    final iv = Uint8List(16);
    final rnd = Random.secure();
    for (var i = 0; i < 16; i++) {
      iv[i] = rnd.nextInt(256);
    }
    final cipher = aesCbcEncrypt(key, iv, utf8.encode(password));
    final out = Uint8List(iv.length + cipher.length);
    out.setRange(0, iv.length, iv);
    out.setRange(iv.length, out.length, cipher);
    return base64Encode(out);
  }

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, dynamic> body, {
    Map<String, String>? query,
  }) async {
    final uri = Uri.parse(_url(path)).replace(
      queryParameters: (query == null || query.isEmpty) ? null : query,
    );
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final req =
          await client.postUrl(uri).timeout(const Duration(seconds: 20));
      req.headers.set('Content-Type', 'application/json');
      final bytes = utf8.encode(jsonEncode(body));
      req.contentLength = bytes.length;
      req.add(bytes);
      final resp = await req.close().timeout(const Duration(seconds: 60));
      final text = await utf8.decoder
          .bind(resp)
          .join()
          .timeout(const Duration(seconds: 60));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw RunApiException(
          text.trim().isNotEmpty ? text.trim() : '请求失败 (${resp.statusCode})',
          resp.statusCode,
        );
      }
      if (text.trim().isEmpty) return <String, dynamic>{};
      final j = jsonDecode(text);
      if (j is Map) return Map<String, dynamic>.from(j);
      throw const RunApiException('返回数据格式异常');
    } on RunApiException {
      rethrow;
    } catch (e) {
      throw RunApiException('网络请求失败：$e');
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> getToken(String username, String password) =>
      _postJson('api/getToken', {
        'username': username.trim(),
        'password': encryptPassword(password),
      });

  Future<Map<String, dynamic>> verifyToken(String username, String token) =>
      _postJson(
        'api/verifyToken',
        {'username': username, 'token': token},
        query: {'t': '${DateTime.now().millisecondsSinceEpoch}'},
      );

  Future<Map<String, dynamic>> requestSportId(String username, String token) =>
      _postJson('api/requestSportId', {'username': username, 'token': token});

  Future<Map<String, dynamic>> alreadyRuns(String username, String token) =>
      _postJson('api/alreadyRuns', {'username': username, 'token': token});

  Future<Map<String, dynamic>> inSportTime(String username, String token) =>
      _postJson('api/inSportTime', {'username': username, 'token': token});

  /// 提交运动记录：SSE 流式事件（auth/route/term/generate/compute/prejudgment/savesports/sensor）。
  Stream<Map<String, dynamic>> submitSport(
      Map<String, dynamic> payload) async* {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client
          .postUrl(Uri.parse(_url('api/submitSport')))
          .timeout(const Duration(seconds: 20));
      req.headers.set('Content-Type', 'application/json');
      req.headers.set('Accept', 'text/event-stream');
      final bytes = utf8.encode(jsonEncode(payload));
      req.contentLength = bytes.length;
      req.add(bytes);
      final resp = await req.close();
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        final text = await utf8.decoder.bind(resp).join();
        yield {
          'type': 'error',
          'step': 'http',
          'message':
              text.trim().isNotEmpty ? text.trim() : 'HTTP ${resp.statusCode}',
        };
        return;
      }
      await for (final line in resp
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        if (line.startsWith('data: ')) {
          try {
            final j = jsonDecode(line.substring(6));
            if (j is Map) yield Map<String, dynamic>.from(j);
          } catch (_) {}
        }
      }
    } catch (e) {
      yield {'type': 'error', 'step': 'network', 'message': '网络错误：$e'};
    } finally {
      client.close(force: true);
    }
  }
}
