import 'dart:async';
import 'dart:convert';
import 'dart:io';

class HttpResult {
  final int statusCode;
  final String body;
  final List<int> bytes;
  final Map<String, String> headers;
  final List<String> setCookies;
  final Uri uri;

  const HttpResult({
    required this.statusCode,
    required this.body,
    required this.bytes,
    required this.headers,
    required this.setCookies,
    required this.uri,
  });

  String? header(String name) => headers[name.toLowerCase()];

  bool get isRedirect => const [301, 302, 303, 307, 308].contains(statusCode);

  dynamic json() => jsonDecode(body);
}

class CookieJar {
  final Map<String, Map<String, String>> _byDomain = {};

  void setFromHeaders(Uri uri, List<String> setCookies) {
    for (final raw in setCookies) {
      final parts = raw.split(';');
      final first = parts.first;
      final eq = first.indexOf('=');
      if (eq < 0) continue;
      final name = first.substring(0, eq).trim();
      final value = first.substring(eq + 1).trim();
      String? domain;
      var expired = value.isEmpty;
      for (final p in parts.skip(1)) {
        final kv = p.trim();
        final lower = kv.toLowerCase();
        if (lower.startsWith('domain=')) {
          domain = kv.substring(7).trim().toLowerCase();
          if (domain.startsWith('.')) domain = domain.substring(1);
        } else if (lower.startsWith('max-age=')) {
          final age = int.tryParse(kv.substring(8).trim()) ?? 0;
          if (age <= 0) expired = true;
        }
      }
      final key = domain ?? uri.host.toLowerCase();
      final map = _byDomain.putIfAbsent(key, () => {});
      if (expired) {
        map.remove(name);
      } else {
        map[name] = value;
      }
    }
  }

  String? operator [](String name) {
    for (final m in _byDomain.values) {
      if (m.containsKey(name)) return m[name];
    }
    return null;
  }

  Map<String, String> cookieHeaderFor(Uri uri) {
    final host = uri.host.toLowerCase();
    final result = <String, String>{};
    for (final entry in _byDomain.entries) {
      final domain = entry.key;
      if (domain.isNotEmpty &&
          host != domain &&
          !host.endsWith('.$domain')) {
        continue;
      }
      result.addAll(entry.value);
      if (domain.isNotEmpty) {
        // 更具体的域覆盖通配值
        for (final e in entry.value.entries) {
          result[e.key] = e.value;
        }
      }
    }
    return result;
  }

  String headerFor(Uri uri) => cookieHeaderFor(uri)
      .entries
      .map((e) => '${e.key}=${e.value}')
      .join('; ');

  Map<String, String> exportAll() {
    final merged = <String, String>{};
    for (final m in _byDomain.values) {
      merged.addAll(m);
    }
    return merged;
  }

  void loadAll(Map<String, String> cookies) {
    final map = _byDomain.putIfAbsent('', () => {});
    map.addAll(cookies);
  }

  void setSimple(String name, String value) {
    _byDomain.putIfAbsent('', () => {})[name] = value;
  }

  CookieJar clone() {
    final jar = CookieJar();
    for (final e in _byDomain.entries) {
      jar._byDomain[e.key] = Map<String, String>.from(e.value);
    }
    return jar;
  }

  bool get isEmpty => _byDomain.values.every((m) => m.isEmpty);
}

class WebClient {
  CookieJar cookies;
  final Map<String, String> defaultHeaders;
  final Duration timeout;

  WebClient({
    Map<String, String>? headers,
    CookieJar? cookies,
    this.timeout = const Duration(seconds: 15),
  })  : cookies = cookies ?? CookieJar(),
        defaultHeaders = headers ?? {};

  static Uri _buildUri(String url, Map<String, dynamic>? query) {
    final base = Uri.parse(url);
    if (query == null || query.isEmpty) return base;
    final params = <String, String>{
      ...base.queryParameters,
      for (final e in query.entries)
        if (e.value != null) e.key: e.value.toString(),
    };
    return base.replace(queryParameters: params);
  }

