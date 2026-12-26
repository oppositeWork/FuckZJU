import 'dart:convert';

import 'package:fuckzju/modules/common/crypto_utils.dart';

const String kZhsIv = '1g3qqdh4jvbskb9x';
const String kZhsHomeKey = '7q9oko0vqb3la20r';
const String kZhsAiKey = 'hw2fdlwcj4cs1mx7';
const String kZhsVideoKey = 'azp53h0kft7qi78q';
const String kZhsQaKey = 'kcGOlISPkYKRksSK';
const String kZhsExamKey = 'onbfhdyvz8x7otrp';
const String kZhsSignSalt = 'o6xpt3b#Qy\$Z';

/// 智慧树接口参数加密：AES-CBC/PKCS7 + base64。
String zhsEncrypt(Object data, String key) {
  final plain = data is String ? data : jsonEncode(data);
  return aesCbcEncryptBase64(key, kZhsIv, plain);
}

String zhsDecrypt(String data, String key) =>
    aesCbcDecryptBase64(key, kZhsIv, data);

/// 智慧树进度上报的混淆串生成（等价于 zd_utils.getEv）。
String zhsGetEv(List<dynamic> data, {String key = 'zzpttjd'}) {
  final input = data.map((e) => '$e').join(';');
  final buf = StringBuffer();
  var i = 0;
  for (final code in input.codeUnits) {
    final k = key.codeUnitAt(i % key.length);
    i++;
    var tmp = (code ^ k).toRadixString(16);
    if (tmp.length < 2) tmp = '0$tmp';
    buf.write(tmp);
  }
  return buf.toString();
}

/// 观看轨迹点（等价于 zd_utils.WatchPoint）。
class WatchPoint {
  final List<int> _wp = [];
  int last = 1;

  WatchPoint([int init = 0]) {
    reset(init);
  }

  static const int _interval = 2;

  void add(int end, [int? start]) {
    start ??= last;
    final e = end.toInt();
    last = e;
    for (var i = start; i <= e; i += _interval) {
      _wp.add(_gen(i));
    }
  }

  String get() => _wp.join(',');

  void reset(int init) {
    _wp
      ..clear()
      ..addAll([0, 1]);
    last = init <= 0 ? 1 : init;
  }

  static int _gen(int time) => time ~/ 5 + 2;
}

/// Python timedelta 的字符串形式，如 0:00:30 / 1:02:03。
String zhsHms(int seconds) {
  final neg = seconds < 0;
  var s = seconds.abs();
  final days = s ~/ 86400;
  s %= 86400;
  final h = s ~/ 3600;
  s %= 3600;
  final m = s ~/ 60;
  s %= 60;
  final base = '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  final prefix = days > 0 ? '$days day${days == 1 ? '' : 's'}, ' : '';
  return '${neg ? '-' : ''}$prefix$base';
}

String zhsSign(Map<String, dynamic> p) {
  final raw = kZhsSignSalt +
      '${p['uuid']}' +
      '${p['courseId']}' +
      '${p['fileId']}' +
      '${p['studyTotalTime']}' +
      '${p['startDate']}' +
      '${p['endDate']}' +
      '${p['endWatchTime']}' +
      '${p['startWatchTime']}' +
      '${p['uuid']}';
  return md5Hex(raw);
}
