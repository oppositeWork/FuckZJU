import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fuckzju/modules/course/zhs_ai.dart';
import 'package:fuckzju/modules/course/zhs_client.dart';
import 'package:fuckzju/modules/course/zhs_crypto.dart';
import 'package:fuckzju/modules/course/zhs_json.dart';
import 'package:fuckzju/modules/course/zhs_models.dart';

/// AI 课程考试上下文（对应 fucker.py 的 ExamCtx）。
class ZhsExamCtx {
  final ZhsFucker fucker;
  final int courseId;
  final dynamic knowledgeId;
  final dynamic examTestId;
  final dynamic examPaperId;
  final Map<String, dynamic> opExtra;
  final ZhsAiConfig aiConfig;
  final Directory cacheDir;
  final void Function(String label, double ratio)? onProgress;

  Map<String, dynamic> answerCache = {};
  Map<String, dynamic> allAnswerCache = {};
  List<dynamic>? sheetContent;
  int timeUpdateIndex = 0;
  bool examStopped = false;
  List<Map<String, dynamic>> referenceMaterials = [];

  ZhsExamCtx({
    required this.fucker,
    required this.courseId,
    required this.knowledgeId,
    required this.examTestId,
    required this.examPaperId,
    required this.opExtra,
    required this.aiConfig,
    Directory? cacheDir,
    this.onProgress,
  }) : cacheDir = cacheDir ?? Directory('${Directory.systemTemp.path}/fuckzju');

  late final ZhsOpenai? op = _createOp();

  ZhsOpenai? _createOp() {
    if (!aiConfig.enabled) return null;
    if (aiConfig.useZhidaoAi) {
      return ZhsOpenai(
        useZhidao: true,
        webClient: fucker.sessionSnapshot(),
        stream: aiConfig.useStream,
        extra: opExtra,
      );
    }
    return ZhsOpenai(
      baseUrl: aiConfig.openaiBase,
      apiKey: aiConfig.openaiKey,
      modelName: aiConfig.openaiModel,
      stream: aiConfig.useStream,
      extra: opExtra,
    );
  }

  void _log(String s) => fucker.onLog?.call('        $s');

  Future<void> _sleep(int ms) async {
    var remain = ms;
    while (remain > 0) {
      final step = min(250, remain);
      await Future.delayed(Duration(milliseconds: step));
      remain -= step;
      if (fucker.isCancelled) throw ZhsCancelled();
    }
  }

  //  ------------------------- answer cache -------------------------

  Directory _courseDir() => Directory('${cacheDir.path}/aiexamAnswer/$courseId');

  File _answerFile(dynamic testId) => File('${_courseDir().path}/$testId.json');

  File _allAnswerFile() => File('${_courseDir().path}/data.json');

  Future<File> _ensureFile(File f) async {
    await f.parent.create(recursive: true);
    if (!await f.exists()) {
      await f.writeAsString('{}');
    }
    return f;
  }

  Map<String, dynamic> _readMapFile(File f) {
    try {
      if (!f.existsSync()) return {};
      final j = jsonDecode(f.readAsStringSync());
      return j is Map ? Map<String, dynamic>.from(j) : {};
    } catch (_) {
      return {};
    }
  }

  Map<String, dynamic> _normalizeCache(Map<String, dynamic> raw) {
    final out = <String, dynamic>{};
    raw.forEach((key, value) {
      if (value is! Map) return;
      final v = Map<String, dynamic>.from(value);
      final idx = key.indexOf('_');
      if (idx >= 0) {
        final questionId = key.substring(0, idx);
        final version = key.substring(idx + 1);
        out['${questionId}_$version'] = v;
      } else {
        v.putIfAbsent('version', () => 1);
        out[key] = v;
      }
    });
    return out;
  }

