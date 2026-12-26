import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:fuckzju/modules/common/web_client.dart';
import 'package:fuckzju/modules/course/zhs_ai.dart';
import 'package:fuckzju/modules/course/zhs_crypto.dart';
import 'package:fuckzju/modules/course/zhs_exam.dart';
import 'package:fuckzju/modules/course/zhs_json.dart';
import 'package:fuckzju/modules/course/zhs_models.dart';

class ZhsCancelled implements Exception {
  final String message;
  ZhsCancelled([this.message = '已取消']);

  @override
  String toString() => message;
}

class ZhsTimeLimitExceeded implements Exception {
  final String message;
  ZhsTimeLimitExceeded([this.message = '超出时间限制']);

  @override
  String toString() => message;
}

class ZhsCaptchaRequired implements Exception {
  @override
  String toString() => '需要提供验证码';
}

class ZhsLoginException implements Exception {
  final String message;
  const ZhsLoginException(this.message);

  @override
  String toString() => message;
}

class ZhidaoContext {
  final Map<String, dynamic> course;
  final Map<String, dynamic> chapters;
  final Map<String, Map<String, dynamic>> videos;
  final Map<String, String> headers;
  int fuckedTime = 0;

  ZhidaoContext({
    required this.course,
    required this.chapters,
    required this.videos,
    required this.headers,
  });
}

class HikeContext {
  final List<dynamic> root;
  final Map<String, String> headers;
  int fuckedTime = 0;

  HikeContext({required this.root, required this.headers});
}

/// 智慧树自动刷课客户端，完整实现 fuckZHS 的协议流程。
class ZhsFucker {
  final ZhsConfig cfg;
  final void Function(String line)? onLog;
  final void Function(String label, double ratio)? onProgress;
  final Directory? cacheDir;

  ZhsFucker({required this.cfg, this.onLog, this.onProgress, this.cacheDir});

  static const String _loginService =
      'https://onlineservice-api.zhihuishu.com/login/gologin';
  static const String _loginPage =
      'https://passport.zhihuishu.com/login?service=$_loginService';
  static const String _zhidaoBase =
      'https://studyservice-api.zhihuishu.com/gateway/t/v1';

  /// 与页面 `aes_util.js` 中的 `Encrypt` 等价：`btoa(encodeURI(word))`。
  static String encryptLoginPayload(Map<String, dynamic> data) {
    final encoded = Uri.encodeFull(jsonEncode(data));
    return base64Encode(utf8.encode(encoded));
  }

  static String _passwordLoginError(dynamic status, String serverMsg) {
    final detail = serverMsg.trim().isEmpty ? '' : '（$serverMsg）';
    switch (status) {
      case -6:
        return '连续登录错误次数过多，请 5 分钟后再试';
      case -1:
      case -4:
        return '智慧树密码登录现在需要滑块验证码，自动密码登录无法完成，'
            '请改用「网页登录」或「扫码登录」$detail';
      case -3:
        return '账号不存在$detail';
      case -5:
        return '账号需要先修改简单密码$detail';
      case -9:
        return '账号异地登录需要额外校验，请使用「网页登录」或「扫码登录」$detail';
      case -11:
        return '智慧树服务异常，请稍后再试$detail';
      default:
        return '登录失败（状态 $status）$detail';
    }
  }

  final WebClient _web = WebClient();
  late final Map<String, String> _baseHeaders = {
    'Accept': '*/*',
    'sec-ch-ua':
        '" Not A;Brand";v="99", "Chromium";v="101", "Google Chrome";v="101"',
    'sec-ch-ua-mobile': '?0',
    'User-Agent':
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/100.0.4896.127 Safari/537.36',
    'sec-ch-ua-platform': 'macOS',
    'Accept-Language': 'en-GB,en;q=0.9',
  };
  late Map<String, String> _activeHeaders = Map<String, String>.from(_baseHeaders);

  String? uuid;
  bool _cancelled = false;
  bool get isCancelled => _cancelled;

  List<Map<String, dynamic>>? _zhidaoCourses;
  List<Map<String, dynamic>>? _hikeCourses;
  final Map<String, ZhidaoContext> _zhidaoContexts = {};
  final Map<String, HikeContext> _hikeContexts = {};

  void cancel() => _cancelled = true;

  void _log(String line) => onLog?.call(line);

  void _checkCancel() {
    if (_cancelled) throw ZhsCancelled();
  }

  Future<void> _sleep(int ms) async {
    final steps = (ms / 250).ceil();
    var remain = ms;
    while (remain > 0) {
      final step = min(250, remain);
      await Future.delayed(Duration(milliseconds: step));
      remain -= step;
      if (_cancelled) throw ZhsCancelled();
    }
    if (steps <= 0 && ms > 0) {
      await Future.delayed(Duration(milliseconds: ms));
    }
  }

  Future<void> sendPush(String title, String content) => _push(title, content);

  Future<void> _push(String title, String content) async {
    final push = cfg.push;
    if (push.pushplusEnable && push.pushplusToken.trim().isNotEmpty) {
      try {
        await WebClient().requestOnce(
          'GET',
          'http://www.pushplus.plus/send',
          query: {
            'token': push.pushplusToken.trim(),
            'title': title,
            'content': content,
          },
        );
      } catch (_) {}
    }
    if (push.barkEnable && push.barkToken.trim().isNotEmpty) {
      try {
        var base = push.barkToken.trim();
        if (base.endsWith('/')) base = base.substring(0, base.length - 1);
        final url = '$base/${Uri.encodeComponent(title)}/${Uri.encodeComponent(content)}';
        await WebClient().requestOnce('GET', url);
      } catch (_) {}
    }
  }

  //  ------------------------- cookies / headers -------------------------

  Map<String, String> exportCookies() => _web.cookies.exportAll();

  void useCookies(Map<String, String> cookies) {
    final jar = CookieJar();
    jar.loadAll(cookies);
    _web.cookies = jar;
    _parseUuid();
  }

  void _parseUuid() {
    final all = _web.cookies.exportAll();
    if (all.isEmpty) {
      uuid = null;
      return;
    }
    final raw = all['CASLOGC'];
    if (raw == null || raw.isEmpty) {
      throw const ZhsLoginException('登录 Cookie 无效：缺少 CASLOGC');
    }
    dynamic j;
    try {
      j = jsonDecode(Uri.decodeComponent(raw));
    } catch (e) {
      throw ZhsLoginException('CASLOGC 无法解析：$e');
    }
    final id = j is Map ? j['uuid'] : null;
    if (id == null) {
      throw const ZhsLoginException('CASLOGC 缺少 uuid');
    }
    uuid = '$id';
    _web.cookies.setSimple('exitRecod_$uuid', '2');
  }

