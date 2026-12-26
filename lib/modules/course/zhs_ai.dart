import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fuckzju/modules/common/crypto_utils.dart';
import 'package:fuckzju/modules/common/web_client.dart';

String _escapeRegExp(String s) => s.replaceAllMapped(
    RegExp(r'[.*+?^${}()|[\]\\]'), (m) => '\\${m[0]}');

/// 智慧树 AI / OpenAI 答题封装（对应 fucker.py 的 Openai）。
class ZhsOpenai {
  final String baseUrl;
  final String apiKey;
  final String modelName;
  final bool useZhidao;
  final bool stream;
  final Map<String, dynamic> extra;
  final WebClient _web;

  ZhsOpenai({
    this.baseUrl = '',
    this.apiKey = '',
    this.modelName = '',
    this.useZhidao = false,
    WebClient? webClient,
    this.stream = false,
    Map<String, dynamic>? extra,
  })  : _web = webClient ?? WebClient(),
        extra = extra ?? {};

  static const String _prefix = '8ZflKEagfL';

  static String _contentOf(Map<String, dynamic> json) {
    final choices = json['choices'];
    if (choices is List && choices.isNotEmpty) {
      final first = choices[0];
      if (first is Map) {
        final message = first['message'];
        if (message is Map && message['content'] != null) {
          return '${message['content']}';
        }
        final delta = first['delta'];
        if (delta is Map && delta['content'] != null) {
          return '${delta['content']}';
        }
      }
    }
    throw Exception('Invalid completion response: $json');
  }