  Future<void> readAnswerCache(dynamic testId) async {
    final dir = _courseDir();
    await dir.create(recursive: true);
    final all = <String, dynamic>{};
    for (final ent in dir.listSync()) {
      if (ent is! File) continue;
      final name = ent.uri.pathSegments.isEmpty
          ? ''
          : ent.uri.pathSegments.last;
      if (name == 'data.json') continue;
      all.addAll(_readMapFile(ent));
    }
    allAnswerCache = _normalizeCache(all);
    final answerFile = await _ensureFile(_answerFile(testId));
    answerCache = _normalizeCache(_readMapFile(answerFile));
  }

  Future<void> writeAnswerCacheToDisk() async {
    const encoder = JsonEncoder.withIndent('    ');
    final answerFile = await _ensureFile(_answerFile(examTestId));
    await answerFile.writeAsString(encoder.convert(answerCache));
    final allFile = await _ensureFile(_allAnswerFile());
    await allFile.writeAsString(encoder.convert(allAnswerCache));
  }

  Map<String, dynamic>? getAnswer(dynamic questionId, int version) {
    final key = version == 1 ? '$questionId' : '${questionId}_$version';
    final v = allAnswerCache[key];
    return v is Map ? Map<String, dynamic>.from(v) : null;
  }

  Future<void> setAnswer(
      dynamic questionId, int version, Map<String, dynamic> answerData) async {
    final key = version == 1 ? '$questionId' : '${questionId}_$version';
    final entry = <String, dynamic>{
      'version': version,
      'question': answerData['question'] ?? '',
      'answer': answerData['answer'] ?? '',
      'answer_content': answerData['answer_content'] ?? '',
      'questionDict': answerData['questionDict'] ?? {},
    };
    answerCache[key] = entry;
    allAnswerCache[key] = Map<String, dynamic>.from(entry);
    await writeAnswerCacheToDisk();
  }

  //  ------------------------- exam api -------------------------

  Future<bool> openExam({int triedTimes = 0}) async {
    const url =
        'https://studentexamtest.zhihuishu.com/gateway/t/v1/exam/user/openExam';
    final data = <String, dynamic>{
      'examTestId': examTestId,
      'examPaperId': examPaperId,
      'courseId': courseId,
    };
    try {
      await fucker.zhidaoAiExamQuery(url, data,
          okCode: 0, key: kZhsExamKey, method: 'POST');
    } catch (e) {
      if (triedTimes < 3) {
        _log('openExam 失败，重试第 ${triedTimes + 1} 次');
        return openExam(triedTimes: triedTimes + 1);
      }
      rethrow;
    }
    unawaited(_updateExamCostTime(10));
    return true;
  }

  Future<void> _updateExamCostTime(int heartbeatSeconds) async {
    const url =
        'https://studentexamtest.zhihuishu.com/gateway/t/v1/exam/user/updateUserUsedTime';
    final data = <String, dynamic>{
      'examTestId': examTestId,
      'examPaperId': examPaperId,
      'heartbeatTime': heartbeatSeconds,
    };
    while (!examStopped && !fucker.isCancelled) {
      try {
        await fucker.zhidaoAiExamQuery(url, data,
            okCode: 0, key: kZhsExamKey, method: 'POST');
      } catch (_) {
        // 心跳失败不阻断考试
      } finally {
        timeUpdateIndex += 1;
        if (timeUpdateIndex % 10 == 0) {
          _log('考试 $examTestId 用时 ${timeUpdateIndex * heartbeatSeconds}s');
        }
      }
      await Future.delayed(Duration(seconds: heartbeatSeconds));
    }
  }