  void _applyHeaders() {
    _web.defaultHeaders
      ..clear()
      ..addAll(_activeHeaders);
  }

  void _sessionReady([Map<String, String>? headers]) {
    _activeHeaders = headers != null
        ? Map<String, String>.from(headers)
        : Map<String, String>.from(_baseHeaders);
    _applyHeaders();
  }

  void _addHeaders(Map<String, String> headers) {
    _activeHeaders.addAll(headers);
    _applyHeaders();
  }

  WebClient sessionSnapshot() => WebClient(
        headers: Map<String, String>.from(_activeHeaders),
        cookies: _web.cookies.clone(),
      );

  //  ------------------------- login -------------------------

  Future<void> loginPassword(String username, String password) async {
    if (username.isEmpty || password.isEmpty) {
      throw const ZhsLoginException('请填写智慧树账号和密码');
    }
    const validUrl =
        'https://passport.zhihuishu.com/user/validateAccountAndPassword';
    const checkUrl =
        'https://appcomm-user.zhihuishu.com/app-commserv-user/userInfo/checkNeedAuth';
    _sessionReady();
    _addHeaders(
        {'Origin': 'https://passport.zhihuishu.com', 'Referer': _loginPage});
    try {
      _applyHeaders();
      await _web.get(_loginPage);
      // 现网登录页先用 Encrypt 包装 secretStr，并强制滑块验证码（validate）；
      // 这里以空 validate 尝试，失败时给出明确提示并引导到网页/扫码登录。
      final secret = encryptLoginPayload({
        'account': username,
        'password': password,
        'validate': '',
      });
      final userInfo = await _apiQuery(validUrl, {'secretStr': secret});
      final status = userInfo['status'];
      if (status != 1) {
        throw ZhsLoginException(
            _passwordLoginError(status, '${userInfo['msg'] ?? ''}'));
      }
      final check = await _apiQuery(checkUrl, {'uuid': userInfo['uuid']});
      final needAuth = dig(check, ['rt', 'needAuth']);
      if (truthy(needAuth)) {
        throw const ZhsLoginException(
            '该账号需要额外身份验证，请使用「网页登录」完成验证或「扫码登录」');
      }
      _applyHeaders();
      await _web.get(_loginPage, query: {'pwd': '${userInfo['pwd']}'});
      final cookies = _web.cookies.exportAll();
      if (cookies.isEmpty) {
        throw const ZhsLoginException('登录未返回 Cookie');
      }
      useCookies(cookies);
      _log('登录成功');
    } on ZhsLoginException {
      rethrow;
    } catch (e) {
      throw ZhsLoginException('登录请求失败：$e');
    }
  }

  Future<void> loginQr({
    required Future<void> Function(Uint8List img, String qrToken) onQr,
    void Function(String status)? onStatus,
  }) async {
    const qrPage = 'https://passport.zhihuishu.com/qrCodeLogin/getLoginQrImg';
    const queryPage =
        'https://passport.zhihuishu.com/qrCodeLogin/getLoginQrInfo';
    _sessionReady();
    try {
      for (var round = 0; round < 6; round++) {
        _checkCancel();
        final r = await _web.requestOnce('GET', qrPage);
        final j = jsonDecode(r.body);
        if (j is! Map || j['qrToken'] == null || j['img'] == null) {
          throw Exception('获取二维码失败');
        }
        final qrToken = '${j['qrToken']}';
        final img = base64Decode('${j['img']}');
        await onQr(img, qrToken);
        onStatus?.call('请使用智慧树 App 扫码登录');
        var scanned = false;
        while (true) {
          _checkCancel();
          await Future.delayed(const Duration(milliseconds: 500));
          final msg = await _apiQuery(queryPage, {'qrToken': qrToken}, method: 'GET');
          final st = msg['status'];
          if (st == -1) {
            continue;
          } else if (st == 0) {
            if (!scanned) {
              scanned = true;
              onStatus?.call('已扫码，请在手机上确认');
            }
          } else if (st == 1) {
            onStatus?.call('已确认，正在登录');
            _applyHeaders();
            await _web.get(_loginPage, query: {'pwd': '${msg['oncePassword']}'});
            useCookies(_web.cookies.exportAll());
            if (_web.cookies.isEmpty) throw Exception('No cookies found');
            onStatus?.call('登录成功');
            return;
          } else if (st == 2) {
            onStatus?.call('二维码已过期，正在刷新');
            break;
          } else if (st == 3) {
            throw Exception('Login canceled');
          } else {
            throw Exception('Unknown Response ${msg['msg']}');
          }
        }
      }
      throw Exception('二维码多次过期');
    } on ZhsCancelled {
      rethrow;
    } on ZhsLoginException {
      rethrow;
    } catch (e) {
      throw ZhsLoginException('扫码登录失败：$e');
    }
  }

  //  ------------------------- low level http -------------------------

  Future<Map<String, dynamic>> _apiQuery(
    String url,
    dynamic data, {
    String method = 'POST',
    String contentType = 'form',
  }) async {
    final m = method.toUpperCase();
    _applyHeaders();
    HttpResult r;
    if (m == 'POST') {
      if (contentType == 'json') {
        final body = data is String ? data : jsonEncode(data);
        r = await _web.requestOnce('POST', url,
            rawBody: body, contentType: 'application/json;charset=UTF-8');
      } else if (data is String) {
        r = await _web.requestOnce('POST', url,
            rawBody: data,
            contentType: 'application/x-www-form-urlencoded');
      } else if (data is Map) {
        r = await _web.requestOnce('POST', url, form: data);
      } else {
        r = await _web.requestOnce('POST', url);
      }
    } else if (m == 'GET') {
      r = await _web.requestOnce('GET', url,
          query: data is Map ? Map<String, dynamic>.from(data) : null);
    } else {
      throw Exception('Unsupport method: $m');
    }
    final decoded = jsonDecode(r.body);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    return {'data': decoded};
  }

  Future<Map<String, dynamic>> _zhidaoQuery(
    String url,
    Map<String, dynamic> data, {
    bool encrypt = true,
    dynamic okCode = 0,
    bool setTimeStamp = true,
    String method = 'POST',
    String key = kZhsVideoKey,
    String contentType = 'form',
  }) async {
    final payload = Map<String, dynamic>.from(data);
    int? t;
    if (setTimeStamp) {
      t = (DateTime.now().millisecondsSinceEpoch ~/ 1000) * 1000;
      payload['dateFormate'] = t;
    }
    Map<String, dynamic> form;
    if (encrypt) {
      form = {'secretStr': zhsEncrypt(payload, key)};
    } else {
      form = payload;
    }
    if (t != null) form['dateFormate'] = t;
    final ret = await _apiQuery(url, form, method: method, contentType: contentType);
    if (okCode != null && '${ret['code']}' != '$okCode') {
      if ('${ret['code']}' == '-12') {
        throw ZhsCaptchaRequired();
      }
      throw Exception('code: ${ret['code']} msg: ${ret['message'] ?? jsonEncode(ret)}');
    }
    return ret;
  }

