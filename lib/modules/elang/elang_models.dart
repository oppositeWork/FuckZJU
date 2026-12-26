import 'dart:convert';
import 'dart:typed_data';

int _asInt(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('${v ?? ''}'.trim()) ?? fallback;
}

class ElangSubject {
  final int id;
  final String name;
  final int resourceNum;
  final int readNum;
  final int studyNum;

  const ElangSubject({
    required this.id,
    required this.name,
    this.resourceNum = 0,
    this.readNum = 0,
    this.studyNum = 0,
  });

  factory ElangSubject.fromJson(Map<String, dynamic> j) => ElangSubject(
        id: _asInt(j['id']),
        name: '${j['name'] ?? ''}',
        resourceNum: _asInt(j['resource_num']),
        readNum: _asInt(j['read_num']),
        studyNum: _asInt(j['study_num']),
      );
}

class ElangResource {
  final int id;
  final String name;
  final int subjectId;
  final int status;
  final bool hasJob;
  final String content;

  const ElangResource({
    required this.id,
    required this.name,
    this.subjectId = 0,
    this.status = 0,
    this.hasJob = false,
    this.content = '',
  });

  bool get learned => status == 2;

  factory ElangResource.fromJson(Map<String, dynamic> j) => ElangResource(
        id: _asInt(j['id']),
        name: '${j['name'] ?? ''}',
        subjectId: _asInt(j['subject_id']),
        status: _asInt(j['status']),
        hasJob: _asInt(j['is_has_job']) == 1 || j['is_has_job'] == true,
        content: '${j['content'] ?? ''}',
      );
}

class ElangOption {
  final String label;
  final String title;

  const ElangOption(this.label, this.title);

  factory ElangOption.fromJson(Map<String, dynamic> j) => ElangOption(
        '${j['label'] ?? ''}'.trim(),
        '${j['title'] ?? ''}',
      );
}

List<ElangOption> _parseOptionList(dynamic raw) {
  dynamic decoded = raw;
  if (raw is String) {
    try {
      decoded = raw.trim().isEmpty ? const [] : jsonDecode(raw);
    } catch (_) {
      decoded = const [];
    }
  }
  final options = <ElangOption>[];
  if (decoded is List) {
    for (final item in decoded) {
      if (item is Map) {
        options.add(ElangOption.fromJson(Map<String, dynamic>.from(item)));
      }
    }
  }
  return options;
}

class ElangStdGroup {
  final String title;
  final String label;
  final List<ElangOption> options;

  const ElangStdGroup({
    required this.title,
    this.label = '',
    this.options = const [],
  });

  factory ElangStdGroup.fromJson(Map<String, dynamic> j) => ElangStdGroup(
        title: '${j['title'] ?? ''}',
        label: '${j['label'] ?? ''}',
        options: _parseOptionList(j['options']),
      );
}

class ElangQuestion {
  final int id;
  final int typeId;
  final String title;
  final String optionsAnswer;
  final int resourceId;
  final List<ElangOption> options;

  const ElangQuestion({
    required this.id,
    required this.typeId,
    required this.title,
    required this.optionsAnswer,
    required this.resourceId,
    required this.options,
  });

  bool get isSingle => typeId == 1;
  bool get isMulti => typeId == 4;
  bool get isInputFill => typeId == 2;
  bool get isSelectFill => typeId == 5 || typeId == 7 || typeId == 8;
  bool get isSubjective => typeId == 3 || typeId == 6;
  bool get isSupported =>
      isSingle || isMulti || isInputFill || isSelectFill || isSubjective;

  List<ElangStdGroup> get stdGroups {
    final raw = optionsAnswer.trim();
    if (!raw.startsWith('[')) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map)
            ElangStdGroup.fromJson(Map<String, dynamic>.from(item)),
      ];
    } catch (_) {
      return const [];
    }
  }

  List<ElangOption> selectOptionsFor(int blankIndex) {
    final groups = stdGroups;
    if (blankIndex >= 0 && blankIndex < groups.length) {
      final groupOptions = groups[blankIndex].options;
      if (groupOptions.isNotEmpty) return groupOptions;
    }
    return options;
  }

  factory ElangQuestion.fromJson(Map<String, dynamic> j) {
    final rawAnswer = j['options_answer'];
    final optionsAnswer = rawAnswer is String
        ? rawAnswer
        : (rawAnswer == null ? '' : jsonEncode(rawAnswer));
    return ElangQuestion(
      id: _asInt(j['id']),
      typeId: _asInt(j['type_id']),
      title: '${j['title'] ?? ''}',
      optionsAnswer: optionsAnswer,
      resourceId: _asInt(j['resource_id']),
      options: _parseOptionList(j['options']),
    );
  }
}

class ElangJobData {
  final ElangResource? resource;
  final List<ElangQuestion> questions;

  const ElangJobData({required this.resource, required this.questions});

  String get articleHtml => resource?.content ?? '';
}

class ElangHistory {
  final int id;
  final int rightCount;
  final int totalCount;
  final String createTime;

  const ElangHistory({
    required this.id,
    required this.rightCount,
    required this.totalCount,
    required this.createTime,
  });

  factory ElangHistory.fromJson(Map<String, dynamic> j) => ElangHistory(
        id: _asInt(j['id']),
        rightCount: _asInt(j['right_count']),
        totalCount: _asInt(j['total_count']),
        createTime: '${j['create_time'] ?? ''}',
      );
}

class ElangCaptcha {
  final String imageBase64;
  final Uint8List bytes;

  const ElangCaptcha({required this.imageBase64, required this.bytes});
}

class ElangLoginResult {
  final String token;
  final int sid;
  final Map<String, dynamic> raw;

  const ElangLoginResult({
    required this.token,
    required this.sid,
    required this.raw,
  });
}

class ElangResultItem {
  final int resourceId;
  final String name;
  final bool ok;
  final int rightCount;
  final int totalCount;
  final String logId;
  final String createTime;
  final String? error;

  const ElangResultItem({
    required this.resourceId,
    required this.name,
    required this.ok,
    this.rightCount = 0,
    this.totalCount = 0,
    this.logId = '',
    this.createTime = '',
    this.error,
  });
}
