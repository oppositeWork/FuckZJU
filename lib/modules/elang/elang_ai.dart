import 'dart:convert';

import 'package:fuckzju/modules/common/web_client.dart';

import 'elang_client.dart';
import 'elang_crypto.dart';
import 'elang_models.dart';

class ElangAiSolver {
  static const int _maxArticleChars = 60000;

  static String completionUrl(String rawBase) {
    var base = rawBase.trim();
    if (base.isEmpty) base = 'https://api.openai.com';
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/chat/completions')) return base;
    if (RegExp(r'/v\d+$').hasMatch(base)) return '$base/chat/completions';
    return '$base/v1/chat/completions';
  }

  static String _questionPrompt(ElangQuestion q, int index) {
    final head = 'Q${index + 1} (job_id=${q.id}, type=${q.typeId}): '
        '${elangStripHtml(q.title)}';
    if (q.isSingle || q.isMulti) {
      final opts = q.options
          .map((o) => '${o.label}. ${elangStripHtml(o.title)}')
          .join('\n');
      return '$head\n$opts'
          '${q.isMulti ? '\n(多选题，逗号分隔字母)' : '\n(单选题，一个字母)'}';
    }
    if (q.isInputFill) {
      return '$head\n(输入填空，共${elangFillBlankCount(q)}空，按空序用 | 分隔各答案)';
    }
    if (q.isSelectFill) {
      final groups = q.stdGroups;
      final shared = !(groups.isNotEmpty && groups.first.options.isNotEmpty);
      final bank = shared
          ? '\n共享词库: '
              '${q.options.map((o) => '${o.label}.${elangStripHtml(o.title)}').join(' / ')}'
          : '';
      final per = shared
          ? ''
          : '\n${groups.asMap().entries.map((e) => '空${e.key + 1}选项: ${e.value.options.map((o) => '${o.label}. ${elangStripHtml(o.title)}').join(' / ')}').join('\n')}';
      return '$head$bank$per\n'
          '(选择填空，共${elangFillBlankCount(q)}空，按空序用 | 分隔各选项字母，必须从上述选项中选择)';
    }
    return '$head\n(主观简答，直接用英文作答)';
  }

  static String normalizeAnswerForQuestion(ElangQuestion q, String raw) {
    final ans = raw.trim();
    if (ans.isEmpty) throw const FormatException('答案为空');
    if (q.isSingle || q.isMulti) {
      return elangNormalizeAnswer(ans, q.options, multi: q.isMulti);
    }
    if (q.isInputFill) {
      final parts = ans.split('|').map((s) => s.trim()).toList();
      if (parts.length != elangFillBlankCount(q) ||
          parts.any((p) => p.isEmpty)) {
        throw FormatException(
            '输入填空答案非法（应为 ${elangFillBlankCount(q)} 空，用 | 分隔）');
      }
      return parts.join('|');
    }
    if (q.isSelectFill) {
      final parts = ans.split('|').map((s) => s.trim().toUpperCase()).toList();
      final expected = elangFillBlankCount(q);
      if (parts.length != expected) {
        throw FormatException('选择填空空数不符（应为 $expected 空，实际 ${parts.length} 空）');
      }
      final labels = <String>[];
      for (var i = 0; i < parts.length; i++) {
        final p = parts[i];
        final opts = q.selectOptionsFor(i);
        ElangOption? match;
        for (final o in opts) {
          if (o.label.trim().toUpperCase() == p ||
              o.title.trim().toUpperCase() == p) {
            match = o;
            break;
          }
        }
        if (match == null) {
          throw FormatException('选择填空第 ${i + 1} 空选项非法: "$p"');
        }
        labels.add(match.label);
      }
      return labels.join('|');
    }
    if (q.isSubjective) return ans;
    throw FormatException('不支持题型 ${q.typeId}');
  }