  Future<Map<String, dynamic>> zhidaoAiExamQuery(
    String url,
    Map<String, dynamic> data, {
    bool encrypt = true,
    dynamic okCode = 0,
    bool setTimeStamp = true,
    String method = 'POST',
    String key = kZhsVideoKey,
    String contentType = 'form',
  }) async {
    _checkCookies();
    _sessionReady();
    return _zhidaoQuery(
      url,
      data,
      encrypt: encrypt,
      okCode: okCode,
      setTimeStamp: setTimeStamp,
      method: method,
      key: key,
      contentType: contentType,
    );
  }

  Future<Map<String, dynamic>> _hikeQuery(
    String url,
    Map<String, dynamic> data, {
    bool sig = false,
    dynamic okCode = 200,
    bool setTimeStamp = true,
    String method = 'GET',
  }) async {
    final params = Map<String, dynamic>.from(data);
    if (setTimeStamp) {
      params['_'] = DateTime.now().millisecondsSinceEpoch;
    }
    if (sig) {
      for (final k in params.keys.toList()) {
        params[k] = '${params[k]}';
      }
      params['signature'] = zhsSign(params);
    }
    final ret = await _apiQuery(url, params, method: method);
    if (okCode != null && (int.tryParse('${ret['status']}') ?? -1) != okCode) {
      throw Exception(
          '${ret['status']} ${ret['message'] ?? jsonEncode(ret)}');
    }
    return ret;
  }

  void _checkCookies() {
    if (_web.cookies.isEmpty) {
      throw Exception('No cookies found, please login first');
    }
  }

  void _checkTimeLimit(String cid) {
    if (cfg.limitMinutes > 0) {
      final ctx = _zhidaoContexts[cid]?.fuckedTime ?? _hikeContexts[cid]?.fuckedTime ?? 0;
      if (ctx >= cfg.limitMinutes * 60) {
        throw ZhsTimeLimitExceeded('${cfg.limitMinutes} minutes');
      }
    }
  }

  //  ------------------------- course lists -------------------------

  Future<List<Map<String, dynamic>>> getZhidaoList() async {
    if (_zhidaoCourses != null) return _zhidaoCourses!;
    const url =
        'https://onlineservice-api.zhihuishu.com/gateway/t/v1/student/course/share/queryShareCourseInfo';
    _checkCookies();
    _sessionReady();
    final data = <String, dynamic>{'status': 0, 'pageNo': 1, 'pageSize': 5};
    var result = asMap(
        (await _zhidaoQuery(url, data, okCode: 200, key: kZhsHomeKey))['result']);
    final total = int.tryParse('${result['totalCount'] ?? 0}') ?? 0;
    final list = <Map<String, dynamic>>[];
    for (final c in asList(result['courseOpenDtos'])) {
      if (c is Map) list.add(Map<String, dynamic>.from(c));
    }
    final pages = (total / 5).ceil();
    for (var i = 2; i <= pages; i++) {
      data['pageNo'] = i;
      result = asMap(
          (await _zhidaoQuery(url, data, okCode: 200, key: kZhsHomeKey))['result']);
      for (final c in asList(result['courseOpenDtos'])) {
        if (c is Map) list.add(Map<String, dynamic>.from(c));
      }
    }
    _zhidaoCourses = list;
    return list;
  }

  Future<List<Map<String, dynamic>>> getHikeList() async {
    if (_hikeCourses != null) return _hikeCourses!;
    const url =
        'https://hikeservice.zhihuishu.com/student/course/aided/getMyCourseList';
    _checkCookies();
    _sessionReady();
    final params = {
      'uuid': uuid,
      'data': _utcStamp(),
    };
    final r = asMap((await _apiQuery(url, params, method: 'GET'))['result']);
    final list = <Map<String, dynamic>>[];
    for (final c in asList(r['startInngcourseList'])) {
      if (c is Map) list.add(Map<String, dynamic>.from(c));
    }
    _hikeCourses = list;
    return list;
  }

  static String _utcStamp() {
    final now = DateTime.now().toUtc();
    String p(int v, int n) => v.toString().padLeft(n, '0');
    return '${p(now.year, 4)}-${p(now.month, 2)}-${p(now.day, 2)}'
        'T${p(now.hour, 2)}:${p(now.minute, 2)}:${p(now.second, 2)}'
        '.${p(now.millisecond, 3)}Z';
  }

  //  ------------------------- zhidao course -------------------------

  Future<ZhidaoContext> getZhidaoContext(String racId, {bool force = false}) async {
    final cached = _zhidaoContexts[racId];
    if (cached != null && !force) return cached;
    _checkCookies();
    _log('获取知到课程上下文 $racId');
    _sessionReady();
    _addHeaders({
      'Origin': 'https://studyh5.zhihuishu.com',
      'Referer': 'https://studyh5.zhihuishu.com/',
    });
    await _gologin(racId);

    final course = asMap(
        (await _zhidaoQuery('$_zhidaoBase/learning/queryCourse', {'recruitAndCourseId': racId}))['data']);
    final chapters = asMap(
        (await _zhidaoQuery('$_zhidaoBase/learning/videolist', {'recruitAndCourseId': racId}))['data']);
    final lessonIds = <dynamic>[];
    final videos = <String, Map<String, dynamic>>{};
    for (final rawCh in asList(chapters['videoChapterDtos'])) {
      if (rawCh is! Map) continue;
      final chapter = Map<String, dynamic>.from(rawCh);
      final lessons = asList(chapter['videoLessons']);
      for (var li = 0; li < lessons.length; li++) {
        final rawLes = lessons[li];
        if (rawLes is! Map) continue;
        final l = Map<String, dynamic>.from(rawLes);
        lessons[li] = l;
        lessonIds.add(l['id']);
        if (l.containsKey('videoId')) {
          final v = Map<String, dynamic>.from(l);
          v['lessonId'] = l['id'];
          v['id'] = 0;
          l['videoSmallLessons'] = [v];
        }
        for (final rawV in asList(l['videoSmallLessons'])) {
          if (rawV is! Map) continue;
          final v = Map<String, dynamic>.from(rawV);
          v['chapterId'] = chapter['id'];
          videos['${v['videoId']}'] = v;
        }
      }
    }
    _log('${lessonIds.length} 个课程小节，${videos.length} 个视频');
    final videoIds = [
      for (final v in videos.values)
        if (truthy(v['id'])) v['id']
    ];
    final statesRaw = asMap(
        (await _zhidaoQuery('$_zhidaoBase/learning/queryStuyInfo', {
      'lessonIds': lessonIds,
      'lessonVideoIds': videoIds,
      'recruitId': course['recruitId'],
    }))['data']);
    final lvMap = asMap(statesRaw['lv']);
    final lessonMap = asMap(statesRaw['lesson']);
    for (final v in videos.values) {
      final lv = asMap(lvMap['${v['id']}']);
      final state = lv.isNotEmpty ? lv : asMap(lessonMap['${v['lessonId']}']);
      v['watchState'] = state['watchState'];
      v['studyTotalTime'] = state['studyTotalTime'];
    }
    await _zhidaoQuery('$_zhidaoBase/learning/queryUserRecruitIdLastVideoId',
        {'recruitId': course['recruitId']});
    final ctx = ZhidaoContext(
      course: course,
      chapters: chapters,
      videos: videos,
      headers: Map<String, String>.from(_activeHeaders),
    );
    _zhidaoContexts[racId] = ctx;
    return ctx;
  }

