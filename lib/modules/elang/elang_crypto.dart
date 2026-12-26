import 'dart:convert';

import 'package:fuckzju/modules/common/crypto_utils.dart';

import 'elang_models.dart';

const String elangBaseUrl = 'https://elang.zju.edu.cn/en';
const String elangSignSecret = 'zjuEnglish';
const String elangJobAesKey = '1234561234561111';
const String elangOAuthClientId = 'oE2sT0Qxx99SLkezd4';
const String elangOAuthRedirectUri = 'https://elang.zju.edu.cn/#/authLogin';

const String elangUserAgent =
    'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

Map<String, String> elangSignHeaders(Map<String, dynamic> data) {
  final keys = data.keys.where((k) => data[k] != null).toList()..sort();
  final signStr = keys.map((k) => '$k=${data[k]}').join();
  return {
    'checkParams': keys.join(','),
    'checkSign': md5Hex('$signStr$elangSignSecret'),
  };
}

List<Map<String, dynamic>> elangDecryptJobs(String cipherBase64) {
  final plain =
      aesCbcDecryptBase64(elangJobAesKey, elangJobAesKey, cipherBase64.trim());
  final decoded = jsonDecode(plain);
  if (decoded is! List) {
    throw const FormatException('题目解密结果不是数组');
  }
  return [
    for (final item in decoded)
      if (item is Map) Map<String, dynamic>.from(item),
  ];
}

String elangStripHtml(String input) {
  var s = input.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'</p>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<[^>]+>'), '');
  s = s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');
  s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return s.trim();
}

/// 归一化选项答案：按选项顺序输出大写字母，多选用逗号分隔。
String elangNormalizeAnswer(
  String raw,
  List<ElangOption> options, {
  required bool multi,
}) {
  final labels = [
    for (final o in options)
      if (o.label.trim().isNotEmpty) o.label.trim().toUpperCase(),
  ];
  final normalized = raw.trim().toUpperCase();
  if (normalized.isEmpty) {
    throw const FormatException('答案为空');
  }
  final letters =
      normalized.split(RegExp(r'[,，\s]+')).where((e) => e.isNotEmpty).toList();
  if (multi && letters.length == 1 && !labels.contains(letters.first)) {
    final chars = letters.first.split('');
    if (chars.every(labels.contains)) {
      return labels.where(chars.contains).join(',');
    }
  }
  if (letters.any((l) => !labels.contains(l))) {
    throw FormatException('答案包含非法选项: $raw');
  }
  if (!multi && letters.length != 1) {
    throw FormatException('单选题答案不唯一: $raw');
  }
  if (multi && letters.isEmpty) {
    throw const FormatException('多选题答案为空');
  }
  if (multi) {
    return labels.where(letters.contains).join(',');
  }
  return letters.first;
}

String elangNormalizeFillText(String value) => value
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'[,，]+'), ' ')
    .replaceAll(RegExp(r'[.。]+'), '')
    .replaceAll(RegExp(r'\s+'), ' ');

/// 空位数 = max(标题 `_(n)_` 标记数, 标准答案组数, 1)。
int elangFillBlankCount(ElangQuestion q) {
  final title = q.title
      .replaceAll('__（', '_(')
      .replaceAll('）_', ')_')
      .replaceAll(RegExp(r'<p[^>]*>', caseSensitive: false), '<br>')
      .replaceAll(RegExp(r'</p>', caseSensitive: false), '');
  final chunks = RegExp(r'_\((\d+)\)_+').allMatches(title).length;
  final stdCount = q.typeId == 2 ? q.options.length : q.stdGroups.length;
  final count = chunks > stdCount ? chunks : stdCount;
  return count < 1 ? 1 : count;
}

int elangIsFillRight(String userAnswer, String standardAnswer) {
  final userValue = elangNormalizeFillText(userAnswer);
  if (userValue.isEmpty) return 0;
  final raw = standardAnswer.trim();
  if (raw.isEmpty) return 0;
  var standards = raw
      .split(RegExp(r'\s*&\s*'))
      .map(elangNormalizeFillText)
      .where((e) => e.isNotEmpty)
      .toList();
  final tokens = raw
      .split(RegExp(r'\s*&\s*|\s+'))
      .map(elangNormalizeFillText)
      .where((e) => e.isNotEmpty)
      .toList();
  if (tokens.length > 1 && tokens.every((e) => e.length < 2)) {
    final answerSet = tokens.toSet();
    final userTokens =
        userValue.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    return userTokens.isNotEmpty && userTokens.every(answerSet.contains)
        ? 1
        : 0;
  }
  if (tokens.isNotEmpty && tokens.every((e) => RegExp(r'^\d+$').hasMatch(e))) {
    return elangNormalizeFillText(tokens.join(' ')) == userValue ? 1 : 0;
  }
  standards = standards
      .map((item) => item.replaceAll(RegExp(r'[,，]+'), '').trim())
      .toList();
  return standards.contains(userValue) ? 1 : 0;
}

