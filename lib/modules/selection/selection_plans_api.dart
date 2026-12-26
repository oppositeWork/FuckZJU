import 'dart:async';
import 'dart:convert';
import 'dart:io';

class PlansApiException implements Exception {
  const PlansApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 轻量 HTTP 客户端：从选课数据服务拉取培养方案与查老师站点配置。
class SelectionPlansApi {
  static const Duration _timeout = Duration(seconds: 8);

  static String normalizeBaseUrl(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return '';
    if (!value.contains('://')) value = 'http://$value';
    final uri = Uri.tryParse(value);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return '';
    }
    var normalized = uri.toString();
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  static Uri catalogUri(String baseUrl) {
    final base = normalizeBaseUrl(baseUrl);
    if (base.isEmpty) {
      throw const PlansApiException('服务地址无效');
    }
    final uri = Uri.parse(base);
    final path = uri.path;
    if (path.endsWith('/api/selection-plans') || path.endsWith('.json')) {
      return uri;
    }
    final trimmed = path.replaceAll(RegExp(r'/+$'), '');
    return uri.replace(path: '$trimmed/api/selection-plans');
  }

  static Uri reviewConfigUri(String baseUrl) {
    final base = normalizeBaseUrl(baseUrl);
    if (base.isEmpty) {
      throw const PlansApiException('服务地址无效');
    }
    final uri = Uri.parse(base);
    var path = uri.path.replaceAll(RegExp(r'/+$'), '');
    if (path.endsWith('/api/teacher-review-sites')) {
      return uri;
    }
    if (path.endsWith('/api/selection-plans')) {
      path = path.substring(0, path.length - '/api/selection-plans'.length);
    } else if (path.endsWith('.json')) {
      final slash = path.lastIndexOf('/');
      final dir = slash >= 0 ? path.substring(0, slash) : '';
      return uri.replace(path: '$dir/teacher_review_sites.json');
    }
    return uri.replace(path: '$path/api/teacher-review-sites');
  }

  static Future<String> fetchCatalogRaw(String baseUrl) =>
      _fetchRaw(catalogUri(baseUrl));

  static Future<String> fetchReviewConfigRaw(String baseUrl) =>
      _fetchRaw(reviewConfigUri(baseUrl));

  static Future<String> _fetchRaw(Uri uri) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final request = await client.getUrl(uri).timeout(_timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final response = await request.close().timeout(_timeout);
      final body =
          await response.transform(utf8.decoder).join().timeout(_timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw PlansApiException('服务端返回 HTTP ${response.statusCode}');
      }
      return body;
    } on PlansApiException {
      rethrow;
    } on TimeoutException {
      throw const PlansApiException('连接超时');
    } on HandshakeException catch (e) {
      throw PlansApiException('TLS 握手失败：${e.message}');
    } on SocketException catch (e) {
      throw PlansApiException('连接失败：${e.message}');
    } on HttpException catch (e) {
      throw PlansApiException('请求失败：${e.message}');
    } on FormatException catch (e) {
      throw PlansApiException('响应解码失败：${e.message}');
    } on IOException catch (e) {
      throw PlansApiException('网络错误：$e');
    } finally {
      client.close(force: true);
    }
  }
}