  Future<void> _gologin(String racId) async {
    const loginUrl = 'https://studyservice-api.zhihuishu.com/login/gologin';
    _applyHeaders();
    await _web.get(loginUrl, query: {
      'fromurl':
          'https://studyh5.zhihuishu.com/videoStudy.html#/studyVideo?recruitAndCourseId=$racId',
    });
  }

  Future<void> fuckZhidaoCourse(String racId) async {
    _log('开始刷知到课程 $racId');
    final ctx = await getZhidaoContext(racId);
    final course = ctx.course;
    final chapters = ctx.chapters;
    final name =
        '${dig(course, ['courseInfo', 'name']) ?? dig(course, ['courseInfo', 'enName']) ?? racId}';
    _log('刷知到课程：$name');
    final begin = DateTime.now();
    for (final rawCh in asList(chapters['videoChapterDtos'])) {
      if (rawCh is! Map) continue;
      _log('章节 ${rawCh['name']}');
      for (final rawLes in asList(rawCh['videoLessons'])) {
        if (rawLes is! Map) continue;
        _log('  小节 ${rawLes['name']}');
        for (final rawV in asList(rawLes['videoSmallLessons'])) {
          if (rawV is! Map) continue;
          _log('    视频 ${rawV['name']}');
          try {
            await fuckZhidaoVideo(racId, '${rawV['videoId']}');
          } on ZhsTimeLimitExceeded catch (e) {
            _log('已达到时间限制：$e');
            await _push('fuckZHS', '刷课已完成');
            return;
          } on ZhsCaptchaRequired {
            _log('需要提供验证码');
            await _push('fuckZHS', '需要提供验证码');
            return;
          } on ZhsCancelled {
            rethrow;
          } catch (e) {
            _log('    失败：$e');
            await _push('fuckZHS', '$e');
          }
        }
      }
    }
    final cost = DateTime.now().difference(begin).inMilliseconds / 1000.0;
    _log('知到课程完成：$name，耗时 ${cost.toStringAsFixed(2)}s');
  }

  double _playedOf(Map<String, dynamic> video) =>
      numOf(video['studyTotalTime'] ?? 0).clamp(0, double.infinity).toDouble();

  Future<void> fuckZhidaoVideo(String racId, String videoId) async {
    _checkCookies();
    _checkTimeLimit(racId);
    final ctx = await getZhidaoContext(racId);
    _sessionReady(ctx.headers);
    final video = ctx.videos[videoId];
    if (video == null) throw Exception('Video $videoId not found');
    var playedTime = _playedOf(video);
    final watchState = video['watchState'];
    if (watchState == 1 && cfg.endThreshold <= 1.0) {
      _log('视频 ${video['name']} 已看完');
      return;
    }
    final note = asMap((await prelearningNote(racId, videoId))['studiedLessonDto']);
    final tokenId = base64Encode(utf8.encode('${note['id']}'));

    final pointer = await loadVideoPointerInfo(racId, videoId);
    final questions = <Map<String, dynamic>>[];
    for (final q in asList(pointer['questionPoint'])) {
      if (q is Map) questions.add(Map<String, dynamic>.from(q));
    }
    questions.sort(
        (a, b) => numOf(b['timeSec']).compareTo(numOf(a['timeSec'])));
    while (questions.isNotEmpty && numOf(questions.last['timeSec']) <= playedTime) {
      questions.removeLast();
    }

    final videoSec = numOf(video['videoSec']);
    var endTime = max(videoSec * cfg.endThreshold, 1.0);
    if (questions.isNotEmpty) {
      endTime = max(numOf(questions.first['timeSec']), endTime);
    }

    _watchVideo(video['videoId']);

    try {
      await _zhidaoQuery('$_zhidaoBase/course/threeDimensionalCourseWare',
          {'videoId': video['videoId']},
          method: 'GET');
    } catch (e) {
      _log('三维课件接口异常：$e');
    }

    final speed = (cfg.speed == null || cfg.speed! <= 0)
        ? 1.5
        : max(cfg.speed!, 0.1);
    var lastSubmit = playedTime;
    var elapsed = 0;
    const dbInterval = 30;
    int? answer;
    var report = false;
    var pause = 0;
    final wp = WatchPoint();
    final rnd = Random();
    final videoName = '${video['name'] ?? videoId}';

    while (playedTime < endTime) {
      await _sleep(1000);
      ctx.fuckedTime += 1;
      elapsed += 1;
      playedTime = min(playedTime + speed, endTime);
      if (pause == 0 && rnd.nextDouble() < 0.0025) pause = 60;
      if (pause == 60) report = true;

      if (pause > 0) {
        pause -= 1;
        playedTime = lastSubmit;
      }
      if (elapsed % 2 == 0) wp.add(playedTime.round());

      Map<String, dynamic>? question;
      if (questions.isNotEmpty && playedTime >= numOf(questions.last['timeSec'])) {
        question = questions.removeLast();
        try {
          final detail =
              await lessonPopupExam(racId, videoId, asList(question['questionIds']));
          final testQuestion = dig(detail, [
            'lessonTestQuestionUseInterfaceDtos',
            0,
            'testQuestion'
          ]);
          if (testQuestion is Map) {
            question = Map<String, dynamic>.from(testQuestion);
            answer = 2;
            report = true;
          }
        } catch (e) {
          _log('无法获取弹题详情：$e');
        }
      }

      if (answer != null) {
        if (answer == 0) {
          answer = null;
          try {
            await saveLessonPopupExamSaveAnswer(
                racId, videoId, question?['questionId'], answerZhidao(question ?? {}));
          } catch (e) {
            _log('提交弹题答案失败：$e');
          }
        } else {
          if (pause == 0) pause = 1;
          answer -= 1;
        }
      }

      if (elapsed % dbInterval == 0 || playedTime >= endTime || report) {
        report = false;
        wp.add(playedTime.round());
        try {
          await saveDatabaseIntervalTimeV2(
              racId, videoId, playedTime, lastSubmit, wp.get(), tokenId);
        } catch (e) {
          _log('进度上报失败：$e');
          rethrow;
        }
        lastSubmit = playedTime;
        wp.reset(playedTime.round());
      }
      onProgress?.call('知到 $videoName',
          endTime <= 0 ? 1.0 : (playedTime / endTime).clamp(0.0, 1.0));
    }
    await _sleep(1000 + rnd.nextInt(1000));
  }

