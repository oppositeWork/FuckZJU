/// 智慧树模块的配置与数据模型。
class ZhsAiConfig {
  bool enabled;
  bool useZhidaoAi;
  bool useStream;
  String openaiBase;
  String openaiKey;
  String openaiModel;
  bool pptProvideToAi;
  String moonshotBase;
  String moonshotKey;
  bool deleteAfterConvert;

  ZhsAiConfig({
    this.enabled = false,
    this.useZhidaoAi = true,
    this.useStream = true,
    this.openaiBase = 'https://api.openai.com',
    this.openaiKey = '',
    this.openaiModel = '',
    this.pptProvideToAi = true,
    this.moonshotBase = 'https://api.moonshot.cn/v1',
    this.moonshotKey = '',
    this.deleteAfterConvert = true,
  });

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'use_zhidao_ai': useZhidaoAi,
        'use_stream': useStream,
        'openai': {
          'api_base': openaiBase,
          'api_key': openaiKey,
          'model_name': openaiModel,
        },
        'ppt_processing': {
          'provide_to_ai': pptProvideToAi,
          'moonShot': {
            'base_url': moonshotBase,
            'api_key': moonshotKey,
            'delete_after_convert': deleteAfterConvert,
          },
        },
      };

  factory ZhsAiConfig.fromJson(Map? j) {
    if (j == null) return ZhsAiConfig();
    final openai = j['openai'] is Map ? Map<String, dynamic>.from(j['openai'] as Map) : const <String, dynamic>{};
    final ppt = j['ppt_processing'] is Map
        ? Map<String, dynamic>.from(j['ppt_processing'] as Map)
        : const <String, dynamic>{};
    final ms = ppt['moonShot'] is Map
        ? Map<String, dynamic>.from(ppt['moonShot'] as Map)
        : const <String, dynamic>{};
    return ZhsAiConfig(
      enabled: j['enabled'] == true,
      useZhidaoAi: j['use_zhidao_ai'] != false,
      useStream: j['use_stream'] != false,
      openaiBase: '${openai['api_base'] ?? 'https://api.openai.com'}',
      openaiKey: '${openai['api_key'] ?? ''}',
      openaiModel: '${openai['model_name'] ?? ''}',
      pptProvideToAi: ppt['provide_to_ai'] != false,
      moonshotBase: '${ms['base_url'] ?? 'https://api.moonshot.cn/v1'}',
      moonshotKey: '${ms['api_key'] ?? ''}',
      deleteAfterConvert: ms['delete_after_convert'] != false,
    );
  }
}

class ZhsPushConfig {
  bool pushplusEnable;
  String pushplusToken;
  bool barkEnable;
  String barkToken;

  ZhsPushConfig({
    this.pushplusEnable = false,
    this.pushplusToken = '',
    this.barkEnable = false,
    this.barkToken = '',
  });

  Map<String, dynamic> toJson() => {
        'pushplus': {'enable': pushplusEnable, 'token': pushplusToken},
        'bark': {'enable': barkEnable, 'token': barkToken},
      };

  factory ZhsPushConfig.fromJson(Map? j) {
    if (j == null) return ZhsPushConfig();
    final pp = j['pushplus'] is Map ? Map<String, dynamic>.from(j['pushplus'] as Map) : const <String, dynamic>{};
    final bark = j['bark'] is Map ? Map<String, dynamic>.from(j['bark'] as Map) : const <String, dynamic>{};
    return ZhsPushConfig(
      pushplusEnable: pp['enable'] == true,
      pushplusToken: '${pp['token'] ?? ''}',
      barkEnable: bark['enable'] == true,
      barkToken: '${bark['token'] ?? ''}',
    );
  }
}

class ZhsConfig {
  double? speed;
  double endThreshold;
  int limitMinutes;
  ZhsAiConfig ai;
  ZhsPushConfig push;

  ZhsConfig({
    this.speed,
    this.endThreshold = 0.91,
    this.limitMinutes = 0,
    ZhsAiConfig? ai,
    ZhsPushConfig? push,
  })  : ai = ai ?? ZhsAiConfig(),
        push = push ?? ZhsPushConfig();