  Future<HttpResult> requestOnce(
    String method,
    String url, {
    Map<String, dynamic>? query,
    Object? form,
    Object? jsonBody,
    Map<String, String>? headers,
    String? rawBody,
    String? contentType,
    Duration? timeout,
  }) async {
    final uri = _buildUri(url, query);
    final client = HttpClient()..connectionTimeout = timeout ?? this.timeout;
    try {
      final req = await client
          .openUrl(method.toUpperCase(), uri)
          .timeout(timeout ?? this.timeout);
      req.followRedirects = false;
      final mergedHeaders = <String, String>{
        ...defaultHeaders,
        if (headers != null) ...headers,
      };
      final cookieHeader = cookies.headerFor(uri);
      if (cookieHeader.isNotEmpty) {
        mergedHeaders['Cookie'] = mergedHeaders.containsKey('Cookie')
            ? '${mergedHeaders['Cookie']}; $cookieHeader'
            : cookieHeader;
      }

      List<int>? bodyBytes;
      if (jsonBody != null) {
        bodyBytes = utf8.encode(jsonEncode(jsonBody));
        mergedHeaders.putIfAbsent(
            'Content-Type', () => 'application/json;charset=UTF-8');
      } else if (form != null) {
        final encoded = (form as Map)
            .entries
            .map((e) => '${Uri.encodeQueryComponent('${e.key}')}='
                '${Uri.encodeQueryComponent('${e.value}')}')
            .join('&');
        bodyBytes = utf8.encode(encoded);
        mergedHeaders.putIfAbsent('Content-Type',
            () => 'application/x-www-form-urlencoded');
      } else if (rawBody != null) {
        bodyBytes = utf8.encode(rawBody);
        if (contentType != null) {
          mergedHeaders.putIfAbsent('Content-Type', () => contentType);
        }
      }

      mergedHeaders.forEach((name, value) {
        try {
          req.headers.set(name, value);
        } catch (_) {
          // 个别受限 header 无法设置，忽略即可
        }
      });
      if (bodyBytes != null) {
        req.contentLength = bodyBytes.length;
        req.add(bodyBytes);
      }

      final resp = await req.close().timeout(timeout ?? this.timeout);
      final bytes = await resp
          .fold<List<int>>(<int>[], (a, b) => a..addAll(b))
          .timeout(timeout ?? this.timeout);
      final hdrs = <String, String>{};
      resp.headers.forEach((name, values) {
        hdrs[name.toLowerCase()] = values.join(', ');
      });
      final setCookies = resp.headers['set-cookie'] ?? const <String>[];
      cookies.setFromHeaders(uri, setCookies);
      return HttpResult(
        statusCode: resp.statusCode,
        body: utf8.decode(bytes, allowMalformed: true),
        bytes: bytes,
        headers: hdrs,
        setCookies: setCookies,
        uri: uri,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<HttpResult> request(
    String method,
    String url, {
    Map<String, dynamic>? query,
    Object? form,
    Object? jsonBody,
    Map<String, String>? headers,
    String? rawBody,
    String? contentType,
    Duration? timeout,
    int maxRedirects = 8,
  }) async {
    var currentMethod = method.toUpperCase();
    var currentUrl = url;
    var currentQuery = query;
    var currentForm = form;
    var currentJson = jsonBody;
    var currentRaw = rawBody;

    for (var hop = 0; hop <= maxRedirects; hop++) {
      final r = await requestOnce(
        currentMethod,
        currentUrl,
        query: currentQuery,
        form: currentForm,
        jsonBody: currentJson,
        rawBody: currentRaw,
        contentType: contentType,
        headers: headers,
        timeout: timeout,
      );
      if (!r.isRedirect) return r;
      final loc = r.header('location');
      if (loc == null || loc.isEmpty) return r;
      final next = r.uri.resolve(loc);
      final code = r.statusCode;
      if (code == 307 || code == 308) {
        // 保持方法与请求体
      } else {
        currentMethod = 'GET';
        currentForm = null;
        currentJson = null;
        currentRaw = null;
      }
      currentUrl = next.toString();
      currentQuery = null;
    }
    throw HttpException('Too many redirects', uri: Uri.parse(url));
  }

  Future<HttpResult> get(String url,
          {Map<String, dynamic>? query,
          Map<String, String>? headers,
          Duration? timeout}) =>
      request('GET', url, query: query, headers: headers, timeout: timeout);

  Future<HttpResult> post(String url,
          {Object? form,
          Object? jsonBody,
          Map<String, dynamic>? query,
          Map<String, String>? headers,
          Duration? timeout}) =>
      request('POST', url,
          form: form,
          jsonBody: jsonBody,
          query: query,
          headers: headers,
          timeout: timeout);

  Future<HttpResult> postJson(String url, Object body,
          {Map<String, String>? headers, Duration? timeout}) =>
      request('POST', url,
          jsonBody: body, headers: headers, timeout: timeout);
}