  String answerZhidao(Map<String, dynamic> q) {
    final opts = asList(q['questionOptions']);
    return opts
        .where((o) => o is Map && '${o['result']}' == '1')
        .map((o) => '${(o as Map)['id']}')
        .join(',');
  }

  Future<Map<String, dynamic>> prelearningNote(String racId, String videoId) async {
    final ctx = await getZhidaoContext(racId);
    final video = ctx.videos[videoId];
    if (video == null) throw Exception('Video $videoId not found');
    final r = await _zhidaoQuery('$_zhidaoBase/learning/prelearningNote', {
      'ccCourseId': ctx.chapters['courseId'],
      'chapterId': video['chapterId'],
      'isApply': 1,
      'lessonId': video['lessonId'],
      'lessonVideoId': video['id'],
      'recruitId': ctx.course['recruitId'],
      'videoId': video['videoId'],
    });
    return asMap(r['data']);
  }

  Future<Map<String, dynamic>> loadVideoPointerInfo(String racId, String videoId) async {
    final ctx = await getZhidaoContext(racId);
    final video = ctx.videos[videoId];
    if (video == null) throw Exception('Video $videoId not found');
    final r = await _zhidaoQuery('$_zhidaoBase/popupAnswer/loadVideoPointerInfo', {
      'lessonId': video['lessonId'],
      'lessonVideoId': video['id'],
      'recruitId': ctx.course['recruitId'],
      'courseId': ctx.chapters['courseId'],
    });
    return asMap(r['data']);
  }

  Future<Map<String, dynamic>> lessonPopupExam(
      String racId, String videoId, List<dynamic> questionIds) async {
    final ctx = await getZhidaoContext(racId);
    final video = ctx.videos[videoId];
    if (video == null) throw Exception('Video $videoId not found');
    final r = await _zhidaoQuery('$_zhidaoBase/popupAnswer/lessonPopupExam', {
      'lessonId': video['lessonId'],
      'lessonVideoId': video['id'],
      'questionIds': questionIds,
    });
    return asMap(r['data']);
  }

  Future<dynamic> saveLessonPopupExamSaveAnswer(
      String racId, String videoId, dynamic questionId, String answerIds) async {
    final ctx = await getZhidaoContext(racId);
    final video = ctx.videos[videoId];
    if (video == null) throw Exception('Video $videoId not found');
    final r = await _zhidaoQuery(
        '$_zhidaoBase/popupAnswer/saveLessonPopupExamSaveAnswer', {
      'courseId': ctx.chapters['courseId'],
      'recruitId': ctx.course['recruitId'],
      'testQuestionId': questionId,
      'isCurrent': '1',
      'lessonId': video['lessonId'],
      'lessonVideoId': video['id'],
      'answer': answerIds,
      'testType': 0,
    });
    return r['data'];
  }

  Future<String> _tokenIdOf(String racId, String videoId, String? tokenId) async {
    if (tokenId != null && tokenId.isNotEmpty) return tokenId;
    final note = asMap((await prelearningNote(racId, videoId))['studiedLessonDto']);
    return base64Encode(utf8.encode('${note['id']}'));
  }

  Future<dynamic> saveDatabaseIntervalTime(
    String racId,
    String videoId,
    double playedTime,
    double lastSubmit,
    String watchPoint, {
    String? tokenId,
  }) async {
    final ctx = await getZhidaoContext(racId);
    final video = ctx.videos[videoId]!;
    final videoSec = numOf(video['videoSec']).toInt();
    final rawEv = [
      ctx.course['recruitId'],
      video['lessonId'],
      video['id'],
      video['videoId'],
      video['chapterId'],
      '0',
      (playedTime - lastSubmit).toInt(),
      playedTime.toInt(),
      zhsHms(min(videoSec, playedTime.toInt() + 29 + Random().nextInt(3))),
    ];
    final token = await _tokenIdOf(racId, videoId, tokenId);
    final r = await _zhidaoQuery('$_zhidaoBase/learning/saveDatabaseIntervalTime', {
      'watchPoint': watchPoint,
      'ev': zhsGetEv(rawEv),
      'learningTokenId': token,
    });
    return r['data'];
  }

  Future<dynamic> saveDatabaseIntervalTimeV2(
    String racId,
    String videoId,
    double playedTime,
    double lastSubmit,
    String watchPoint,
    String? tokenId, {
    bool initial = false,
  }) async {
    final ctx = await getZhidaoContext(racId);
    final video = ctx.videos[videoId]!;
    final videoSec = numOf(video['videoSec']).toInt();
    final courseId = dig(ctx.course, ['courseInfo', 'courseId']);
    final List<dynamic> rawEv;
    if (initial) {
      rawEv = [
        ctx.course['recruitId'],
        video['chapterId'],
        courseId,
        video['lessonId'],
        zhsHms(min(videoSec, playedTime.toInt())),
        playedTime.toInt(),
        video['videoId'],
        '0',
        playedTime.toInt(),
        uuid,
      ];
    } else {
      rawEv = [
        ctx.course['recruitId'],
        video['lessonId'],
        video['id'],
        video['videoId'],
        video['chapterId'],
        '0',
        (playedTime - lastSubmit).toInt(),
        playedTime.toInt(),
        zhsHms(min(videoSec, playedTime.toInt())),
        '$uuid' 'zhs',
      ];
    }
    final token = await _tokenIdOf(racId, videoId, tokenId);
    final data = <String, dynamic>{
      'ewssw': watchPoint,
      'sdsew': zhsGetEv(rawEv),
      'zwsds': token,
      'courseId': courseId,
    };
    if (initial) data.remove('courseId');
    final r = await _zhidaoQuery(
        '$_zhidaoBase/learning/saveDatabaseIntervalTimeV2', data);
    return r['data'];
  }