  Future<List<dynamic>> getSheetContent({int triedTimes = 0}) async {
    if (sheetContent != null) return sheetContent!;
    const url =
        'https://studentexamtest.zhihuishu.com/gateway/t/v1/exam/user/getExamSheetInfo';
    final data = <String, dynamic>{
      'examTestId': examTestId,
      'examPaperId': examPaperId,
    };
    try {
      final ret = await fucker.zhidaoAiExamQuery(url, data,
          okCode: 0, key: kZhsExamKey, method: 'GET');
      final vos = dig(ret, ['data', 'partSheetVos', 0, 'questionSheetVos']);
      sheetContent = vos is List ? vos : <dynamic>[];
      return sheetContent!;
    } catch (e) {
      if (triedTimes < 3) {
        _log('getSheetContent 失败，重试第 ${triedTimes + 1} 次');
        return getSheetContent(triedTimes: triedTimes + 1);
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> getQuestionContent(
      dynamic questionId, int version,
      {int triedTimes = 0}) async {
    const url =
        'https://studentexamtest.zhihuishu.com/gateway/t/v1/question/getExamQuestionInfo';
    final data = <String, dynamic>{
      'examTestId': examTestId,
      'examPaperId': examPaperId,
      'questionId': questionId,
      'version': version,
    };
    try {
      final ret = await fucker.zhidaoAiExamQuery(url, data,
          okCode: 0, key: kZhsExamKey, method: 'GET');
      final d = ret['data'];
      return d is Map ? Map<String, dynamic>.from(d) : null;
    } catch (e) {
      if (triedTimes < 3) {
        _log('getQuestionContent 失败，重试第 ${triedTimes + 1} 次');
        return getQuestionContent(questionId, version, triedTimes: triedTimes + 1);
      }
      _log('getQuestionContent 重试 3 次仍失败');
      return null;
    }
  }

  Future<bool> saveAnswer(dynamic questionId, List<dynamic> answers) async {
    if (answers.isEmpty) return false;
    const url =
        'https://studentexamtest.zhihuishu.com/gateway/t/v1/answer/saveAnswer';
    final data = <String, dynamic>{
      'recruitId': courseId,
      'examTestId': examTestId,
      'examPaperId': examPaperId,
      'questionId': questionId,
      'dataVos': null,
      'answer': answers.map((e) => '$e').join('#@#'),
    };
    try {
      await fucker.zhidaoAiExamQuery(url, data,
          okCode: 0, key: kZhsExamKey, method: 'POST');
    } catch (e) {
      _log('saveAnswer 失败：$e');
      return false;
    }
    return true;
  }

  Future<bool> submitExam({int triedTimes = 0}) async {
    const url =
        'https://studentexamtest.zhihuishu.com/gateway/t/v1/exam/user/submit';
    final data = <String, dynamic>{
      'examTestId': examTestId,
      'courseId': courseId,
      'courseType': 8,
      'examPaperId': examPaperId,
      'aiKnlowledgeId': knowledgeId,
    };
    try {
      await fucker.zhidaoAiExamQuery(url, data,
          okCode: 0, key: kZhsExamKey, method: 'POST');
      return true;
    } catch (e) {
      _log('submitExam 失败：$e');
      if (triedTimes < 3) {
        _log('submitExam 重试第 ${triedTimes + 1} 次');
        return submitExam(triedTimes: triedTimes + 1);
      }
      rethrow;
    } finally {
      examStopped = true;
    }
  }

  //  ------------------------- answering -------------------------

  List<dynamic> _randomAnswers(List<Map<String, dynamic>> choices, int n) {
    final pool = List<Map<String, dynamic>>.from(choices);
    pool.shuffle();
    return pool.take(min(n, pool.length)).map((e) => e['id']).toList();
  }

  Future<(List<dynamic>?, String)> getQuestionAnswer(
      Map<String, dynamic> questionDict) async {
    final questionId = questionDict['id'];
    final questionType = questionDict['questionType'];
    final version = questionDict['version'] ?? 1;

    final cached = getAnswer(questionId, version);
    if (cached != null) {
      final ansStr = '${cached['answer'] ?? ''}';
      final list = ansStr.isEmpty ? <dynamic>[] : ansStr.split('#@#');
      await _sleep(3000 + Random().nextInt(2001));
      return (list, 'cached');
    }

    final questionContent = '${questionDict['content'] ?? ''}';
    final choices = <Map<String, dynamic>>[];
    for (final o in asList(questionDict['optionVos'])) {
      if (o is Map && o.containsKey('id') && o.containsKey('content')) {
        choices.add({'id': o['id'], 'content': o['content']});
      }
    }
    if (choices.length < 2) {
      if (choices.isEmpty) return (null, 'no options');
      final answer = [choices.first['id']];
      await _sleep(3000 + Random().nextInt(2001));
      return (answer, 'direct');
    }

    try {
      final ai = op;
      if (ai == null) throw Exception('AI disabled');
      String prompt;
      if (questionType == 1) {
        prompt = ai.singleChoiceTemplate(
            questionContent, choices, referenceMaterials);
      } else if (questionType == 2) {
        prompt = ai.multipleChoiceTemplate(
            questionContent, choices, referenceMaterials);
      } else if (questionType == 14) {
        prompt = ai.judgementTemplate(
            questionContent, choices, referenceMaterials);
      } else {
        throw Exception('Unsupported question type: $questionType');
      }
      final answer = await ai.generateAnswer(prompt);
      return (answer, 'AI generated');
    } catch (_) {
      List<dynamic> answer;
      if (questionType == 2) {
        answer = _randomAnswers(choices, 2);
      } else {
        answer = _randomAnswers(choices, 1);
      }
      await _sleep(3000 + Random().nextInt(2001));
      return (answer, 'random');
    }
  }

  Future<(bool, int, int)> startFuck(
      List<Map<String, dynamic>> ppts) async {
    referenceMaterials = ppts;
    await readAnswerCache(examTestId);
    await openExam();
    final sheet = await getSheetContent();
    var index = 0;
    final total = sheet.length;
    for (final rawQ in sheet) {
      if (rawQ is! Map) continue;
      final qd = Map<String, dynamic>.from(rawQ);
      final questionId = qd['questionId'];
      final version = qd['version'] ?? 1;
      final questionContentDict = await getQuestionContent(questionId, version);
      if (questionContentDict == null) {
        _log('获取题目 $questionId 内容失败');
        continue;
      }
      questionContentDict['version'] = version;
      final (answer, note) = await getQuestionAnswer(questionContentDict);
      if (answer == null) {
        _log('生成题目 $questionId 答案失败');
        continue;
      }
      await saveAnswer(questionId, answer);
      index += 1;
      onProgress?.call('答题中 ($note)', total <= 0 ? 1.0 : index / total);
    }

    await submitExam();

    var correct = 0;
    final totalQuestions = sheet.length;
    for (final rawQ in sheet) {
      if (rawQ is! Map) continue;
      final qd = Map<String, dynamic>.from(rawQ);
      final questionId = qd['questionId'];
      final version = qd['version'] ?? 1;
      final questionContentDict = await getQuestionContent(questionId, version);
      if (questionContentDict == null) {
        _log('获取题目 $questionId 内容失败');
        continue;
      }
      final result = questionContentDict['userAnswerVo'];
      if (result is! List || result.isEmpty || result[0] is! Map) {
        _log('题目 $questionId 缺少作答结果');
        continue;
      }
      if (result[0]['isCorrect'] == 1) {
        correct += 1;
      } else {
        _log('题目 $questionId 回答错误');
      }
      final answerOpts = <Map<String, dynamic>>[];
      for (final o in asList(questionContentDict['optionVos'])) {
        if (o is Map && o['isCorrect'] == 1) {
          answerOpts.add({'id': o['id'], 'content': '${o['content'] ?? ''}'});
        }
      }
      final answerStr = answerOpts.map((o) => '${o['id']}').join('#@#');
      final answerContent = answerOpts.map((o) => '${o['content']}').join('\n');
      await setAnswer(questionId, version, {
        'question': questionContentDict['content'] ?? '',
        'answer': answerStr,
        'answer_content': answerContent,
        'questionDict': questionContentDict,
      });
    }
    final success = correct == totalQuestions;
    _log('考试 $examTestId ${success ? '完成' : '未全对'}，得分 $correct/$totalQuestions');
    return (success, correct, totalQuestions);
  }
}
