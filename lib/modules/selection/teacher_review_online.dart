import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fuckzju/modules/selection/selection_models.dart';

class TeacherReviewOnlineException implements Exception {
  const TeacherReviewOnlineException(this.message, {this.notFound = false});

  final String message;
  final bool notFound;

  @override
  String toString() => message;
}

class TeacherSearchHit {
  const TeacherSearchHit({
    required this.tid,
    required this.name,
    required this.dept,
    required this.ratingText,
  });

  final String tid;
  final String name;
  final String dept;
  final String ratingText;
}

/// 直连查老师站点抓取并解析教师评价，按站点配置自动回退。
class TeacherReviewOnlineService {
  static const Duration _timeout = Duration(seconds: 6);
  static const int _maxBodyBytes = 4 * 1024 * 1024;
  static const String _userAgent =
      'Mozilla/5.0 (Linux; Android 14) FuckZJU-ChalaoshiSync/1.0';

  static List<TeacherReviewSite> orderedSites(List<TeacherReviewSite> sites) {
    final indexed = sites.asMap().entries.toList();
    int rank(TeacherReviewSite site) {
      final id = '${site.id} ${site.kind}'.toLowerCase();
      if (id.contains('mirror')) return 0;
      if (id.contains('official_backup') || id.contains('arpa')) return 2;
      return 1;
    }

    indexed.sort((a, b) {
      final diff = rank(a.value).compareTo(rank(b.value));
      return diff != 0 ? diff : a.key.compareTo(b.key);
    });
    return [for (final e in indexed) e.value];
  }

  static Future<TeacherReview> fetchByName(
    String rawName,
    List<TeacherReviewSite> sites,
  ) async {
    final name = rawName.trim();
    if (name.isEmpty) {
      throw const TeacherReviewOnlineException('缺少教师姓名');
    }
    final ordered =
        orderedSites(sites.where((s) => s.baseUrl.trim().isNotEmpty).toList());
    if (ordered.isEmpty) {
      throw const TeacherReviewOnlineException('未配置可用的查老师站点');
    }
    final errors = <String>[];
    var notFoundCount = 0;
    for (final site in ordered) {
      try {
        final review = await _fetchFromSite(site, name);
        if (review != null) return review;
        notFoundCount++;
        errors.add('${site.name}：未找到该教师');
      } on TeacherReviewOnlineException catch (e) {
        errors.add('${site.name}：${e.message}');
      } catch (e) {
        errors.add('${site.name}：${_shortError(e)}');
      }
    }
    if (notFoundCount == ordered.length) {
      throw TeacherReviewOnlineException(
        '查老师各站点均未找到「$name」的评价',
        notFound: true,
      );
    }
    final sample = errors.take(2).join('；');
    throw TeacherReviewOnlineException(
      '在线获取评价失败${sample.isEmpty ? '' : '：$sample'}',
    );
  }

  static Future<TeacherReview?> _fetchFromSite(
    TeacherReviewSite site,
    String name,
  ) async {
    final searchTemplate = _nonEmpty(site.searchApi) ??
        (_nonEmpty(site.searchPath) == null
            ? null
            : '${_nonEmpty(site.searchPath)}?q={q}');
    if (searchTemplate == null) {
      throw const TeacherReviewOnlineException('未配置搜索接口');
    }
    final encodedQuery = Uri.encodeQueryComponent(name);
    final searchUri = _resolveUri(
      site.baseUrl,
      searchTemplate.replaceAll('{q}', encodedQuery),
    );
    final body = await _getText(searchUri);
    final trimmed = body.trimLeft();
    final List<TeacherSearchHit> hits;
    final bool mirrorFlavor;
    if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
      hits = parseMirrorSearch(body);
      mirrorFlavor = true;
    } else {
      hits = parseMainSearch(body);
      mirrorFlavor = false;
    }
    final hit = _pickHit(hits, name);
    if (hit == null) return null;

    final teacherTemplate =
        _nonEmpty(site.teacherPage) ?? _nonEmpty(site.teacherPath);
    if (teacherTemplate == null) {
      throw const TeacherReviewOnlineException('未配置教师详情页');
    }
    final teacherUri = _resolveUri(
      site.baseUrl,
      teacherTemplate.replaceAll('{id}', Uri.encodeComponent(hit.tid)),
    );
    final html = await _getText(teacherUri);
    final source = '${site.name}（在线）';
    final isMirror = mirrorFlavor ||
        html.contains('data-detail-url-template=') ||
        html.contains('class="info-label"');
    if (isMirror) {
      return parseMirrorTeacher(html, tid: hit.tid, source: source);
    }