  Future<dynamic> saveCacheIntervalTime(
    String racId,
    String videoId,
    double playedTime,
    double lastSubmit,
    String watchPoint, {
    String? tokenId,
  }) async {
    final ctx = await getZhidaoContext(racId);
    final video = ctx.videos[videoId]!;
    final videoSec = numOf(video['videoSec']).toInt();
    final rawEv = [
      ctx.course['recruitId'],
      video['chapterId'],
      ctx.chapters['courseId'],
      video['lessonId'],
      zhsHms(min(videoSec, playedTime.toInt() + 10 + Random().nextInt(11))),
      playedTime.toInt(),
      video['videoId'],
      video['id'],
      (playedTime - lastSubmit).toInt(),
    ];
    final token = await _tokenIdOf(racId, videoId, tokenId);
    final r = await _zhidaoQuery('$_zhidaoBase/learning/saveCacheIntervalTime', {
      'watchPoint': watchPoint,
      'ev': zhsGetEv(rawEv),
      'learningTokenId': token,
    });
    return r['data'];
  }

  //  ------------------------- hike course -------------------------

  Future<HikeContext> getHikeContext(String courseId, {bool force = false}) async {
    final cached = _hikeContexts[courseId];
    if (cached != null && !force) return cached;
    _checkCookies();
    _sessionReady();
    _addHeaders({
      'Origin': 'https://hike.zhihuishu.com',
      'Referer': 'https://hike.zhihuishu.com/',
    });
    final root = asList((await queryResourceMenuTree(courseId))['rt']);
    final ctx = HikeContext(
      root: root,
      headers: Map<String, String>.from(_activeHeaders),
    );
    _hikeContexts[courseId] = ctx;
    return ctx;
  }

  Future<Map<String, dynamic>> queryResourceMenuTree(String courseId) async {
    const url =
        'https://studyresources.zhihuishu.com/studyResources/stuResouce/queryResourceMenuTree';
    return _hikeQuery(url, {'courseId': courseId});
  }

  Future<Map<String, dynamic>> stuViewFile(String courseId, String fileId) async {
    const url =
        'https://studyresources.zhihuishu.com/studyResources/stuResouce/stuViewFile';
    return _hikeQuery(url, {'courseId': courseId, 'fileId': fileId});
  }

  Future<dynamic> saveStuStudyRecord(
      String courseId, String fileId, double played, double prev, int startDate) async {
    const url =
        'https://hike-teaching.zhihuishu.com/stuStudy/saveStuStudyRecord';
    final params = <String, dynamic>{
      'uuid': uuid,
      'courseId': courseId,
      'fileId': fileId,
      'studyTotalTime': (played - prev).toInt(),
      'startWatchTime': prev.toInt(),
      'endWatchTime': played.toInt(),
      'startDate': startDate,
      'endDate': DateTime.now().millisecondsSinceEpoch,
    };
    final rt = (await _hikeQuery(url, params, sig: true, okCode: 200))['rt'];
    if (rt == null) throw Exception('Failed to save study record');
    return rt;
  }

  Future<void> fuckHikeCourse(String courseId) async {
    final ctx = await getHikeContext(courseId);
    _log('开始刷翻转课 $courseId（共 ${ctx.root.length} 个章节）');
    final begin = DateTime.now();
    for (final rawCh in ctx.root) {
      _checkCancel();
      if (rawCh is Map) {
        await _traverseHike(courseId, Map<String, dynamic>.from(rawCh));
      }
    }
    final cost = DateTime.now().difference(begin).inMilliseconds / 1000.0;
    _log('翻转课 $courseId 完成，耗时 ${cost.toStringAsFixed(2)}s');
  }

  Future<void> _traverseHike(String courseId, Map<String, dynamic> node,
      [int depth = 0]) async {
    depth += 1;
    final prefix = '  |' * depth;
    final children = node['childList'];
    if (truthy(children)) {
      _log('$prefix章节 ${node['name']}');
      for (final rawChild in asList(children)) {
        if (rawChild is Map) {
          await _traverseHike(courseId, Map<String, dynamic>.from(rawChild), depth);
        }
      }
      return;
    }
    final file = node;
    final studyTime = numOf(file['studyTime'] ?? 0);
    final totalTime = numOf(file['totalTime'] ?? 0);
    _log('$prefix文件 ${file['name']}');
    if (studyTime >= totalTime * cfg.endThreshold) {
      return;
    }
    try {
      final dataType = file['dataType'];
      if (dataType == 3) {
        await fuckHikeVideo(courseId, '${file['id']}', studyTime);
      } else if (dataType == null) {
        _log('$prefix##不支持的文件类型，可能是测验');
      } else {
        await stuViewFile(courseId, '${file['id']}');
        await _sleep(1000 + Random().nextInt(2000));
      }
    } on ZhsTimeLimitExceeded catch (e) {
      _log('$prefix##超出时间限制：$e');
    } on ZhsCancelled {
      rethrow;
    } catch (e) {
      _log('$prefix##失败：$e');
    }
  }

  Future<void> fuckHikeVideo(String courseId, String fileId,
      [double prevTime = 0]) async {
    _checkCookies();
    _checkTimeLimit(courseId);
    final begin = DateTime.now();
    final ctx = await getHikeContext(courseId);
    _sessionReady(ctx.headers);
    final fileInfo = asMap((await stuViewFile(courseId, fileId))['rt']);
    _watchVideo(fileInfo['dataId']);
    final totalTime = numOf(fileInfo['totalTime']).toInt();
    final startDate = DateTime.now().millisecondsSinceEpoch;
    final speed =
        (cfg.speed == null || cfg.speed! <= 0) ? 1.25 : max(cfg.speed!, 0.1);
    const interval = 30;
    final endTime = max(totalTime * cfg.endThreshold, 1.0);
    var prev = prevTime;
    var played = prevTime;
    while (played <= endTime) {
      await _sleep(1000);
      ctx.fuckedTime += 1;
      played = min(played + speed, endTime);
      if (played >= endTime || (played - prev).toInt() % interval == 0) {
        final retTime = await saveStuStudyRecord(courseId, fileId, played, prev, startDate);
        final rt = numOf(retTime);
        prev = rt;
        played = rt;
      }
      onProgress?.call('翻转课 $fileId',
          endTime <= 0 ? 1.0 : (played / endTime).clamp(0.0, 1.0));
    }
    _log('翻转课视频 $fileId 完成，耗时 ${(DateTime.now().difference(begin).inMilliseconds / 1000).toStringAsFixed(1)}s');
    await _sleep(1000 + Random().nextInt(1000));
  }

  //  ------------------------- shared video watch -------------------------

