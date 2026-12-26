import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../common/crypto_utils.dart';
import '../common/web_client.dart';
import 'seat_config.dart';

class SeatSlot {
  final String day;
  final String id;
  final String start;
  final String end;

  const SeatSlot(this.day, this.id, this.start, this.end);
}

class SeatDay {
  final String day;
  final List<Map<String, dynamic>> times;

  const SeatDay(this.day, this.times);
}

String _p2(int n) => n.toString().padLeft(2, '0');

String formatDateYmd(DateTime d) => '${d.year}-${_p2(d.month)}-${_p2(d.day)}';

String formatDateCompact(DateTime d) =>
    '${d.year}${_p2(d.month)}${_p2(d.day)}';

/// 浙大图书馆座位预约核心逻辑，移植自 zjulib-seat 的 LibSeat.java / zjulib_seat.py。
class SeatClient {
  static const String base = 'https://booking.lib.zju.edu.cn';
  static const String cas = 'https://zjuam.zju.edu.cn';
  static const String service = '$base/api/cas/cas';
  static const String ua =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  static const String iv = 'ZZWBKJ_ZHIHUAWEI';
  static const Set<String> freeStatus = {'1'};
  static const List<String> fatalWords = ['上限', '黑名单', '无法预约', '已存在', '重复', '违约'];

  final SeatConfig cfg;
  final void Function(String line)? onLog;
  final void Function(bool ok, String msg)? onFinish;
  final WebClient _web;
  final Random _random = Random();
  bool _stopped = false;
  String token = '';
  int clockOffsetMs = 0;
  final Map<int, DateTime> _dateCacheAt = {};
  final Map<int, List<SeatDay>> _dateCache = {};
  Map<String, String> _labelMap = {};

  SeatClient(this.cfg, {this.onLog, this.onFinish})
      : _web = WebClient(headers: {
          'User-Agent': ua,
          'Accept-Language': 'zh-CN,zh;q=0.9',
          'Accept': '*/*',
        });

  void stop() {
    _stopped = true;
  }

  bool get isStopped => _stopped;

  void _say(String s) {
    onLog?.call(s);
  }

  static String _code(Map<String, dynamic> r) => '${r['code'] ?? ''}';

  static String _path(dynamic obj, String path) {
    dynamic cur = obj;
    for (final seg in path.split('.')) {
      if (cur is Map && cur.containsKey(seg)) {
        cur = cur[seg];
      } else {
        return '';
      }
    }
    return cur == null ? '' : '$cur';
  }

  static String _name(Map<String, dynamic> s) =>
      '${s['name'] ?? ''}'.toUpperCase();

  DateTime now() => DateTime.now().add(Duration(milliseconds: clockOffsetMs));

  String _todayKey() => formatDateCompact(now());

  String _today() => formatDateYmd(now());

  String _tomorrow() => formatDateYmd(now().add(const Duration(days: 1)));

  Future<void> syncClock() async {
    try {
      final t0 = DateTime.now();
      final r = await _web.requestOnce('HEAD', '$base/h5/index.html');
      final t1 = DateTime.now();
      final dateHeader = r.header('date');
      if (dateHeader != null) {
        final server = HttpDate.parse(dateHeader);
        final midMs = t0.millisecondsSinceEpoch +
            (t1.millisecondsSinceEpoch - t0.millisecondsSinceEpoch) ~/ 2;
        clockOffsetMs = server.millisecondsSinceEpoch - midMs;
      }
    } catch (_) {
      clockOffsetMs = 0;
    }
  }

  void _syncClockFromHeader(String? dateHeader) {
    if (dateHeader == null) return;
    try {
      final server = HttpDate.parse(dateHeader);
      clockOffsetMs = server.millisecondsSinceEpoch - DateTime.now().millisecondsSinceEpoch;
    } catch (_) {}
  }