  static String? _parseStreamText(String body, String aimStart, String aimEnd) {
    var cache = '';
    final pattern = RegExp('${_escapeRegExp(aimStart)}(.*?)${_escapeRegExp(aimEnd)}',
        dotAll: true);
    for (final rawLine in body.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      try {
        final text = line.startsWith('data:') ? line.substring(5) : line;
        if (text.trim() == '[DONE]') continue;
        final dynamic j = jsonDecode(text);
        if (j is! Map) continue;
        final choices = j['choices'];
        if (choices is! List || choices.isEmpty) continue;
        final delta = choices[0] is Map ? (choices[0] as Map)['delta'] : null;
        final content = delta is Map ? delta['content'] : null;
        if (content != null && '$content'.isNotEmpty) {
          cache += '$content';
          if (pattern.hasMatch(cache)) return cache;
        }
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  Future<String> openaiCompletion(
    String prompt, {
    String aimStart = '```answer',
    String aimEnd = '```',
    int maxRetries = 3,
    Duration retryDelay = const Duration(seconds: 1),
  }) async {
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final url = '$base/v1/chat/completions';
    final body = {
      'messages': [
        {'role': 'user', 'content': prompt}
      ],
      'model': modelName,
      'stream': stream,
    };
    final client = WebClient(headers: {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $apiKey',
    });
    Object? lastError;
    for (var attempt = 0; attempt < maxRetries; attempt++) {
      try {
        final r = await client.requestOnce('POST', url,
            rawBody: jsonEncode(body), contentType: 'application/json');
        if (r.statusCode < 200 || r.statusCode >= 300) {
          throw HttpException('HTTP ${r.statusCode}: ${r.body}');
        }
        if (stream) {
          final parsed = _parseStreamText(r.body, aimStart, aimEnd);
          if (parsed != null) return parsed;
          throw Exception('Stream ended without answer');
        }
        return _contentOf(Map<String, dynamic>.from(jsonDecode(r.body) as Map));
      } catch (e) {
        lastError = e;
        if (attempt < maxRetries - 1) {
          await Future.delayed(retryDelay);
        }
      }
    }
    throw Exception('All completion attempts failed: $lastError');
  }

  static String _generateSessionNid() {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final rnd = Random.secure();
    final sb = StringBuffer('chatcmpl-');
    for (var i = 0; i < 24; i++) {
      sb.write(chars[rnd.nextInt(chars.length)]);
    }
    return sb.toString();
  }

  Future<String> zhiDaoCompletion(
    String prompt, {
    String aimStart = '```answer',
    String aimEnd = '```',
    int maxRetries = 3,
    Duration retryDelay = const Duration(seconds: 1),
  }) async {
    const baseUrl =
        'https://ai-knowledge-map-platform.zhihuishu.com/knowledgemap/gateway/t/qa/platform/stream';
    final body = <String, dynamic>{
      'messageList': [
        {'role': 'user', 'content': prompt}
      ],
      'modelCode': 'moonshot-v1-32k',
      'stream': stream,
      'sessionNid': _generateSessionNid(),
    };
    final inputString = jsonEncode({
      'messageList': '[object Object]',
      'modelCode': 'moonshot-v1-32k',
      'sessionNid': body['sessionNid'],
      'stream': stream,
    });
    final signature = md5Hex(_prefix + inputString);
    final url = '$baseUrl?sign=$signature';

    Object? lastError;
    for (var attempt = 0; attempt < maxRetries; attempt++) {
      try {
        final r = await _web.requestOnce('POST', url,
            rawBody: jsonEncode(body), contentType: 'application/json');
        if (r.statusCode < 200 || r.statusCode >= 300) {
          throw HttpException('HTTP ${r.statusCode}: ${r.body}');
        }
        if (stream) {
          final parsed = _parseStreamText(r.body, aimStart, aimEnd);
          if (parsed != null) return parsed;
          throw Exception('Stream ended without answer');
        }
        var text = r.body;
        if (text.startsWith('data:')) text = text.substring(5);
        final j = jsonDecode(text);
        if (j is Map) {
          return _contentOf(Map<String, dynamic>.from(j));
        }
        throw Exception('Invalid response: $text');
      } catch (e) {
        lastError = e;
        if (attempt < maxRetries - 1) {
          await Future.delayed(retryDelay);
        }
      }
    }
    throw Exception('All completion attempts failed: $lastError');
  }

  String _baseTemplate(
    String question,
    List<Map<String, dynamic>> choices,
    List<Map<String, dynamic>> referenceMaterials,
    String answerType,
  ) {
    String referenceMaterial;
    if (referenceMaterials.isEmpty) {
      referenceMaterial = '';
    } else {
      referenceMaterial = referenceMaterials
          .map((m) =>
              '```${m['name'] ?? ''}\n${m['content'] ?? ''}\n```')
          .join('参考资料：\n');
    }

    final aiBackground =
        '假设你是一名学生，正在学习《${extra['courseName'] ?? '未知课程'}》。需要严格按照考试要求完成一道题目，否则无法及格。\n';
    final theme =
        extra.containsKey('theme') ? '现在，你学习到了${extra['theme']}。\n' : '';
    final knowledgePoint = extra.containsKey('knowledgePoint')
        ? '本次考察知识点为${extra['knowledgePoint']}。\n'
        : '';

    final answerRequirement = '''本题为$answerType，请从选项中选择${answerType == '单选题' ? '最合适的答案' : '所有正确的答案'}，回答放到markdown代码块中，例如：

        ```answer
        [{"id": 652308395, "content": "<p>仅涉及心、肺、肝、肾及脑相关疾病</p>"}]
        ```
        答案必须为满足格式的json字符串(列表，单选也要是列表)，否则视为无效答案，不能得分。在这个markdown代码块（answer）外，你需要解释为什么你认为这个答案是正确的，并且标注出你选择这个答案的依据，这些依据必须有一定的权威性。（我提供给你的参考资料绝对权威可信）
        ''';
    final questionContent = '现在，请听题：\n\n$question\n\n';
    final choicesContent =
        '选项如下：```choices\n${const JsonEncoder.withIndent('    ').convert(choices)}\n```\n';
    return referenceMaterial +
        aiBackground +
        theme +
        knowledgePoint +
        answerRequirement +
        questionContent +
        choicesContent;
  }

  String singleChoiceTemplate(String question, List<Map<String, dynamic>> choices,
          List<Map<String, dynamic>> referenceMaterials) =>
      _baseTemplate(question, choices, referenceMaterials, '单选题');

  String multipleChoiceTemplate(String question, List<Map<String, dynamic>> choices,
          List<Map<String, dynamic>> referenceMaterials) =>
      _baseTemplate(question, choices, referenceMaterials, '多选题');

  String judgementTemplate(String question, List<Map<String, dynamic>> choices,
          List<Map<String, dynamic>> referenceMaterials) =>
      _baseTemplate(question, choices, referenceMaterials, '判断题');

  Future<List<dynamic>> generateAnswer(String prompt) async {
    // 近似 tiktoken 截断：取末尾约 2.79 万 token（按字符数保守估算）
    const maxChars = 60000;
    if (prompt.length > maxChars) {
      prompt = prompt.substring(prompt.length - maxChars);
    }
    final completion =
        useZhidao ? await zhiDaoCompletion(prompt) : await openaiCompletion(prompt);
    final normalized = completion.replaceAll('\r\n', '\n');
    final match =
        RegExp(r'```answer\n(.*?)\n```', dotAll: true).firstMatch(normalized);
    if (match == null) {
      throw Exception('Answer block not found in completion');
    }
    final answerStr = match.group(1)!;
    dynamic answerList;
    try {
      answerList = jsonDecode(answerStr);
    } catch (_) {
      try {
        answerList = jsonDecode(answerStr.replaceAll("'", '"'));
      } catch (_) {
        throw Exception('Invalid answer format: $answerStr');
      }
    }
    if (answerList is! List) {
      throw Exception('Answer should be a list, got: ${answerList.runtimeType}');
    }
    final answers = <dynamic>[];
    for (final answer in answerList) {
      if (answer is! Map || !answer.containsKey('id') || !answer.containsKey('content')) {
        throw Exception('Invalid answer format: $answer');
      }
      answers.add(answer['id']);
    }
    return answers;
  }
}

/// 将 PPT（通过 Moonshot 文件接口提取文本）转为纯文本（对应 fucker.py 的 PptToTxt）。
class PptToTxt {
  final String key;
  final String baseUrl;
  final Directory cacheDir;
  final bool deleteImmediately;
  final int maxFileSize = 100 * 1024 * 1024;
  final int maxCacheFiles = 500;
  final int maxCacheSize = 8 * 1024 * 1024 * 1024;

  final Map<String, Map<String, dynamic>> _fileCache = {};
  final WebClient _web;

  PptToTxt({
    required this.key,
    this.baseUrl = 'https://api.moonshot.cn/v1',
    required this.cacheDir,
    this.deleteImmediately = false,
  }) : _web = WebClient(headers: {'Authorization': 'Bearer $key'}) {
    _initializeCache();
  }

  String get _base {
    final b = baseUrl.trim().isEmpty ? 'https://api.moonshot.cn/v1' : baseUrl.trim();
    return b.endsWith('/') ? b.substring(0, b.length - 1) : b;
  }

  Future<void> _initializeCache() async {
    try {
      final r = await _web.requestOnce('GET', '$_base/files');
      if (r.statusCode < 200 || r.statusCode >= 300) return;
      final j = jsonDecode(r.body);
      final data = j is Map ? j['data'] : null;
      if (data is List) {
        for (final f in data) {
          if (f is Map && f['filename'] != null) {
            _fileCache['${f['filename']}'] = {
              'id': f['id'],
              'size': f['bytes'] ?? 0,
              'created_at': f['created_at'] ?? 0,
            };
          }
        }
      }
    } catch (_) {
      // 初始化失败时走无缓存路径
    }
  }

  Future<String> parseTxt(String url) async {
    try {
      final localPath = await _getFilePath(url);
      final file = File(localPath);
      final fileSize = await file.length();
      if (fileSize > maxFileSize) {
        throw Exception(
            'File size ($fileSize bytes) exceeds the maximum allowed size ($maxFileSize bytes)');
      }
      final fileId = await _uploadFile(localPath, fileSize);
      final textContent = await _extractText(fileId);
      await _manageCache();
      return textContent;
    } catch (_) {
      return '';
    }
  }

  Future<String> _getFilePath(String url) async {
    final uri = Uri.parse(url);
    final filePath = uri.path.startsWith('/') ? uri.path.substring(1) : uri.path;
    final localPath = '${cacheDir.path}/AiDownloadCache/$filePath';
    if (await File(localPath).exists()) return localPath;
    final r = await WebClient().requestOnce('GET', url);
    if (r.statusCode != 200) {
      throw Exception('Failed to download file: ${r.statusCode}');
    }
    final f = File(localPath);
    await f.parent.create(recursive: true);
    await f.writeAsBytes(r.bytes);
    return localPath;
  }

  Future<String> _uploadFile(String filePath, int fileSize) async {
    final filename = filePath.split('/').last;
    final cached = _fileCache[filename];
    if (cached != null && '${cached['size']}' == '$fileSize') {
      return '${cached['id']}';
    }
    final bytes = await File(filePath).readAsBytes();
    final boundary = '----FuckZJU${DateTime.now().microsecondsSinceEpoch}';
    final head = '--$boundary\r\n'
        'Content-Disposition: form-data; name="purpose"\r\n\r\n'
        'file-extract\r\n'
        '--$boundary\r\n'
        'Content-Disposition: form-data; name="file"; filename="$filename"\r\n'
        'Content-Type: application/octet-stream\r\n\r\n';
    final tail = '\r\n--$boundary--\r\n';
    final bodyBytes = <int>[
      ...utf8.encode(head),
      ...bytes,
      ...utf8.encode(tail),
    ];
    final client = HttpClient();
    try {
      final req = await client
          .postUrl(Uri.parse('$_base/files'))
          .timeout(const Duration(seconds: 60));
      req.headers.set('Authorization', 'Bearer $key');
      req.headers.set('Content-Type', 'multipart/form-data; boundary=$boundary');
      req.contentLength = bodyBytes.length;
      req.add(bodyBytes);
      final resp = await req.close().timeout(const Duration(seconds: 120));
      final respBytes = await resp.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
      final text = utf8.decode(respBytes, allowMalformed: true);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException('Upload failed ${resp.statusCode}: $text');
      }
      final j = jsonDecode(text);
      final id = j is Map ? j['id'] : null;
      if (id == null) throw Exception('Upload response missing id');
      _fileCache[filename] = {
        'id': id,
        'size': fileSize,
        'created_at': DateTime.now().millisecondsSinceEpoch / 1000.0,
      };
      return '$id';
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _extractText(String fileId) async {
    try {
      final r = await _web.requestOnce('GET', '$_base/files/$fileId/content');
      if (r.statusCode < 200 || r.statusCode >= 300) {
        throw HttpException('Extract failed ${r.statusCode}: ${r.body}');
      }
      final fileContent = r.body;
      try {
        final j = jsonDecode(fileContent);
        if (j is Map && j.containsKey('content')) return '${j['content']}';
        return fileContent;
      } catch (_) {
        return fileContent;
      }
    } finally {
      if (deleteImmediately) {
        await _deleteFile(fileId);
      }
    }
  }

  Future<void> _deleteFile(String fileId) async {
    try {
      await _web.requestOnce('DELETE', '$_base/files/$fileId');
      _fileCache.removeWhere((k, v) => '${v['id']}' == fileId);
    } catch (_) {
      // ignore
    }
  }

  Future<void> _manageCache() async {
    var totalSize = _fileCache.values.fold<int>(
        0, (a, f) => a + (int.tryParse('${f['size']}') ?? 0));
    var totalFiles = _fileCache.length;
    while ((totalFiles > maxCacheFiles || totalSize > maxCacheSize) &&
        _fileCache.isNotEmpty) {
      String? oldestName;
      var oldestTime = double.infinity;
      _fileCache.forEach((name, f) {
        final t = double.tryParse('${f['created_at']}') ?? 0;
        if (t < oldestTime) {
          oldestTime = t;
          oldestName = name;
        }
      });
      if (oldestName == null) break;
      final oldest = _fileCache[oldestName]!;
      totalSize -= int.tryParse('${oldest['size']}') ?? 0;
      totalFiles--;
      await _deleteFile('${oldest['id']}');
    }
  }
}