  Map<String, dynamic> toJson() => {
        'speed': speed,
        'end_threshold': endThreshold,
        'limit_minutes': limitMinutes,
        'ai': ai.toJson(),
        'push': push.toJson(),
      };

  factory ZhsConfig.fromJson(Map? j) {
    if (j == null) return ZhsConfig();
    final s = j['speed'];
    return ZhsConfig(
      speed: s == null ? null : double.tryParse('$s'),
      endThreshold: double.tryParse('${j['end_threshold'] ?? '0.91'}') ?? 0.91,
      limitMinutes: int.tryParse('${j['limit_minutes'] ?? '0'}') ?? 0,
      ai: ZhsAiConfig.fromJson(j['ai'] is Map ? Map<String, dynamic>.from(j['ai'] as Map) : null),
      push: ZhsPushConfig.fromJson(j['push'] is Map ? Map<String, dynamic>.from(j['push'] as Map) : null),
    );
  }
}

class ZhsCourse {
  final String id;
  final String name;
  final String kind; // zhidao | hike
  bool selected;

  ZhsCourse({
    required this.id,
    required this.name,
    required this.kind,
    this.selected = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind,
        'selected': selected,
      };

  factory ZhsCourse.fromJson(Map j) => ZhsCourse(
        id: '${j['id']}',
        name: '${j['name']}',
        kind: '${j['kind'] ?? 'zhidao'}',
        selected: j['selected'] == true,
      );
}

/// AI 课程检测结果（courseId / classId 用于刷 AI 课程）。
class ZhsAiCourse {
  final int courseId;
  final int classId;
  final String name;

  const ZhsAiCourse({
    required this.courseId,
    required this.classId,
    required this.name,
  });

  String get displayLabel => '$name（课程 $courseId / 班级 $classId）';
}

class ZhsAccount {
  String label;
  String username;
  String password;
  bool saveCookies;
  Map<String, String> cookies;
  List<ZhsCourse> courses;
  ZhsConfig config;
  String aiCourseId;
  String aiClassId;
  bool noExam;

  ZhsAccount({
    this.label = '账号',
    this.username = '',
    this.password = '',
    this.saveCookies = true,
    Map<String, String>? cookies,
    List<ZhsCourse>? courses,
    ZhsConfig? config,
    this.aiCourseId = '',
    this.aiClassId = '',
    this.noExam = false,
  })  : cookies = cookies ?? {},
        courses = courses ?? [],
        config = config ?? ZhsConfig();

  Map<String, dynamic> toJson() => {
        'label': label,
        'username': username,
        'password': password,
        'save_cookies': saveCookies,
        'cookies': cookies,
        'courses': courses.map((e) => e.toJson()).toList(),
        'config': config.toJson(),
        'ai_course_id': aiCourseId,
        'ai_class_id': aiClassId,
        'no_exam': noExam,
      };

  factory ZhsAccount.fromJson(Map j) {
    final cookies = <String, String>{};
    if (j['cookies'] is Map) {
      (j['cookies'] as Map).forEach((k, v) => cookies['$k'] = '$v');
    }
    final courses = <ZhsCourse>[];
    if (j['courses'] is List) {
      for (final c in j['courses'] as List) {
        if (c is Map) courses.add(ZhsCourse.fromJson(Map<String, dynamic>.from(c)));
      }
    }
    return ZhsAccount(
      label: '${j['label'] ?? '账号'}',
      username: '${j['username'] ?? ''}',
      password: '${j['password'] ?? ''}',
      saveCookies: j['save_cookies'] != false,
      cookies: cookies,
      courses: courses,
      config: ZhsConfig.fromJson(j['config'] is Map ? Map<String, dynamic>.from(j['config'] as Map) : null),
      aiCourseId: '${j['ai_course_id'] ?? ''}',
      aiClassId: '${j['ai_class_id'] ?? ''}',
      noExam: j['no_exam'] == true,
    );
  }
}