Map<int, String> elangStandardAnswers(List<ElangQuestion> questions) {
  final map = <int, String>{};
  for (final q in questions) {
    if (q.isSingle || q.isMulti) {
      map[q.id] = q.optionsAnswer.trim().toUpperCase();
    } else if (q.isInputFill) {
      map[q.id] = q.options.map((o) => o.title.trim()).join('|');
    } else if (q.isSelectFill) {
      map[q.id] = q.stdGroups.map((g) => g.title.trim()).join('|');
    } else if (q.isSubjective) {
      map[q.id] = q.optionsAnswer.trim();
    } else {
      throw FormatException('题型 ${q.typeId} 不支持');
    }
  }
  return map;
}

List<Map<String, dynamic>> elangBuildPayload(
  List<ElangQuestion> questions,
  Map<int, String> answerMap, {
  required int sid,
  required int resourceId,
}) {
  final payload = <Map<String, dynamic>>[];
  for (final q in questions) {
    final raw = answerMap[q.id] ?? '';
    final rid = q.resourceId > 0 ? q.resourceId : resourceId;
    final base = <String, dynamic>{
      'user_id': '$sid',
      'job_id': q.id,
      'type_id': q.typeId,
      'resource_id': rid,
    };
    if (q.isSingle) {
      final a = raw.trim().toUpperCase();
      payload.add({
        ...base,
        'lable': a,
        'answer': a,
        'is_right': q.optionsAnswer.trim() == a ? 1 : 0,
      });
    } else if (q.isMulti) {
      final a = raw.trim().toUpperCase();
      payload.add({
        ...base,
        'answer': a,
        'is_right': q.optionsAnswer.trim() == a ? 1 : 0,
      });
    } else if (q.isInputFill) {
      final parts = raw.split('|');
      final std = q.options;
      final count = elangFillBlankCount(q);
      for (var i = 0; i < count; i++) {
        final answer = (i < parts.length ? parts[i] : '').trim();
        final stdTitle = i < std.length ? std[i].title : '';
        payload.add({
          ...base,
          'lable': i + 1,
          'answer': answer,
          'is_right': elangIsFillRight(answer, stdTitle),
        });
      }
    } else if (q.isSelectFill) {
      final parts = raw.split('|');
      final groups = q.stdGroups;
      final count = elangFillBlankCount(q);
      for (var i = 0; i < count; i++) {
        final want = (i < parts.length ? parts[i] : '').trim().toUpperCase();
        final options = q.selectOptionsFor(i);
        ElangOption? opt;
        for (final o in options) {
          if (o.label.trim().toUpperCase() == want) {
            opt = o;
            break;
          }
        }
        final groupTitle = i < groups.length ? groups[i].title : '';
        payload.add({
          ...base,
          'lable': i + 1,
          'answer': opt == null ? '' : '${opt.label}-${opt.title}',
          'is_right': opt != null && groupTitle == opt.label ? 1 : 0,
        });
      }
    } else if (q.isSubjective) {
      payload.add({
        ...base,
        'answer': raw,
        'is_right': 0,
      });
    } else {
      throw FormatException('题型 ${q.typeId} 不支持 (job_id=${q.id})');
    }
  }
  return payload;
}

List<Map<String, dynamic>> elangMarkerPayload({
  required int sid,
  required int resourceId,
}) =>
    [
      {
        'user_id': '$sid',
        'job_id': 0,
        'type_id': 999,
        'answer': '',
        'is_right': 1,
        'resource_id': resourceId,
      },
    ];

DateTime? elangTokenExpiry(String token) {
  try {
    final parts = token.split('.');
    if (parts.length < 2) return null;
    final payload =
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
    final map = jsonDecode(payload);
    if (map is Map && map['exp'] is num) {
      return DateTime.fromMillisecondsSinceEpoch(
          (map['exp'] as num).toInt() * 1000);
    }
  } catch (_) {}
  return null;
}