  void _watchVideo(dynamic videoId) {
    final web = sessionSnapshot();
    unawaited(() async {
      try {
        final r = await web.requestOnce(
          'GET',
          'https://newbase.zhihuishu.com/video/initVideo',
          query: {
            'jsonpCallBack': 'result',
            'videoID': '$videoId',
            '_': '${DateTime.now().millisecondsSinceEpoch}',
          },
        );
        final m = RegExp(r'^result\((.*)\)$', dotAll: true)
            .firstMatch(r.body.trim());
        if (m == null) return;
        final j = jsonDecode(m.group(1)!);
        final url = dig(j, ['result', 'lines', 0, 'lineUrl']);
        if (url != null) {
          await web.requestOnce('GET', '$url',
              timeout: const Duration(seconds: 20));
        }
      } catch (_) {}
    }());
  }

  //  ------------------------- AI course -------------------------

  Future<dynamic> getZhidaoAiList() async {
    const url =
        'https://onlineservice-api.zhihuishu.com/gateway/t/v1/student/queryStudentAICourseList';
    _checkCookies();
    _sessionReady();
    final ret = await _zhidaoQuery(url, {'status': 3}, okCode: null, key: kZhsHomeKey);
    return ret['rt'];
  }

  Future<Map<String, dynamic>> getAiKnowlegePoints(int courseId, int classId) async {
    const url =
        'https://kg-ai-run.zhihuishu.com/run/gateway/t/stu/knowledge-study/course-basic';
    _checkCookies();
    _sessionReady();
    final r = await _zhidaoQuery(url, {'courseId': courseId, 'classId': classId},
        okCode: 200, key: kZhsAiKey, contentType: 'json');
    return asMap(r['data']);
  }

  Future<dynamic> aiResourseComplete(int courseId, int classId, dynamic knowledgeId,
      dynamic resourcesUid, int watchUId) async {
    const url =
        'https://kg-ai-run.zhihuishu.com/run/gateway/t/stu/studyRecord/completed';
    _checkCookies();
    _sessionReady();
    final r = await _zhidaoQuery(url, {
      'courseId': courseId,
      'classId': classId,
      'knowledgeId': knowledgeId,
      'resourcesUid': resourcesUid,
      'watchUId': watchUId,
    }, okCode: 200, key: kZhsAiKey, contentType: 'json');
    return r['data'];
  }