  static Future<Map<int, String>> solve({
    required String articleText,
    required List<ElangQuestion> questions,
    required String baseUrl,
    required String apiKey,
    required String model,
  }) async {
    if (questions.isEmpty) return const {};
    final base = baseUrl.trim();
    final key = apiKey.trim();
    final modelName = model.trim();
    if (key.isEmpty || modelName.isEmpty) {
      throw const ElangException(
        '未配置 AI 接口：请在「设置 → 智慧树刷课 → AI 答题 API 设置」中填写 API Base、Key 与模型，或关闭「使用 AI 作答」改用标准答案',
        kind: ElangErrorKind.auth,
      );
    }
    final article = articleText.length > _maxArticleChars
        ? articleText.substring(0, _maxArticleChars)
        : articleText;
    final qBlock = [
      for (var i = 0; i < questions.length; i++)
        _questionPrompt(questions[i], i),
    ].join('\n\n');
    final messages = [
      {
        'role': 'system',
        'content': '你是英语阅读理解助手。根据文章回答所有题目。单选输出一个选项字母；'
            '多选输出逗号分隔字母；填空/选择填空按空序用 | 分隔；简答输出英文句子。'
            '只输出JSON，格式: {"answers":[{"job_id":<id>,"answer":"<答案>"}]}',
      },
      {
        'role': 'user',
        'content': 'ARTICLE:\n$article\n\nQUESTIONS:\n$qBlock',
      },
    ];
    final url = completionUrl(base);
    final web = WebClient(
      headers: {'Authorization': 'Bearer $key'},
      timeout: const Duration(seconds: 120),
    );
    Future<HttpResult> call(bool jsonFormat) {
      final body = <String, dynamic>{
        'model': modelName,
        'messages': messages,
        'temperature': 0,
        if (jsonFormat) 'response_format': {'type': 'json_object'},
      };
      return web.requestOnce('POST', url,
          jsonBody: body,
          headers: {'Content-Type': 'application/json; charset=utf-8'});
    }

    HttpResult result;
    try {
      result = await call(true);
      if (result.statusCode == 400 || result.statusCode == 422) {
        result = await call(false);
      }
    } on Object catch (e) {
      throw ElangException('AI 接口请求失败：$e');
    }
    if (result.statusCode < 200 || result.statusCode >= 300) {
      final summary = result.body.length > 240
          ? result.body.substring(0, 240)
          : result.body;
      throw ElangException('AI 接口 HTTP ${result.statusCode}：$summary');
    }
    String content;
    try {
      final decoded = jsonDecode(result.body);
      final choices = decoded['choices'];
      if (choices is! List || choices.isEmpty) {
        throw const FormatException('缺少 choices');
      }
      final first = choices.first;
      final message = first is Map ? first['message'] : null;
      content = '${message is Map ? message['content'] ?? '' : ''}';
    } on Object catch (e) {
      throw ElangException('AI 响应解析失败：$e');
    }
    final match = RegExp(r'\{[\s\S]*\}').firstMatch(content);
    if (match == null) {
      throw ElangException(
          'AI 返回中未找到 JSON：${content.length > 200 ? content.substring(0, 200) : content}');
    }
    Map<String, dynamic> parsed;
    try {
      parsed = Map<String, dynamic>.from(jsonDecode(match.group(0)!) as Map);
    } on Object catch (e) {
      throw ElangException('AI 返回 JSON 无法解析：$e');
    }
    final rawAnswers = parsed['answers'];
    if (rawAnswers is! List) {
      throw const ElangException('AI 返回缺少 answers 列表');
    }
    final rawMap = <String, String>{};
    for (final item in rawAnswers) {
      if (item is Map && item['job_id'] != null) {
        rawMap['${item['job_id']}'] = '${item['answer'] ?? ''}'.trim();
      }
    }
    final resultMap = <int, String>{};
    for (final q in questions) {
      final raw = rawMap['${q.id}'];
      if (raw == null || raw.isEmpty) {
        throw ElangException('AI 未作答题目 job_id=${q.id}');
      }
      if (!q.isSupported) {
        throw ElangException('不支持题型 ${q.typeId} (job_id=${q.id})');
      }
      try {
        resultMap[q.id] = normalizeAnswerForQuestion(q, raw);
      } on FormatException catch (e) {
        throw ElangException('AI 答案非法 job_id=${q.id}：「$raw」(${e.message})');
      }
    }
    return resultMap;
  }
}