  Future<Map<String, dynamic>> post(String path,
      [Map<String, dynamic>? body, int timeoutSec = 15]) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'X-Requested-With': 'XMLHttpRequest',
      'Origin': base,
      'Referer': '$base/h5/',
      if (token.isNotEmpty) 'authorization': 'bearer$token',
      if (token.isNotEmpty) 'lang': 'zh',
    };
    try {
      final r = await _web.requestOnce('POST', '$base$path',
          jsonBody: body ?? <String, dynamic>{},
          headers: headers,
          timeout: Duration(seconds: timeoutSec));
      _syncClockFromHeader(r.header('date'));
      try {
        final decoded = jsonDecode(r.body);
        if (decoded is Map<String, dynamic>) return decoded;
        return {'code': -1, 'msg': '响应格式异常'};
      } catch (_) {
        final short = r.body.length > 120 ? r.body.substring(0, 120) : r.body;
        return {'code': -1, 'msg': 'HTTP ${r.statusCode}: $short'};
      }
    } catch (e) {
      return {'code': -1, 'msg': '网络错误: $e'};
    }
  }

  void _loadCookieHeader(String raw) {
    for (final part in raw.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final name = part.substring(0, idx).trim();
      final value = part.substring(idx + 1).trim();
      if (name.isNotEmpty) _web.cookies.setSimple(name, value);
    }
  }

  static String? _firstGroup(String text, List<RegExp> patterns) {
    for (final p in patterns) {
      final m = p.firstMatch(text);
      if (m != null) return m.group(1);
    }
    return null;
  }

  Future<void> login() async {
    if (cfg.cookie.trim().isNotEmpty) {
      _loadCookieHeader(cfg.cookie);
      token = cfg.token.trim();
      final me = await post('/api/Member/my', {});
      if (_code(me) == '1') {
        _say('cookie 登录成功');
        return;
      }
      final casResp = await post('/api/cas/user', {});
      if (_code(casResp) == '1') {
        token = _path(casResp, 'member.token');
        _say('cookie 换 token 成功');
        return;
      }
      throw Exception('cookie 已过期: ${me['msg'] ?? ''}');
    }
    if (cfg.username.trim().isEmpty || cfg.password.isEmpty) {
      throw Exception('请先在账号中心绑定统一身份认证，或到 设置 → 图书馆抢座 配置账号/Cookie');
    }

    final loginUrl =
        '$cas/cas/login?service=${Uri.encodeQueryComponent(service)}';
    final page = await _web.requestOnce('GET', loginUrl);
    final execution = _firstGroup(page.body, [
      RegExp(r'name="execution"[^>]*?value="([^"]+)"', dotAll: true),
      RegExp(r'value="([^"]+)"[^>]*?name="execution"', dotAll: true),
    ]);
    if (execution == null) {
      throw Exception('CAS 登录页异常(HTTP ${page.statusCode})，没有 execution');
    }
    final pkResp = await _web.requestOnce('GET', '$cas/cas/v2/getPubKey');
    final pk = jsonDecode(pkResp.body) as Map<String, dynamic>;
    final modulus = '${pk['modulus'] ?? ''}';
    final exponent = '${pk['exponent'] ?? ''}';
    if (modulus.isEmpty || exponent.isEmpty) {
      throw Exception('获取 CAS 公钥失败');
    }

    final reversed = cfg.password.split('').reversed.join();
    final enc = casRsaEncryptHex(reversed, modulus, exponent);
    final form = 'username=${Uri.encodeQueryComponent(cfg.username.trim())}'
        '&password=${Uri.encodeQueryComponent(enc)}'
        '&execution=${Uri.encodeQueryComponent(execution)}'
        '&_eventId=submit&authcode=&rememberMe=true';
    final resp = await _web.requestOnce('POST', loginUrl,
        rawBody: form,
        contentType: 'application/x-www-form-urlencoded',
        headers: {'Referer': loginUrl});
    if (resp.statusCode != 302) {
      var msg = _firstGroup(
              resp.body, [RegExp(r'id="msg"[^>]*>([^<]*)<', dotAll: true)]) ??
          '账号或密码错误';
      if (msg.contains('验证码')) {
        msg += '（CAS 要求图形验证码，请改用 cookie 模式）';
      }
      throw Exception('CAS 登录失败: ${msg.trim()}');
    }

    // 手动跟跳转，抓 #/cas/?cas=<一次性码>
    String? casCode;
    var loc = resp.header('location');
    var currentUri = resp.uri;
    for (var hop = 0; loc != null && hop < 8; hop++) {
      final m = RegExp(r'[?&#]cas=([0-9a-f]{16,})').firstMatch(loc);
      if (m != null) casCode = m.group(1);
      final nextUri = currentUri.resolve(loc);
      final r = await _web.requestOnce('GET', nextUri.toString());
      currentUri = r.uri;
      loc = r.header('location');
    }
    if (casCode == null) {
      throw Exception('CAS 通过但没拿到 cas 码（流程可能变了）');
    }
    final user =
        await post('/api/cas/user', <String, dynamic>{'cas': casCode});
    if (_code(user) != '1') {
      throw Exception('/api/cas/user 换 token 失败: ${user['msg'] ?? ''}');
    }
    token = _path(user, 'member.token');
    if (token.isEmpty) throw Exception('登录成功但 token 为空');
    _say('登录成功: ${_path(user, 'member.name')}');
  }

  Future<List<SeatDay>> dates(int area, {bool force = false}) async {
    final at = _dateCacheAt[area];
    final cached = _dateCache[area];
    if (!force && at != null && cached != null) {
      final ttl = cached.isEmpty ? 5000 : 30000;
      if (DateTime.now().difference(at).inMilliseconds < ttl) return cached;
    }
    final out = <SeatDay>[];
    try {
      final r = await post('/api/Seat/date', {'build_id': area});
      if (_code(r) == '1') {
        final data = r['data'];
        if (data is List) {
          for (final d in data) {
            final dm = Map<String, dynamic>.from(d as Map);
            final day = '${dm['day'] ?? ''}';
            final times = <Map<String, dynamic>>[];
            final rawTimes = dm['times'];
            if (rawTimes is List) {
              for (final t in rawTimes) {
                final tm = Map<String, dynamic>.from(t as Map);
                if ('${tm['id'] ?? ''}'.isNotEmpty) times.add(tm);
              }
            }
            if (times.isNotEmpty) out.add(SeatDay(day, times));
          }
        }
      }
    } catch (e) {
      _say('查时段失败: $e');
    }
    _dateCacheAt[area] = DateTime.now();
    _dateCache[area] = out;
    return out;
  }

  Future<SeatSlot?> pickSlot(int area, {bool force = false}) async {
    final days = await dates(area, force: force);
    if (days.isEmpty) return null;
    String? target;
    if (cfg.date.trim().isNotEmpty) {
      target = cfg.date.trim();
    } else {
      final tmr = _tomorrow();
      if (days.any((d) => d.day == tmr)) {
        target = tmr;
      } else {
        target = _today();
      }
    }
    for (final d in days) {
      if (d.day != target) continue;
      for (final t in d.times) {
        final st = '${t['start'] ?? ''}';
        final en = '${t['end'] ?? ''}';
        if (cfg.start.trim().isNotEmpty && st != cfg.start.trim()) continue;
        if (cfg.end.trim().isNotEmpty && en != cfg.end.trim()) continue;
        return SeatSlot(d.day, '${t['id']}', st, en);
      }
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> seats(
      int area, SeatSlot slot, {List<String>? labelIds}) async {
    final out = <Map<String, dynamic>>[];
    try {
      final body = <String, dynamic>{
        'area': area,
        'segment': slot.id,
        'day': slot.day,
        'startTime': slot.start,
        'endTime': slot.end,
      };
      if (labelIds != null && labelIds.isNotEmpty) {
        body['label_id'] = labelIds.join(',');
      }
      final r = await post('/api/Seat/seat', body);
      final data = r['data'];
      if (data is List) {
        for (final s in data) {
          out.add(Map<String, dynamic>.from(s as Map));
        }
      }
    } catch (e) {
      _say('查座位失败: $e');
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> labels() async {
    final out = <Map<String, dynamic>>[];
    try {
      final r = await post('/api/seat/label', {});
      final data = r['data'];
      if (data is List) {
        for (final l in data) {
          out.add(Map<String, dynamic>.from(l as Map));
        }
      }
    } catch (_) {}
    return out;
  }

  Future<Map<String, dynamic>> confirm(String seatId, String segment) async {
    final plain = jsonEncode({'seat_id': '$seatId', 'segment': '$segment'});
    final dateKey = _todayKey();
    final key = '$dateKey${dateKey.split('').reversed.join()}';
    final cipher = aesCbcEncryptBase64(key, iv, plain);
    final body = <String, dynamic>{'aesjson': cipher};
    if (token.isNotEmpty) body['authorization'] = 'bearer$token';
    return post('/api/Seat/confirm', body, 15);
  }

  Future<List<Map<String, dynamic>>> mySeats() async {
    final out = <Map<String, dynamic>>[];
    try {
      final r = await post('/api/Member/seat', {});
      dynamic d = r['data'];
      if (d is Map) d = d['data'];
      if (d is List) {
        for (final o in d) {
          out.add(Map<String, dynamic>.from(o as Map));
        }
      }
    } catch (_) {}
    return out;
  }

  Future<Map<String, dynamic>> cancel(String id) =>
      post('/api/Space/cancel', {'id': id});

  static bool isFree(Map<String, dynamic> s) =>
      freeStatus.contains('${s['status'] ?? ''}');

  Map<String, dynamic>? chooseSeat(
      List<Map<String, dynamic>> list, int area) {
    final exclude = cfg.excludeSeats.map((e) => e.toUpperCase()).toSet();
    final free = list
        .where((s) => isFree(s) && !exclude.contains(_name(s)))
        .toList();
    if (free.isEmpty) return null;

    final wanted = cfg.wantedSeats(area);
    if (wanted.isNotEmpty) {
      for (final w in wanted) {
        for (final s in free) {
          if (_name(s) == w) return s;
        }
      }
      if (!cfg.fallbackAny) return null;
    }
    if (cfg.labels.isNotEmpty) {
      final ids = cfg.labels.map((l) => _labelMap[l] ?? l).toSet();
      for (final s in free) {
        final labels = s['labels'];
        if (labels is! List) continue;
        final seatIds = labels
            .whereType<Map>()
            .map((l) => '${l['id']}')
            .toSet();
        if (seatIds.intersection(ids).isNotEmpty) return s;
      }
    }
    return free.length > 1 ? free[_random.nextInt(free.length)] : free.first;
  }

  static bool _isFatal(String msg) =>
      fatalWords.any((k) => msg.contains(k));

  Future<void> _sleep(int ms) async {
    final end = DateTime.now().add(Duration(milliseconds: ms));
    while (!_stopped && DateTime.now().isBefore(end)) {
      final remain = end.difference(DateTime.now()).inMilliseconds;
      await Future.delayed(
          Duration(milliseconds: remain < 100 ? remain : 100));
    }
  }

  Future<void> _waitUntil(String at) async {
    final p = at.trim().split(':');
    final h = int.tryParse(p[0]) ?? 0;
    final m = p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0;
    final s = p.length > 2 ? int.tryParse(p[2]) ?? 0 : 0;
    final n = now();
    var target = DateTime(n.year, n.month, n.day, h, m, s);
    if (!target.isAfter(n)) {
      if (n.difference(target).inMilliseconds > 60000) {
        _say('放号时刻已过，立即开始');
        return;
      }
      target = target.add(const Duration(days: 1));
    }
    _say('等待放号 $at，还有 ${target.difference(n).inSeconds} 秒');
    while (!_stopped && target.difference(now()).inMilliseconds > 3000) {
      await Future.delayed(const Duration(milliseconds: 500));
    }
    while (!_stopped && target.difference(now()).inMilliseconds > 0) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
  }

  /// 主循环：多馆区轮询 → 发现空位立刻下单。
  Future<void> runQueue() async {
    var ok = false;
    var finalMsg = '已停止';
    try {
      _say('同步服务器时间…');
      await syncClock();
      final areas = cfg.targetAreas;
      _say('登录中…');
      final hasCred = cfg.cookie.trim().isNotEmpty ||
          (cfg.username.trim().isNotEmpty && cfg.password.isNotEmpty);
      if (!cfg.watchOnly) {
        if (!hasCred) {
          throw Exception('请先在账号中心绑定统一身份认证，或到 设置 → 图书馆抢座 配置账号/Cookie');
        }
        await login();
      } else if (hasCred) {
        try {
          await login();
        } catch (e) {
          _say('（仅监控，忽略登录失败: $e）');
        }
      }
      for (final l in await labels()) {
        if (l['name'] != null && l['id'] != null) {
          _labelMap['${l['name']}'] = '${l['id']}';
        }
      }
      if (!cfg.watchOnly) {
        await dates(areas.first, force: true);
      }
      if (cfg.openAt.trim().isNotEmpty) {
        await _waitUntil(cfg.openAt);
      }

      final deadline = DateTime.now().add(Duration(seconds: cfg.maxSeconds));
      _say('${cfg.watchOnly ? '监控' : '排队'}开始: 馆区 $areas'
          '｜时长 ${cfg.maxSeconds} 秒｜间隔 ${cfg.interval}s'
          '｜目标座位 ${cfg.wantedSeats(areas.first).isEmpty ? '任意空位' : cfg.wantedSeats(areas.first)}');
      var last = '';
      final seen = <int, String>{};
      var round = 0;
      var fatalStop = false;
      while (!_stopped && DateTime.now().isBefore(deadline)) {
        round++;
        for (final area in areas) {
          if (_stopped) break;
          var slot = await pickSlot(area);
          slot ??= await pickSlot(area, force: true);
          if (slot == null) {
            if (seen[area] != 'none') {
              seen[area] = 'none';
              _say('[$area] 还没有目标日期的号');
            }
            continue;
          }
          final seats = await this.seats(area, slot);
          if (seats.isEmpty) {
            last = '[$area] 座位列表为空';
            continue;
          }
          final freeNames = <String>[];
          for (final s in seats) {
            if (isFree(s)) freeNames.add('${s['name'] ?? ''}');
          }
          freeNames.sort();
          final sig = freeNames.join(',');
          if (seen[area] != sig) {
            seen[area] = sig;
            final sb = StringBuffer(
                '[$area] ${slot.day} ${slot.start}-${slot.end} 空闲 ${freeNames.length}');
            if (freeNames.isNotEmpty) {
              sb.write(': ');
              sb.write(freeNames.take(12).join(' '));
              if (freeNames.length > 12) sb.write(' …');
            }
            _say(sb.toString());
            for (final w in cfg.wantedSeats(area)) {
              String st = '';
              for (final s in seats) {
                if (_name(s) == w) st = '${s['status_name'] ?? ''}';
              }
              if (st.isNotEmpty) _say('      目标 $w: $st');
            }
          }
          if (cfg.watchOnly) continue;

          final pick = chooseSeat(seats, area);
          if (pick == null) {
            last = '[$area] 暂无目标空闲座位（共${seats.length}）';
            continue;
          }
          final resp = await confirm('${pick['id'] ?? ''}', slot.id);
          final code = _code(resp);
          var msg = '${resp['msg'] ?? ''}';
          if (msg.isEmpty) msg = '${resp['message'] ?? ''}';
          _say('第 $round 轮下单: [$area] ${slot.day} ${slot.start}-${slot.end} '
              '${pick['name'] ?? ''} -> $code $msg');
          if (code == '1') {
            ok = true;
            finalMsg = '预约成功: ${slot.day} ${slot.start}-${slot.end} '
                '${pick['nameMerge'] ?? ''} ${pick['name'] ?? ''}';
            break;
          }
          if (code == '10001') {
            throw Exception('会话失效(code=10001)，请更新账号中心密码或到 设置 → 图书馆抢座 更新 Cookie');
          }
          if (_isFatal(msg)) {
            finalMsg = '停止: $msg';
            fatalStop = true;
            break;
          }
          last = msg;
        }
        if (ok || _stopped || fatalStop) break;
        final sleepMs =
            (cfg.interval * 1000 * (0.85 + _random.nextDouble() * 0.3)).round();
        await _sleep(sleepMs);
      }
      if (!ok && !_stopped && !fatalStop) {
        finalMsg = '超时未抢到，最后结果: $last';
      }
    } catch (e) {
      finalMsg = '出错: $e';
    }
    _say(finalMsg);
    onFinish?.call(ok, finalMsg);
  }

  /// 只读检查：登录 + 我的预约。
  Future<String> checkText() async {
    final sb = StringBuffer();
    try {
      await login();
      final mine = await mySeats();
      sb.writeln('登录有效，当前预约 ${mine.length} 条');
      for (final r in mine.take(3)) {
        sb.writeln('  ${r['day'] ?? ''} ${r['start'] ?? ''}-${r['end'] ?? ''} '
            '${r['nameMerge'] ?? ''} ${r['no'] ?? ''} ${r['statusName'] ?? ''}');
      }
    } catch (e) {
      sb.writeln('失败: $e');
    }
    return sb.toString().trim();
  }

  /// 只读：列出所有目标馆区的日期/时段/空闲数。
  Future<String> listText() async {
    final sb = StringBuffer();
    for (final area in cfg.targetAreas) {
      sb.writeln('—— 馆区 $area ——');
      final days = await dates(area, force: true);
      if (days.isEmpty) sb.writeln('  暂无可用日期（未放号或 id 不对）');
      for (final d in days) {
        for (final t in d.times) {
          final slot = SeatSlot(
              d.day, '${t['id']}', '${t['start'] ?? ''}', '${t['end'] ?? ''}');
          final seats = await this.seats(area, slot);
          final free = seats.where(isFree).map((s) => '${s['name'] ?? ''}').toList();
          sb.writeln('  ${d.day} ${slot.start}-${slot.end} '
              '座位 ${seats.length} 空闲 ${free.length}'
              '${free.isEmpty ? '' : ': ${free.take(15).join(' ')}${free.length > 15 ? ' …' : ''}'}');
        }
      }
    }
    return sb.toString().trim();
  }
}