  Future<bool> reportAiVideoProcess(
    int courseId,
    int classId,
    dynamic fileId,
    dynamic knowledgeId,
    int lastWatchTime, {
    int studyTotalTime = 10,
    String shareCourseId = '',
    int nodeType = 0,
    int watchUId = 1,
  }) async {
    const url = 'https://kg-ai-run.zhihuishu.com/run/gateway/t/stu/studyRecord/report';
    _checkCookies();
    _sessionReady();
    final data = {
      'courseId': courseId,
      'classId': classId,
      'fileId': fileId,
      'knowledgeId': knowledgeId,
      'lastWatchTime': lastWatchTime,
      'studyTotalTime': studyTotalTime,
      'shareCourseId': shareCourseId,
      'nodeType': nodeType,
      'watchUId': watchUId,
      'dateFormate': DateTime.now().millisecondsSinceEpoch,
    };
    try {
      await _zhidaoQuery(url, data,
          okCode: 200, key: kZhsAiKey, contentType: 'json');
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> listKnowledgeResources(
      int courseId, int classId, dynamic knowledgeId) async {
    const url =
        'https://kg-ai-run.zhihuishu.com/run/gateway/t/stu/resources/list-knowledge-resource';
    _checkCookies();
    _sessionReady();
    final r = await _zhidaoQuery(url, {
      'courseId': courseId,
      'classId': classId,
      'knowledgeId': knowledgeId,
    }, okCode: 200, key: kZhsAiKey, contentType: 'json');
    return asMap(r['data']);
  }

  Future<Map<String, dynamic>?> queryAiExam(
      int courseId, int classId, dynamic knowledgeId) async {
    const url =
        'https://kg-ai-run.zhihuishu.com/run/gateway/t/stu/exam/questions-paper';
    _checkCookies();
    _sessionReady();
    final data = {
      'scMapId': courseId,
      'courseId': classId,
      'classId': classId,
      'knowledgeId': knowledgeId,
    };
    try {
      final r = await _zhidaoQuery(url, data,
          okCode: 200, key: kZhsAiKey, contentType: 'json');
      final d = r['data'];
      return d is Map ? asMap(d) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> fuckAiVideo(int courseId, int classId, dynamic fileId,
      dynamic knowledgeId, {int watchUId = 1, int startAt = 0}) async {
    const url = 'https://kg-ai-run.zhihuishu.com/run/gateway/t/stu/resources-lab/get-video-time';
    _checkCookies();
    _sessionReady();
    int videoLength;
    try {
      final r = await _zhidaoQuery(url, {
        'courseId': courseId,
        'classId': classId,
        'videoIdList': [fileId],
      }, okCode: 200, key: kZhsAiKey, contentType: 'json');
      videoLength = numOf(dig(r, ['data', 0, 'time'])).toInt();
    } catch (_) {
      throw Exception('Failed to get video length');
    }
    _watchVideo(fileId);
    final speed = (cfg.speed == null || cfg.speed! <= 0) ? 1.5 : cfg.speed!;
    var played = startAt;
    while (played < videoLength) {
      _checkCancel();
      played = min((played + speed * 2).round(), videoLength);
      try {
        await reportAiVideoProcess(
          courseId,
          classId,
          fileId,
          knowledgeId,
          played,
          watchUId: watchUId,
        );
      } catch (_) {}
      onProgress?.call('AI 视频 $fileId',
          videoLength <= 0 ? 1.0 : (played / videoLength).clamp(0.0, 1.0));
      await _sleep(2000);
    }
  }

  Future<void> fuckAiCourse(int courseId, int classId, {bool noExam = false}) async {
    _log('开始刷 AI 课程 $courseId（班级 $classId）');
    final Map<String, dynamic> knowledgePoints;
    try {
      knowledgePoints = await getAiKnowlegePoints(courseId, classId);
    } catch (e) {
      throw Exception('Failed to get knowledge points: $e');
    }
    final courseName = '${knowledgePoints['courseName'] ?? courseId}';
    _log('AI 课程：$courseName');
    final begin = DateTime.now();
    final themes = asList(knowledgePoints['cakeThemeList']);
    final aiCfg = cfg.ai;
    for (final rawTheme in themes) {
      if (rawTheme is! Map) continue;
      final theme = Map<String, dynamic>.from(rawTheme);
      _log('主题 ${theme['themeName']}');
      final knowledgeList = theme['knowledgeList'];
      if (knowledgeList is! List) {
        _log('  主题 ${theme['themeName']} 没有知识点');
        continue;
      }
      for (final rawKnowledge in knowledgeList) {
        _checkCancel();
        if (rawKnowledge is! Map) continue;
        final knowledge = Map<String, dynamic>.from(rawKnowledge);
        final kName = '${knowledge['knowledgeName']}';
        final kId = knowledge['knowledgeId'];
        final ppts = <Map<String, dynamic>>[];
        _log('  知识点 $kName');
        if (numOf(knowledge['studyProgress']) < 100) {
          final Map<String, dynamic> resources;
          try {
            resources = await listKnowledgeResources(courseId, classId, kId);
          } catch (e) {
            _log('    获取知识点资源失败：$e');
            continue;
          }
          for (final rawRes in asList(resources['resourceList'])) {
            if (rawRes is! Map) continue;
            final res = Map<String, dynamic>.from(rawRes);
            // 随机延迟，避免被识别为机器人
            await _sleep((1 + Random().nextInt(10)) * 200);
            final detail = asMap(res['resourcesDetail']);
            final resName = '${detail['resourcesName'] ?? ''}';
            _log('    资源 $resName');
            final resType = detail['resourcesType'];
            final distType = detail['resourcesDistributeType'];
            if (res['studyStatus'] == 1) {
              _log('      已完成');
              if (resType == 1 && distType == 4) {
                ppts.add({'name': resName, 'url': detail['resourcesUrl']});
              }
              continue;
            }
            if ((resType == 2 && distType == 1) || (resType == 1 && distType == 4)) {
              try {
                await aiResourseComplete(
                    courseId, classId, kId, detail['resourcesUid'], 1);
                _log('      ${resType == 2 ? '文本' : 'PPT'} 已完成');
                if (resType == 1 && distType == 4) {
                  ppts.add({'name': resName, 'url': detail['resourcesUrl']});
                }
              } catch (e) {
                _log('    完成文本/PPT 资源失败：$e');
              }
            } else if (resType == 1 && distType == 3) {
              try {
                await fuckAiVideo(
                    courseId, classId, detail['resourcesFileId'], kId, watchUId: 1);
                _log('      视频已完成 $resName');
              } catch (e) {
                _log('    刷视频失败 $resName：$e');
              }
            } else if (resType == 2 && distType == 2) {
              try {
                await fuckAiVideo(
                    courseId, classId, detail['resourcesFileId'], kId, watchUId: 1);
                _log('      智慧树课程视频已完成 $resName');
              } catch (e) {
                _log('    刷课程视频失败 $resName：$e');
              }
            } else {
              try {
                await aiResourseComplete(
                    courseId, classId, kId, detail['resourcesUid'], 1);
                _log('      资源类型 $resType/$distType 已完成');
              } catch (e) {
                _log('    完成资源失败 $resName：$e');
              }
            }
          }
          _log('    知识点 $kName 资源处理完成');
        } else {
          if (aiCfg.pptProvideToAi && aiCfg.moonshotKey.trim().isNotEmpty) {
            try {
              final resources = await listKnowledgeResources(courseId, classId, kId);
              for (final rawRes in asList(resources['resourceList'])) {
                if (rawRes is! Map) continue;
                final detail = asMap(rawRes['resourcesDetail']);
                if (detail['resourcesType'] == 1 &&
                    detail['resourcesDistributeType'] == 4) {
                  ppts.add({
                    'name': '${detail['resourcesName'] ?? ''}',
                    'url': detail['resourcesUrl'],
                  });
                }
              }
            } catch (e) {
              _log('    获取知识点资源失败：$e');
            }
          }
          _log('    知识点已学完');
        }

        // 考试部分
        var triedCount = 0;
        while (true) {
          _checkCancel();
          if (noExam) break;
          _log('    开始测试知识点 $kName');
          final exam = await queryAiExam(courseId, classId, kId);
          if (exam == null || !truthy(exam['paperId'])) {
            _log('      该知识点没有可用的测试');
            break;
          }
          var masteryScore = numOf(exam['masteryScore']);
          if (masteryScore > 90) {
            _log('      掌握度已高于 90：$masteryScore');
            break;
          }
          if (masteryScore < 30 && triedCount > 4) {
            _log('      掌握度低于 30，已尝试 $triedCount 次，放弃');
            break;
          }
          triedCount++;
          final examCtx = ZhsExamCtx(
            fucker: this,
            courseId: courseId,
            knowledgeId: kId,
            examTestId: exam['examTestId'],
            examPaperId: exam['paperId'],
            opExtra: {
              'courseName': courseName,
              'theme': theme['themeName'],
              'knowledgePoint': kName,
            },
            aiConfig: aiCfg,
            cacheDir: cacheDir,
            onProgress: onProgress,
          );
          if (aiCfg.pptProvideToAi && aiCfg.moonshotKey.trim().isNotEmpty) {
            final ppt2txt = PptToTxt(
              key: aiCfg.moonshotKey.trim(),
              baseUrl: aiCfg.moonshotBase,
              cacheDir: cacheDir ?? Directory('${Directory.systemTemp.path}/fuckzju'),
              deleteImmediately: !aiCfg.deleteAfterConvert,
            );
            for (final ppt in ppts) {
              try {
                final content = await ppt2txt.parseTxt('${ppt['url']}');
                ppt['content'] = content;
                _log('      已将 PPT ${ppt['name']} 转为文本');
              } catch (e) {
                _log('      PPT ${ppt['name']} 转换失败：$e');
              }
            }
          }
          final (isSuccess, correctCount, totalCount) =
              await examCtx.startFuck(ppts);
          _log('      测试结果：${isSuccess ? '全部正确' : '有错误'}，得分 $correctCount/$totalCount');
          await _sleep(500 + Random().nextInt(1001));
          _log('      知识点 $kName 测试完成');
        }
      }
      _log('  主题 ${theme['themeName']} 完成');
      await _sleep(500 + Random().nextInt(1001));
    }
    final cost = DateTime.now().difference(begin).inMilliseconds / 1000.0;
    _log('AI 课程 $courseName 完成，耗时 ${cost.toStringAsFixed(2)}s');
  }

  //  ------------------------- entry points -------------------------

  Future<void> fuckCourse(String courseId) async {
    if (RegExp(r'[a-zA-Z]').hasMatch(courseId)) {
      await fuckZhidaoCourse(courseId);
    } else {
      await fuckHikeCourse(courseId);
    }
  }

  Future<void> fuckWhatever() async {
    final zhidao = await getZhidaoList();
    for (final c in zhidao) {
      final id = '${c['secret']}';
      try {
        await fuckZhidaoCourse(id);
      } on ZhsCancelled {
        rethrow;
      } catch (e) {
        _log('课程 $id 失败：$e');
      }
    }
    final hike = await getHikeList();
    for (final c in hike) {
      final id = '${c['courseId']}';
      try {
        await fuckHikeCourse(id);
      } on ZhsCancelled {
        rethrow;
      } catch (e) {
        _log('课程 $id 失败：$e');
      }
    }
  }
}