    String? commentsHtml;
    final commentsApi = _nonEmpty(site.commentsApi);
    if (commentsApi != null && commentsApi != 'inline') {
      try {
        final commentsUri = _resolveUri(
          site.baseUrl,
          commentsApi.replaceAll('{id}', Uri.encodeComponent(hit.tid)),
        );
        commentsHtml = await _getText(commentsUri);
      } catch (_) {
        commentsHtml = null;
      }
    }
    return parseMainTeacher(
      html,
      commentsHtml: commentsHtml,
      tid: hit.tid,
      source: source,
    );
  }

  static TeacherSearchHit? _pickHit(
    List<TeacherSearchHit> hits,
    String query,
  ) {
    final target = _normalizeName(query);
    for (final hit in hits) {
      if (hit.name == query || _normalizeName(hit.name) == target) {
        return hit;
      }
    }
    if (hits.length == 1) {
      final only = hits.single;
      final normalized = _normalizeName(only.name);
      if (normalized.contains(target) || target.contains(normalized)) {
        return only;
      }
    }
    return null;
  }

  static String _normalizeName(String value) =>
      value.replaceAll(RegExp(r'\s+'), '').trim();

  static String? _nonEmpty(String? value) {
    final text = value?.trim() ?? '';
    return text.isEmpty ? null : text;
  }

  static Uri _resolveUri(String baseUrl, String template) {
    var rawBase = baseUrl.trim();
    if (rawBase.isEmpty) {
      throw const TeacherReviewOnlineException('站点地址为空');
    }
    if (!rawBase.endsWith('/')) rawBase = '$rawBase/';
    final base = Uri.tryParse(rawBase);
    if (base == null ||
        (base.scheme != 'http' && base.scheme != 'https') ||
        base.host.isEmpty) {
      throw const TeacherReviewOnlineException('站点地址无效');
    }
    final uri = base.resolve(template.trim());
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw const TeacherReviewOnlineException('不支持的请求地址');
    }
    return uri;
  }

  static Future<String> _getText(Uri uri) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final request = await client.getUrl(uri).timeout(_timeout);
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      request.headers.set(
        HttpHeaders.acceptHeader,
        'text/html,application/json;q=0.9,*/*;q=0.8',
      );
      request.headers.set(HttpHeaders.acceptLanguageHeader, 'zh-CN,zh;q=0.9');
      final response = await request.close().timeout(_timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw TeacherReviewOnlineException('HTTP ${response.statusCode}');
      }
      final bytes = await _readLimited(response).timeout(_timeout);
      var text = utf8.decode(bytes, allowMalformed: true);
      if (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF) {
        text = text.substring(1);
      }
      return text;
    } on TeacherReviewOnlineException {
      rethrow;
    } on TimeoutException {
      throw const TeacherReviewOnlineException('连接超时');
    } on HandshakeException {
      throw const TeacherReviewOnlineException('TLS 握手失败');
    } on SocketException {
      throw const TeacherReviewOnlineException('无法连接站点');
    } on HttpException {
      throw const TeacherReviewOnlineException('请求失败');
    } on IOException {
      throw const TeacherReviewOnlineException('网络错误');
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<int>> _readLimited(HttpClientResponse response) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (builder.length + chunk.length > _maxBodyBytes) {
        throw const TeacherReviewOnlineException('站点响应过大');
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  static String _shortError(Object e) {
    final text = e.toString();
    return text.length > 80 ? '${text.substring(0, 80)}…' : text;
  }

  static List<TeacherSearchHit> parseMirrorSearch(String raw) {
    final decoded = jsonDecode(raw.trim());
    if (decoded is! List) {
      throw const FormatException('搜索接口返回格式异常：期望数组');
    }
    final hits = <TeacherSearchHit>[];
    for (final item in decoded.whereType<Map>()) {
      final tid = _firstField(item, ['id', 'tid']).trim();
      final name = _firstField(item, ['姓名', 'name']).trim();
      if (tid.isEmpty || name.isEmpty) continue;
      hits.add(
        TeacherSearchHit(
          tid: tid,
          name: name,
          dept: _firstField(item, ['学院', 'dept']).trim(),
          ratingText: _firstField(item, ['评分_display', '评分', 'rating']).trim(),
        ),
      );
    }
    return hits;
  }

  static String _firstField(Map<dynamic, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value != null) {
        final text = '$value'.trim();
        if (text.isNotEmpty) return text;
      }
    }
    return '';
  }

  static List<TeacherSearchHit> parseMainSearch(String html) {
    final hits = <TeacherSearchHit>[];
    final pattern = RegExp(
      r'''<div class="item"[^>]*onclick="window\.location='([^']+)'"[^>]*>(.*?)</div>\s*<hr>''',
      dotAll: true,
    );
    for (final m in pattern.allMatches(html)) {
      final href = m.group(1) ?? '';
      final inner = m.group(2) ?? '';
      final tidMatch = RegExp(r'/t/(\d+)').firstMatch(href);
      final name = _firstInline(r'<h3[^>]*>(.*?)</h3>', inner);
      if (tidMatch == null || name.isEmpty) continue;
      hits.add(
        TeacherSearchHit(
          tid: tidMatch.group(1)!,
          name: name,
          dept: _firstInline(r'<p[^>]*>(.*?)</p>', inner),
          ratingText: _firstInline(r'<h2[^>]*>(.*?)</h2>', inner),
        ),
      );
    }
    return hits;
  }

  static TeacherReview parseMirrorTeacher(
    String html, {
    required String tid,
    String source = '',
  }) {
    final name = _firstInline(r'<h1[^>]*>(.*?)</h1>', html);
    final info = <String, String>{};
    final infoPattern = RegExp(
      r'<span class="info-label">(.*?)</span>\s*<span class="info-value[^"]*">(.*?)</span>',
      dotAll: true,
    );
    for (final m in infoPattern.allMatches(html)) {
      final key = _cleanInline(m.group(1) ?? '');
      final value = _cleanInline(m.group(2) ?? '');
      if (key.isNotEmpty && value.isNotEmpty) info[key] = value;
    }
    final courses = <String>[];
    for (final row in RegExp(r'<tr[^>]*course-row[^>]*>').allMatches(html)) {
      final tag = row.group(0) ?? '';
      final nameMatch = RegExp(r'data-course-name="([^"]*)"').firstMatch(tag);
      if (nameMatch == null) continue;
      final course = _cleanInline(nameMatch.group(1) ?? '');
      if (!_validCourseName(course)) continue;
      if (!courses.contains(course)) courses.add(course);
    }
    final comments = <TeacherComment>[];
    final parts = html.split('<div class="comment-item">');
    for (final chunk in parts.skip(1)) {
      final text = _firstInline(
        r'<p class="comment-content">(.*?)</p>',
        chunk,
        dotAll: true,
      );
      if (text.isEmpty) continue;
      final meta = _firstClean(r'<div class="comment-meta">(.*?)</div>', chunk);
      final likesMatch = RegExp(r'热度[:：]\s*(\d+)').firstMatch(meta);
      final dateMatch =
          RegExp(r'发布时间[:：]\s*(\d{4}-\d{1,2}-\d{1,2})').firstMatch(meta);
      comments.add(
        TeacherComment(
          likes: int.tryParse(likesMatch?.group(1) ?? '') ?? 0,
          date: (dateMatch?.group(1) ?? '').replaceAll('-', '.'),
          text: _limitText(text, 1200),
        ),
      );
      if (comments.length >= 50) break;
    }
    final ratingText = info['综合评分'] ?? '';
    return TeacherReview(
      tid: tid,
      name: name,
      dept: info['学院'] ?? '',
      rating: double.tryParse(ratingText) ?? 0,
      rateCount: int.tryParse(info['评分人数'] ?? '') ?? 0,
      rollCall: null,
      commentCount: comments.length,
      courses: _joinCourses(courses),
      summary: '',
      highlights: const [],
      warnings: const [],
      comments: comments,
      source: source,
    );
  }

  static TeacherReview parseMainTeacher(
    String html, {
    String? commentsHtml,
    required String tid,
    String source = '',
  }) {
    var section = html;
    final cut = RegExp(r'<div class="rate-windows"').firstMatch(html);
    if (cut != null) section = html.substring(0, cut.start);
    var name = _firstInline(r'<h3[^>]*>(.*?)</h3>', section);
    if (name.isEmpty) name = _firstInline(r'<h3[^>]*>(.*?)</h3>', html);
    var dept = '';
    final pPattern = RegExp(r'<p[^>]*>(.*?)</p>', dotAll: true);
    for (final m in pPattern.allMatches(section)) {
      final text = _cleanInline(m.group(1) ?? '');
      if (text.isEmpty || text == '浙江大学' || text.contains('点名')) continue;
      dept = text;
      break;
    }
    final ratingText = _firstInline(
      r'<div class="right">.*?<h2[^>]*>(.*?)</h2>',
      section,
      dotAll: true,
    );
    final rateCountMatch = RegExp(r'(\d+)\s*人参与评分').firstMatch(section);
    final rollCallMatch = RegExp(r'([\d.]+)%\s*的人认为该老师会点名').firstMatch(html);
    final comments = parseMainComments(commentsHtml ?? html);
    return TeacherReview(
      tid: tid,
      name: name,
      dept: dept,
      rating: double.tryParse(ratingText) ?? 0,
      rateCount: int.tryParse(rateCountMatch?.group(1) ?? '') ?? 0,
      rollCall: double.tryParse(rollCallMatch?.group(1) ?? ''),
      commentCount: comments.length,
      courses: '',
      summary: '',
      highlights: const [],
      warnings: const [],
      comments: comments,
      source: source,
    );
  }

  static List<TeacherComment> parseMainComments(String html) {
    final comments = <TeacherComment>[];
    final parts = html.split('<div class="hidden" id="comment-page">');
    for (final chunk in parts.skip(1)) {
      final text = _firstInline(
        r'<div class="left">\s*<p[^>]*>(.*?)</p>',
        chunk,
        dotAll: true,
      );
      if (text.isEmpty) continue;
      final likesText = _firstClean(r'<p class="\d+-count">(.*?)</p>', chunk);
      final dateText = _firstInline(
        r'发布于\s*(?:&nbsp;|\u00a0|\s)*(\d{4}[.\-/]\d{1,2}[.\-/]\d{1,2})',
        chunk,
      );
      comments.add(
        TeacherComment(
          likes: int.tryParse(likesText) ?? 0,
          date: dateText.replaceAll('-', '.').replaceAll('/', '.'),
          text: _limitText(text, 1200),
        ),
      );
      if (comments.length >= 50) break;
    }
    comments.sort((a, b) {
      final byLikes = b.likes.compareTo(a.likes);
      return byLikes != 0 ? byLikes : b.date.compareTo(a.date);
    });
    return comments;
  }

  static String _joinCourses(List<String> courses) {
    if (courses.isEmpty) return '';
    final visible = courses.take(3).toList();
    final suffix =
        courses.length > visible.length ? ' 等${courses.length}门' : '';
    return _limitText('${visible.join(' / ')}$suffix', 80);
  }

  static bool _validCourseName(String value) {
    if (value.isEmpty || value.length > 80) return false;
    if (value.contains("' +") ||
        value.contains('courseName') ||
        value.contains(r'${') ||
        value.contains('<') ||
        value.contains('>')) {
      return false;
    }
    return true;
  }

  static String _limitText(String value, int max) =>
      value.length > max ? '${value.substring(0, max)}…' : value;

  static String _firstClean(String pattern, String input) => _cleanMultiline(
      RegExp(pattern, dotAll: true).firstMatch(input)?.group(1));

  static String _firstInline(String pattern, String input,
          {bool dotAll = false}) =>
      _cleanInline(RegExp(pattern, dotAll: dotAll).firstMatch(input)?.group(1));

  static String _cleanInline(String? fragment) =>
      _cleanMultiline(fragment ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

  static String _cleanMultiline(String? fragment) {
    var value = (fragment ?? '')
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]*>'), ' ');
    value = _decodeEntities(value);
    value = value.replaceAll(
      RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F]'),
      '',
    );
    value = value
        .replaceAll(RegExp(r'[ \t\f\v]+'), ' ')
        .replaceAll(RegExp(r' *\n *'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return value.trim();
  }

  static String _decodeEntities(String input) {
    var value = input;
    value = value.replaceAllMapped(
      RegExp(r'&#x([0-9a-fA-F]+);'),
      (m) => _codePointText(int.tryParse(m.group(1) ?? '', radix: 16)),
    );
    value = value.replaceAllMapped(
      RegExp(r'&#(\d+);'),
      (m) => _codePointText(int.tryParse(m.group(1) ?? '')),
    );
    const named = {
      '&nbsp;': ' ',
      '&lt;': '<',
      '&gt;': '>',
      '&quot;': '"',
      '&#39;': "'",
      '&apos;': "'",
    };
    for (final entry in named.entries) {
      value = value.replaceAll(entry.key, entry.value);
    }
    return value.replaceAll('&amp;', '&');
  }

  static String _codePointText(int? code) {
    if (code == null || code <= 0 || code > 0x10FFFF) return '';
    try {
      return String.fromCharCode(code);
    } catch (_) {
      return '';
    }
  }
}
