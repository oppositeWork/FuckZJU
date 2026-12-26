import 'dart:convert';

class CourseSlot {
  final int day;
  final int period;
  final String term; // 全 / 春 / 夏
  final String parity; // 全 / 单 / 双

  const CourseSlot({
    required this.day,
    required this.period,
    required this.term,
    required this.parity,
  });

  static bool termOk(String a, String b) => a == '全' || b == '全' || a == b;

  static bool parityOk(String a, String b) =>
      !(a == '双' && b == '单') && !(a == '单' && b == '双');

  bool conflictsWith(CourseSlot o) =>
      day == o.day &&
      period == o.period &&
      termOk(term, o.term) &&
      parityOk(parity, o.parity);

  static const _dayMap = {
    '一': 1,
    '二': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '日': 7,
    '天': 7,
  };

  static final _segRe = RegExp(r'周([一二三四五六日天])\s*第\s*([0-9,，\s]+)\s*节');
  static final _termPre = RegExp(r'^(春|夏)');
  static final _parityRe = RegExp(r'\{(单周|双周)\}');

  /// 解析 sksj：「周一第1,2节{单周}<br>夏周二第3,4节」。
  static List<CourseSlot> parse(dynamic raw) {
    if (raw == null) return const [];
    final text = raw.toString();
    if (text.trim().isEmpty || text == 'null') return const [];
    final out = <CourseSlot>[];
    for (var seg in text.split(RegExp(r'<br\s*/?>|\n', caseSensitive: false))) {
      seg = seg.trim();
      if (seg.isEmpty) continue;
      var term = '全';
      final tm = _termPre.firstMatch(seg);
      if (tm != null) {
        term = tm.group(1)!;
        seg = seg.substring(tm.end);
      }
      var parity = '全';
      final pm = _parityRe.firstMatch(seg);
      if (pm != null) {
        parity = pm.group(1) == '单周' ? '单' : '双';
        seg = seg.replaceFirst(pm.group(0)!, '');
      }
      final m = _segRe.firstMatch(seg);
      if (m == null) continue;
      final day = _dayMap[m.group(1)];
      if (day == null) continue;
      for (final p in m.group(2)!.trim().split(RegExp(r'[,，\s]+'))) {
        final n = int.tryParse(p);
        if (n != null)
          out.add(CourseSlot(day: day, period: n, term: term, parity: parity));
      }
    }
    return out;
  }
}

double _toDouble(dynamic v, [double fallback = 0]) {
  if (v == null) return fallback;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString().trim()) ?? fallback;
}

String _str(dynamic v) => v == null ? '' : v.toString();

class SelectedCourse {
  final String kcdm;
  final String kcmc;
  final String jsxm;
  final String sksj;
  final String skdd;
  final String xxq;
  final String xkkh;
  final double xf;
  final List<CourseSlot> slots;

  const SelectedCourse({
    required this.kcdm,
    required this.kcmc,
    required this.jsxm,
    required this.sksj,
    required this.skdd,
    required this.xxq,
    required this.xkkh,
    required this.xf,
    required this.slots,
  });

  bool get online => slots.isEmpty;

  factory SelectedCourse.fromKb(Map<String, dynamic> r) {
    final code = _str(r['kcdm']).isNotEmpty ? _str(r['kcdm']) : _str(r['kch']);
    final sksj = _str(r['sksj']);
    return SelectedCourse(
      kcdm: code,
      kcmc: _str(r['kcmc']),
      jsxm: _str(r['jsxm']),
      sksj: sksj,
      skdd: _str(r['skdd']),
      xxq: _str(r['xxq']),
      xkkh: _str(r['xkkh']),
      xf: _toDouble(r['xf']),
      slots: CourseSlot.parse(sksj),
    );
  }

  Map<String, dynamic> toJson() => {
        'kcdm': kcdm,
        'kcmc': kcmc,
        'jsxm': jsxm,
        'sksj': sksj,
        'skdd': skdd,
        'xxq': xxq,
        'xkkh': xkkh,
        'xf': xf,
      };

  factory SelectedCourse.fromJson(Map<String, dynamic> j) {
    final sksj = _str(j['sksj']);
    return SelectedCourse(
      kcdm: _str(j['kcdm']),
      kcmc: _str(j['kcmc']),
      jsxm: _str(j['jsxm']),
      sksj: sksj,
      skdd: _str(j['skdd']),
      xxq: _str(j['xxq']),
      xkkh: _str(j['xkkh']),
      xf: _toDouble(j['xf']),
      slots: CourseSlot.parse(sksj),
    );
  }
}

class TeachingClass {
  final String kcdm;
  final String kcmc;
  final String jsxm;
  final String sksj;
  final String xxq;
  final String rs;
  final String mxdx;
  final String jxfs;
  final String xkkh;
  final String zxs;
  final List<CourseSlot> slots;

  const TeachingClass({
    required this.kcdm,
    required this.kcmc,
    required this.jsxm,
    required this.sksj,
    required this.xxq,
    required this.rs,
    required this.mxdx,
    required this.jxfs,
    required this.xkkh,
    required this.zxs,
    required this.slots,
  });

  bool get online => slots.isEmpty;

  /// 余量：rs 形如 "16/104"、"0/104"、"-32/60"。
  int? get remaining {
    final left = rs.trim().split('/').first;
    return int.tryParse(left.trim());
  }

  bool get overCapacity => (remaining ?? 0) < 0;

  bool get full => remaining == 0;

  bool get restricted =>
      mxdx.trim().isNotEmpty && mxdx.trim() != '--' && mxdx.trim() != '不限';

  factory TeachingClass.fromJxb(
      String kcdm, Map<String, dynamic> c, String fallbackName) {
    final sksj = _str(c['sksj']);
    return TeachingClass(
      kcdm: kcdm,
      kcmc: _str(c['kcmc']).isNotEmpty ? _str(c['kcmc']) : fallbackName,
      jsxm: _str(c['jsxm']),
      sksj: sksj,
      xxq: _str(c['xxq']).isNotEmpty ? _str(c['xxq']) : _str(c['t_xxq']),
      rs: _str(c['rs']),
      mxdx: _str(c['mxdx']),
      jxfs: _str(c['jxfs']),
      xkkh: _str(c['xkkh']).isNotEmpty ? _str(c['xkkh']) : _str(c['jxhk']),
      zxs: _str(c['zxs']),
      slots: CourseSlot.parse(sksj),
    );
  }

  Map<String, dynamic> toJson() => {
        'kcdm': kcdm,
        'kcmc': kcmc,
        'jsxm': jsxm,
        'sksj': sksj,
        'xxq': xxq,
        'rs': rs,
        'mxdx': mxdx,
        'jxfs': jxfs,
        'xkkh': xkkh,
        'zxs': zxs,
      };

  factory TeachingClass.fromJson(Map<String, dynamic> j) {
    final sksj = _str(j['sksj']);
    return TeachingClass(
      kcdm: _str(j['kcdm']),
      kcmc: _str(j['kcmc']),
      jsxm: _str(j['jsxm']),
      sksj: sksj,
      xxq: _str(j['xxq']),
      rs: _str(j['rs']),
      mxdx: _str(j['mxdx']),
      jxfs: _str(j['jxfs']),
      xkkh: _str(j['xkkh']),
      zxs: _str(j['zxs']),
      slots: CourseSlot.parse(sksj),
    );
  }
}

class CourseInfo {
  final String code;
  final String name;
  final double? credits;
  final String term;
  final String category;
  final bool required;
  final bool selectable;
  final String notes;
  final String xkkhTemplate;
  final String enrollDl;

  const CourseInfo({
    required this.code,
    required this.name,
    this.credits,
    this.term = '',
    this.category = '',
    this.required = false,
    this.selectable = true,
    this.notes = '',
    this.xkkhTemplate = '',
    this.enrollDl = '',
  });

  factory CourseInfo.fromJson(Map<String, dynamic> j) {
    final code = _str(j['code'] ?? j['kcdm'] ?? j['kch'] ?? j['courseCode'])
        .trim()
        .toUpperCase();
    final name = _str(
      j['name'] ?? j['kcmc'] ?? j['courseName'] ?? j['title'],
    ).trim();
    final rawCredits = j['credits'] ?? j['credit'] ?? j['xf'];
    final rawRequired = j['required'];
    final required = rawRequired == true ||
        rawRequired == 1 ||
        _str(rawRequired).trim().toLowerCase() == 'true' ||
        _str(rawRequired).trim() == '必修';
    final rawSelectable = j['selectable'];
    final selectable = rawSelectable == null ||
        !(rawSelectable == false ||
            rawSelectable == 0 ||
            _str(rawSelectable).trim().toLowerCase() == 'false' ||
            _str(rawSelectable).trim() == '0' ||
            _str(rawSelectable).trim() == '否');
    return CourseInfo(
      code: code,
      name: name.isNotEmpty ? name : code,
      credits: rawCredits == null || _str(rawCredits).trim().isEmpty
          ? null
          : _toDouble(rawCredits),
      term: _str(j['term'] ?? j['semester'] ?? j['xq']).trim(),
      category: _str(j['category'] ?? j['type']).trim(),
      required: required,
      selectable: selectable,
      notes: _str(j['notes'] ?? j['note'] ?? j['remark']).trim(),
      xkkhTemplate:
          _str(j['xkkhTemplate'] ?? j['templateXkkh'] ?? j['xkkh']).trim(),
      enrollDl: _str(j['enrollDl'] ?? j['dl']).trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        'code': code,
        'name': name,
        if (credits != null) 'credits': credits,
        if (term.isNotEmpty) 'term': term,
        if (category.isNotEmpty) 'category': category,
        if (required) 'required': true,
        if (!selectable) 'selectable': false,
        if (notes.isNotEmpty) 'notes': notes,
        if (xkkhTemplate.isNotEmpty) 'xkkhTemplate': xkkhTemplate,
        if (enrollDl.isNotEmpty) 'enrollDl': enrollDl,
      };
}

enum PlanCategory {
  main('main', '主修'),
  minorDegree('minor_degree', '辅修学位'),
  minor('minor', '辅修'),
  microMinor('micro_minor', '微辅修'),
  transfer('transfer', '转专业要求');

  const PlanCategory(this.key, this.label);

  final String key;
  final String label;

  static PlanCategory parse(
    dynamic raw, {
    PlanCategory fallback = PlanCategory.main,
  }) {
    final s = _str(raw).trim().toLowerCase();
    if (s.isEmpty) return fallback;
    switch (s) {
      case 'main':
      case 'major':
      case 'primary':
      case '主修':
      case '主修要求':
      case '主修方案':
        return PlanCategory.main;
      case 'minor_degree':
      case 'minor-degree':
      case 'degree':
      case '辅修学位':
      case '辅修学位要求':
        return PlanCategory.minorDegree;
      case 'minor':
      case '辅修':
      case '辅修专业':
      case '辅修要求':
        return PlanCategory.minor;
      case 'micro_minor':
      case 'micro-minor':
      case 'micro':
      case '微辅修':
      case '微辅修要求':
      case '微专业':
        return PlanCategory.microMinor;
      case 'transfer':
      case 'transfer_requirement':
      case 'transfer-requirement':
      case '转专业':
      case '转专业要求':
        return PlanCategory.transfer;
    }
    if (s.contains('微辅修') || s.contains('micro')) {
      return PlanCategory.microMinor;
    }
    if (s.contains('转专业') || s.contains('transfer')) {
      return PlanCategory.transfer;
    }
    if (s.contains('辅修学位') ||
        s.contains('minor_degree') ||
        s.contains('minor degree') ||
        s.contains('degree')) {
      return PlanCategory.minorDegree;
    }
    if (s.contains('辅修') || s.contains('minor')) return PlanCategory.minor;
    if (s.contains('主修') || s.contains('main') || s.contains('major')) {
      return PlanCategory.main;
    }
    return fallback;
  }
}

enum MainPlanGroup {
  pe('pe', '体育'),
  ideology('ideology', '思政'),
  liberal('liberal', '通识'),
  major('major', '专业');

  const MainPlanGroup(this.key, this.label);

  final String key;
  final String label;

  static MainPlanGroup parse(
    dynamic raw, {
    String id = '',
    String name = '',
    MainPlanGroup fallback = MainPlanGroup.major,
  }) {
    final s = _str(raw).trim().toLowerCase();
    if (s.isNotEmpty) {
      if (s == 'pe' || s.contains('体育') || s.contains('sport')) {
        return MainPlanGroup.pe;
      }
      if (s == 'ideology' || s.contains('思政') || s.contains('marx')) {
        return MainPlanGroup.ideology;
      }
      if (s == 'liberal' || s.contains('通识') || s.contains('general')) {
        return MainPlanGroup.liberal;
      }
      if (s == 'major' || s.contains('专业')) {
        return MainPlanGroup.major;
      }
    }
    final pid = id.trim().toLowerCase();
    if (pid == 'main_pe') return MainPlanGroup.pe;
    if (pid == 'main_ideology') return MainPlanGroup.ideology;
    if (pid == 'main_liberal') return MainPlanGroup.liberal;
    if (pid == 'general') return MainPlanGroup.liberal;
    final n = name.trim();
    if (n == '体育') return MainPlanGroup.pe;
    if (n == '思政') return MainPlanGroup.ideology;
    if (n == '通识' || n.startsWith('通识 /')) return MainPlanGroup.liberal;
    return fallback;
  }
}

class TrainingPlan {
  final String id;
  final String name;
  final PlanCategory category;
  final MainPlanGroup mainGroup;
  final String grade;
  final String major;
  final String badge;
  final String description;
  final List<String> requirements;
  final List<CourseInfo> courses;

  const TrainingPlan({
    required this.id,
    required this.name,
    required this.category,
    this.mainGroup = MainPlanGroup.major,
    this.grade = '',
    this.major = '',
    this.badge = '',
    this.description = '',
    this.requirements = const [],
    this.courses = const [],
  });

  List<CourseInfo> get selectableCourses =>
      courses.where((c) => c.selectable && c.code.isNotEmpty).toList();

  bool get hasSelectableCourses =>
      courses.any((c) => c.selectable && c.code.isNotEmpty);

  factory TrainingPlan.fromJson(
    Map<String, dynamic> j, {
    String fallbackId = '',
  }) {
    final id = _str(j['id'] ?? j['key']).trim();
    final name = _str(j['name'] ?? j['title']).trim();
    final reqRaw = j['requirements'] ?? j['requirement'];
    final reqs = <String>[];
    if (reqRaw is List) {
      for (final e in reqRaw) {
        final s = _str(e).trim();
        if (s.isNotEmpty) reqs.add(s);
      }
    } else if (reqRaw != null) {
      for (final line in _str(reqRaw).split(RegExp(r'\r?\n'))) {
        final s = line.trim();
        if (s.isNotEmpty) reqs.add(s);
      }
    }
    final coursesRaw = j['courses'] ?? j['items'] ?? j['courseList'];
    final courses = <CourseInfo>[];
    if (coursesRaw is List) {
      for (final e in coursesRaw) {
        if (e is Map) {
          final c = CourseInfo.fromJson(Map<String, dynamic>.from(e));
          if (c.code.isNotEmpty || c.name.isNotEmpty) courses.add(c);
        }
      }
    }
    final resolvedId = id.isNotEmpty
        ? id
        : (name.isNotEmpty
            ? name
            : (fallbackId.isNotEmpty ? fallbackId : 'plan'));
    final resolvedName = name.isNotEmpty ? name : resolvedId;
    final category = PlanCategory.parse(
      j['category'] ?? j['type'] ?? j['kind'],
    );
    final mainGroup = category == PlanCategory.main
        ? MainPlanGroup.parse(
            j['group'] ?? j['mainGroup'] ?? j['subCategory'],
            id: resolvedId,
            name: resolvedName,
          )
        : MainPlanGroup.major;
    return TrainingPlan(
      id: resolvedId,
      name: resolvedName,
      category: category,
      mainGroup: mainGroup,
      grade: _str(j['grade'] ?? j['year']).trim(),
      major: _str(j['major'] ?? j['majorName']).trim(),
      badge: _str(j['badge'] ?? j['tag']).trim(),
      description: _str(j['description'] ?? j['desc'] ?? j['summary']).trim(),
      requirements: reqs,
      courses: courses,
    );
  }

  TrainingPlan copyWith({
    String? id,
    PlanCategory? category,
    MainPlanGroup? mainGroup,
    List<CourseInfo>? courses,
  }) =>
      TrainingPlan(
        id: id ?? this.id,
        name: name,
        category: category ?? this.category,
        mainGroup: mainGroup ?? this.mainGroup,
        grade: grade,
        major: major,
        badge: badge,
        description: description,
        requirements: requirements,
        courses: courses ?? this.courses,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category.key,
        if (category == PlanCategory.main) 'group': mainGroup.key,
        if (grade.isNotEmpty) 'grade': grade,
        if (major.isNotEmpty) 'major': major,
        if (badge.isNotEmpty) 'badge': badge,
        if (description.isNotEmpty) 'description': description,
        if (requirements.isNotEmpty) 'requirements': requirements,
        'courses': courses.map((e) => e.toJson()).toList(),
      };
}

class CourseTrack {
  final String id;
  final String name;
  final String badge;
  final String description;
  final List<CourseInfo> courses;

  const CourseTrack({
    required this.id,
    required this.name,
    required this.badge,
    required this.description,
    required this.courses,
  });

  factory CourseTrack.fromJson(Map<String, dynamic> j) => CourseTrack(
        id: _str(j['id']),
        name: _str(j['name']),
        badge: _str(j['badge']),
        description: _str(j['description']),
        courses: ((j['courses'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => CourseInfo.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

String _normCourseName(String raw) => raw
    .trim()
    .replaceAll(RegExp(r'\s+'), '')
    .replaceAll('(', '（')
    .replaceAll(')', '）');

bool _courseMatches({
  required String codeA,
  required String nameA,
  required String codeB,
  required String nameB,
}) {
  final ca = codeA.trim().toUpperCase();
  final cb = codeB.trim().toUpperCase();
  if (ca.isNotEmpty && cb.isNotEmpty && ca == cb) return true;
  final na = _normCourseName(nameA);
  final nb = _normCourseName(nameB);
  return na.isNotEmpty && na == nb;
}

class CoverageCourse {
  final String code;
  final String name;

  const CoverageCourse({this.code = '', this.name = ''});

  String get label => name.trim().isNotEmpty ? name.trim() : code.trim();

  factory CoverageCourse.fromJson(dynamic raw) {
    if (raw is String) return CoverageCourse(name: raw.trim());
    if (raw is! Map) return const CoverageCourse();
    final m = Map<String, dynamic>.from(raw);
    return CoverageCourse(
      code: _str(m['code'] ?? m['target'] ?? m['kcdm']).trim().toUpperCase(),
      name: _str(m['name'] ?? m['kcmc']).trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        if (code.isNotEmpty) 'code': code,
        if (name.isNotEmpty) 'name': name,
      };
}

class CourseCoverageRule {
  final String targetCode;
  final String targetName;
  final List<CoverageCourse> coverers;

  const CourseCoverageRule({
    this.targetCode = '',
    this.targetName = '',
    this.coverers = const [],
  });

  bool matchesTarget(String code, String name) => _courseMatches(
        codeA: targetCode,
        nameA: targetName,
        codeB: code,
        nameB: name,
      );

  bool isCoveredBy(String code, String name) {
    for (final c in coverers) {
      if (_courseMatches(
        codeA: c.code,
        nameA: c.name,
        codeB: code,
        nameB: name,
      )) {
        return true;
      }
    }
    return false;
  }

  List<CoverageCourse> get higherCoverers => coverers
      .where((c) => !_courseMatches(
            codeA: c.code,
            nameA: c.name,
            codeB: targetCode,
            nameB: targetName,
          ))
      .toList();

  factory CourseCoverageRule.fromJson(Map<String, dynamic> j) {
    final target = _str(j['target'] ?? j['targetCode']).trim().toUpperCase();
    final name = _str(j['name'] ?? j['targetName']).trim();
    final coverersRaw = j['coverers'] ?? j['coveredBy'];
    final coverers = <CoverageCourse>[];
    if (coverersRaw is List) {
      for (final e in coverersRaw) {
        final c = CoverageCourse.fromJson(e);
        if (c.code.isNotEmpty || c.name.isNotEmpty) coverers.add(c);
      }
    }
    return CourseCoverageRule(
      targetCode: target,
      targetName: name,
      coverers: coverers,
    );
  }

  Map<String, dynamic> toJson() => {
        if (targetCode.isNotEmpty) 'target': targetCode,
        if (targetName.isNotEmpty) 'name': targetName,
        'coverers': coverers.map((e) => e.toJson()).toList(),
      };
}

class CourseCoverage {
  final String source;
  final String updatedAt;
  final List<CourseCoverageRule> rules;

  const CourseCoverage({
    this.source = '',
    this.updatedAt = '',
    this.rules = const [],
  });

  bool get isEmpty => rules.isEmpty;

  factory CourseCoverage.fromJson(dynamic raw) {
    if (raw is! Map) return const CourseCoverage();
    final j = Map<String, dynamic>.from(raw);
    final rulesRaw = j['rules'] ?? j['relations'];
    final rules = <CourseCoverageRule>[];
    if (rulesRaw is List) {
      for (final e in rulesRaw) {
        if (e is! Map) continue;
        final r = CourseCoverageRule.fromJson(Map<String, dynamic>.from(e));
        if (r.targetCode.isEmpty &&
            r.targetName.isEmpty &&
            r.coverers.isEmpty) {
          continue;
        }
        rules.add(r);
      }
    }
    return CourseCoverage(
      source: _str(j['source']).trim(),
      updatedAt: _str(j['updatedAt']).trim(),
      rules: rules,
    );
  }

  /// 判断 [coverCode]/[coverName] 是否属于覆盖 [target] 的上位/替代课程。
  bool covers({
    required String coverCode,
    required String coverName,
    required String targetCode,
    required String targetName,
  }) {
    for (final rule in rules) {
      if (rule.matchesTarget(targetCode, targetName) &&
          rule.isCoveredBy(coverCode, coverName)) {
        return true;
      }
    }
    return false;
  }

  List<CoverageCourse> coverersOf(String code, String name) {
    final seen = <String>{};
    final out = <CoverageCourse>[];
    for (final rule in rules) {
      if (!rule.matchesTarget(code, name)) continue;
      for (final c in rule.coverers) {
        final key = '${c.code.toUpperCase()}|${_normCourseName(c.name)}';
        if (seen.add(key)) out.add(c);
      }
    }
    return out;
  }

  List<CoverageCourse> higherCoverersOf(String code, String name) =>
      coverersOf(code, name)
          .where((c) => !_courseMatches(
                codeA: c.code,
                nameA: c.name,
                codeB: code,
                nameB: name,
              ))
          .toList();

  Map<String, dynamic> toJson() => {
        if (source.isNotEmpty) 'source': source,
        if (updatedAt.isNotEmpty) 'updatedAt': updatedAt,
        'rules': rules.map((e) => e.toJson()).toList(),
      };
}

class CourseCatalog {
  final String version;
  final String source;
  final String updatedAt;
  final List<TrainingPlan> plans;
  final CourseCoverage coverage;

  const CourseCatalog({
    required this.version,
    required this.source,
    this.updatedAt = '',
    required this.plans,
    this.coverage = const CourseCoverage(),
  });

  factory CourseCatalog.fromJson(Map<String, dynamic> j) {
    final plansRaw = j['plans'];
    final tracksRaw = j['tracks'];
    final categoriesRaw = j['categories'];
    List<TrainingPlan> parsed;
    if (plansRaw is List) {
      parsed = _parsePlans(plansRaw);
    } else if (tracksRaw is List) {
      parsed = _plansFromLegacyTracks(tracksRaw);
    } else if (categoriesRaw is Map) {
      parsed = _plansFromCategories(categoriesRaw);
    } else {
      parsed = const [];
    }
    final source = _str(j['source'] ?? j['name']).trim();
    final version = _str(j['version']).trim();
    final updatedAt =
        _str(j['updatedAt'] ?? j['updated_at'] ?? j['date']).trim();
    var coverage = CourseCoverage.fromJson(j['courseCoverage']);
    if (coverage.isEmpty) coverage = _coverageFromPlans(parsed);
    return CourseCatalog(
      version: version.isNotEmpty
          ? version
          : (updatedAt.isNotEmpty ? updatedAt : '1'),
      source: source.isNotEmpty ? source : '未注明来源',
      updatedAt: updatedAt,
      plans: parsed,
      coverage: coverage,
    );
  }

  static CourseCoverage _coverageFromPlans(List<TrainingPlan> plans) {
    TrainingPlan? plan;
    for (final p in plans) {
      if (p.id == 'transfer_course_coverage') {
        plan = p;
        break;
      }
    }
    if (plan == null) return const CourseCoverage();
    final nameToCodes = <String, List<String>>{};
    for (final c in plan.courses) {
      final n = _normCourseName(c.name);
      if (n.isEmpty) continue;
      nameToCodes.putIfAbsent(n, () => []).add(c.code);
    }
    final rules = <CourseCoverageRule>[];
    for (final c in plan.courses) {
      final coverers = <CoverageCourse>[];
      final idx = c.notes.indexOf('可覆盖/替代：');
      if (idx >= 0) {
        var rest = c.notes.substring(idx + 7);
        final cut = rest.indexOf('；');
        if (cut >= 0) rest = rest.substring(0, cut);
        for (final rawName in rest.split('、')) {
          final name = rawName.trim();
          if (name.isEmpty) continue;
          final codes = nameToCodes[_normCourseName(name)] ?? const <String>[];
          if (codes.isEmpty) {
            coverers.add(CoverageCourse(name: name));
          } else {
            for (final code in codes) {
              coverers.add(CoverageCourse(code: code, name: name));
            }
          }
        }
      }
      final self = CoverageCourse(code: c.code, name: c.name);
      final hasSelf = coverers.any((e) => _courseMatches(
            codeA: e.code,
            nameA: e.name,
            codeB: self.code,
            nameB: self.name,
          ));
      if (!hasSelf) coverers.add(self);
      rules.add(CourseCoverageRule(
        targetCode: c.code,
        targetName: c.name,
        coverers: coverers,
      ));
    }
    return CourseCoverage(
      source: '转专业课程覆盖关系',
      updatedAt: '2026-12-25',
      rules: rules,
    );
  }

  String nameForCode(String code) {
    final key = code.trim().toUpperCase();
    if (key.isEmpty) return '';
    final info = byCode[key];
    if (info != null && info.name.trim().isNotEmpty) return info.name.trim();
    for (final p in plans) {
      for (final c in p.courses) {
        if (c.code.trim().toUpperCase() == key && c.name.trim().isNotEmpty) {
          return c.name.trim();
        }
      }
    }
    for (final r in coverage.rules) {
      if (r.targetCode.trim().toUpperCase() == key &&
          r.targetName.trim().isNotEmpty) {
        return r.targetName.trim();
      }
    }
    return code;
  }

  static CourseCatalog parseText(String raw) {
    final text = raw.replaceFirst('\uFEFF', '').trim();
    if (text.isEmpty) throw const FormatException('培养方案内容为空');
    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException catch (e) {
      throw FormatException('JSON 解析失败：${e.message}');
    }
    final catalog = fromRawJson(decoded);
    if (catalog.plans.isEmpty) {
      throw const FormatException(
        '未找到培养方案：需要 plans / tracks / categories，或带 courses 的单个方案对象',
      );
    }
    return catalog;
  }

  static CourseCatalog fromRawJson(dynamic raw) {
    if (raw is String) return parseText(raw);
    if (raw is List) {
      return CourseCatalog.fromJson({'plans': raw});
    }
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      final hasShape = map['plans'] is List ||
          map['tracks'] is List ||
          map['categories'] is Map ||
          map['courses'] is List ||
          map['items'] is List ||
          map['courseList'] is List;
      if (!hasShape) {
        if (map['data'] != null) return fromRawJson(map['data']);
        throw const FormatException(
          '未找到 plans / tracks / categories / courses 字段',
        );
      }
      final hasTopPlans = map['plans'] is List ||
          map['tracks'] is List ||
          map['categories'] is Map;
      if (!hasTopPlans) {
        final single = Map<String, dynamic>.from(map);
        if (single['courses'] == null) {
          single['courses'] = single['items'] ?? single['courseList'];
        }
        return CourseCatalog.fromJson({
          'version': map['version'] ?? '外部导入',
          'source': map['source'] ?? '外部导入',
          'updatedAt': map['updatedAt'] ?? map['updated_at'] ?? '',
          'plans': [single],
        });
      }
      return CourseCatalog.fromJson(map);
    }
    throw const FormatException('JSON 顶层需为对象或数组');
  }

  static List<TrainingPlan> _parsePlans(List raw) {
    final out = <TrainingPlan>[];
    final seen = <String>{};
    var index = 0;
    for (final e in raw) {
      index++;
      if (e is! Map) continue;
      final p = TrainingPlan.fromJson(
        Map<String, dynamic>.from(e),
        fallbackId: 'plan_$index',
      );
      var id = p.id;
      var n = 2;
      while (!seen.add(id)) {
        id = '${p.id}_$n';
        n++;
      }
      out.add(id == p.id ? p : p.copyWith(id: id));
    }
    return out;
  }

  static List<TrainingPlan> _plansFromLegacyTracks(List raw) {
    final out = <TrainingPlan>[];
    for (final e in raw) {
      if (e is! Map) continue;
      final j = Map<String, dynamic>.from(e);
      final trackId = _str(j['id'] ?? j['key']).trim();
      final trackName = _str(j['name'] ?? j['title']).trim();
      final trackBadge = _str(j['badge'] ?? j['tag']).trim();
      final desc = _str(j['description'] ?? j['desc']).trim();
      final coursesRaw = j['courses'] ?? j['items'];
      final courses = <CourseInfo>[];
      if (coursesRaw is List) {
        for (final c in coursesRaw) {
          if (c is Map) {
            final ci = CourseInfo.fromJson(Map<String, dynamic>.from(c));
            if (ci.code.isNotEmpty) courses.add(ci);
          }
        }
      }
      if (courses.isEmpty) continue;

      final isMain =
          trackId.isEmpty || trackId == 'xinji' || trackId == 'general';
      if (isMain) {
        out.add(TrainingPlan(
          id: trackId.isEmpty ? 'main_${out.length + 1}' : trackId,
          name: trackName.isEmpty ? '主修方案' : trackName,
          category: PlanCategory.main,
          grade: trackId == 'xinji' ? '2026级' : '',
          badge: trackBadge,
          description: desc,
          courses: courses,
        ));
        continue;
      }

      final micro = <CourseInfo>[];
      final minor = <CourseInfo>[];
      final degree = <CourseInfo>[];
      final other = <CourseInfo>[];
      for (final c in courses) {
        final cat = c.category;
        if (cat.contains('微辅修')) {
          micro.add(c);
        } else if (cat.contains('辅修学位') ||
            (cat.contains('辅修') && cat.contains('学位'))) {
          degree.add(c);
        } else if (cat.contains('辅修专业') ||
            (cat.contains('辅修') && !cat.contains('微'))) {
          minor.add(c);
        } else {
          other.add(c);
        }
      }

      if (micro.isEmpty && minor.isEmpty && degree.isEmpty) {
        out.add(TrainingPlan(
          id: trackId,
          name: trackName.isEmpty ? trackId : trackName,
          category: PlanCategory.main,
          badge: trackBadge,
          description: desc,
          courses: courses,
        ));
        continue;
      }

      List<CourseInfo> merge(List<CourseInfo> a, List<CourseInfo> b) {
        final seen = <String>{};
        final res = <CourseInfo>[];
        for (final c in [...a, ...b]) {
          if (seen.add(c.code)) res.add(c);
        }
        return res;
      }

      final baseName = trackName.isEmpty ? trackId : trackName;
      String planId(String suffix) =>
          trackId.endsWith('_$suffix') ? trackId : '${trackId}_$suffix';

      if (micro.isNotEmpty) {
        out.add(TrainingPlan(
          id: planId('micro'),
          name: baseName.contains('微辅修') ? baseName : '$baseName（微辅修）',
          category: PlanCategory.microMinor,
          major: baseName,
          badge: '微辅修',
          description: desc,
          courses: merge(micro, other),
        ));
      }
      final minorAll = merge(micro, [...minor, ...other]);
      if (minor.isNotEmpty) {
        out.add(TrainingPlan(
          id: planId('minor'),
          name: baseName.contains('辅修') ? baseName : '$baseName（辅修）',
          category: PlanCategory.minor,
          major: baseName,
          badge: '辅修',
          description: desc,
          courses: minorAll,
        ));
      }
      if (degree.isNotEmpty) {
        out.add(TrainingPlan(
          id: planId('degree'),
          name: baseName.contains('辅修学位') ? baseName : '$baseName（辅修学位）',
          category: PlanCategory.minorDegree,
          major: baseName,
          badge: '辅修学位',
          description: desc,
          courses: merge(minorAll, degree),
        ));
      }
    }
    return out;
  }

  static List<TrainingPlan> _plansFromCategories(Map raw) {
    final out = <TrainingPlan>[];
    var index = 0;
    raw.forEach((key, value) {
      final cat = PlanCategory.parse(key);
      if (value is List) {
        final maps = value.whereType<Map>().toList();
        final looksLikePlans = maps.any((m) =>
            m['courses'] is List ||
            m['requirements'] is List ||
            (!m.containsKey('code') &&
                !m.containsKey('kcdm') &&
                !m.containsKey('kch')));
        if (looksLikePlans) {
          for (final m in maps) {
            index++;
            final mm = Map<String, dynamic>.from(m);
            mm.putIfAbsent('category', () => key.toString());
            final p =
                TrainingPlan.fromJson(mm, fallbackId: '${cat.key}_$index');
            out.add(p.category == cat ? p : p.copyWith(category: cat));
          }
        } else {
          final courses = <CourseInfo>[];
          for (final m in maps) {
            final c = CourseInfo.fromJson(Map<String, dynamic>.from(m));
            if (c.code.isNotEmpty) courses.add(c);
          }
          if (courses.isNotEmpty) {
            index++;
            out.add(TrainingPlan(
              id: '${cat.key}_$index',
              name: cat.label,
              category: cat,
              badge: cat.label,
              courses: courses,
            ));
          }
        }
      } else if (value is Map) {
        index++;
        final mm = Map<String, dynamic>.from(value);
        mm.putIfAbsent('category', () => key.toString());
        final p = TrainingPlan.fromJson(mm, fallbackId: '${cat.key}_$index');
        out.add(p.category == cat ? p : p.copyWith(category: cat));
      }
    });
    return out;
  }

  List<TrainingPlan> plansOf(PlanCategory category) =>
      plans.where((p) => p.category == category).toList();

  /// 用教务系统本学期体育课程列表更新主修「体育」子方案。
  CourseCatalog withPeCourses(List<CourseInfo> dynamicPe) {
    if (dynamicPe.isEmpty) return this;
    var changed = false;
    final next = <TrainingPlan>[];
    for (final p in plans) {
      if (p.category == PlanCategory.main && p.mainGroup == MainPlanGroup.pe) {
        changed = true;
        final oldByCode = {
          for (final c in p.courses)
            if (c.code.isNotEmpty) c.code: c,
        };
        final merged = dynamicPe.map((c) {
          final old = oldByCode[c.code];
          if (old == null) return c;
          return CourseInfo(
            code: c.code,
            name: c.name.isNotEmpty ? c.name : old.name,
            credits: old.credits ?? c.credits,
            term: c.term.isNotEmpty ? c.term : old.term,
            category: old.category.isNotEmpty ? old.category : c.category,
            required: old.required || c.required,
            selectable: c.selectable,
            notes: old.notes.isNotEmpty ? old.notes : c.notes,
            xkkhTemplate:
                c.xkkhTemplate.isNotEmpty ? c.xkkhTemplate : old.xkkhTemplate,
            enrollDl: c.enrollDl.isNotEmpty ? c.enrollDl : old.enrollDl,
          );
        }).toList();
        next.add(p.copyWith(courses: merged));
      } else {
        next.add(p);
      }
    }
    if (!changed) return this;
    return CourseCatalog(
      version: version,
      source: source,
      updatedAt: updatedAt,
      plans: next,
      coverage: coverage,
    );
  }

  Map<String, CourseInfo> get byCode {
    final map = <String, CourseInfo>{};
    for (final p in plans) {
      for (final c in p.courses) {
        if (!c.selectable || c.code.isEmpty) continue;
        map.putIfAbsent(c.code, () => c);
      }
    }
    return map;
  }

  List<CourseTrack> get tracks => [
        for (final p in plans)
          CourseTrack(
            id: p.id,
            name: p.name,
            badge: p.badge.isNotEmpty ? p.badge : p.category.label,
            description: p.description,
            courses: p.courses,
          ),
      ];

  List<String> codesForTracks(Set<String> trackIds) {
    final set = <String>{};
    for (final p in plans) {
      if (trackIds.contains(p.id)) {
        for (final c in p.courses) {
          if (c.selectable && c.code.isNotEmpty) set.add(c.code);
        }
      }
    }
    return set.toList()..sort();
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'source': source,
        if (updatedAt.isNotEmpty) 'updatedAt': updatedAt,
        if (!coverage.isEmpty) 'courseCoverage': coverage.toJson(),
        'plans': plans.map((e) => e.toJson()).toList(),
      };
}

class TeacherComment {
  final int likes;
  final String date;
  final String text;

  const TeacherComment(
      {required this.likes, required this.date, required this.text});

  factory TeacherComment.fromJson(Map<String, dynamic> j) => TeacherComment(
        likes: (j['likes'] is num)
            ? (j['likes'] as num).toInt()
            : int.tryParse('${j['likes']}') ?? 0,
        date: _str(j['date']),
        text: _str(j['text']),
      );
}

class TeacherReview {
  final String tid;
  final String name;
  final String dept;
  final double rating;
  final int rateCount;
  final double? rollCall;
  final int commentCount;
  final String courses;
  final String summary;
  final List<String> highlights;
  final List<String> warnings;
  final List<TeacherComment> comments;
  final String source;

  const TeacherReview({
    required this.tid,
    required this.name,
    required this.dept,
    required this.rating,
    required this.rateCount,
    required this.rollCall,
    required this.commentCount,
    required this.courses,
    required this.summary,
    required this.highlights,
    required this.warnings,
    required this.comments,
    this.source = '',
  });

  factory TeacherReview.fromJson(Map<String, dynamic> j) => TeacherReview(
        tid: _str(j['tid']),
        name: _str(j['name']),
        dept: _str(j['dept']),
        rating: _toDouble(j['rating']),
        rateCount:
            (j['rateCount'] is num) ? (j['rateCount'] as num).toInt() : 0,
        rollCall: j['rollCall'] == null ? null : _toDouble(j['rollCall']),
        commentCount:
            (j['commentCount'] is num) ? (j['commentCount'] as num).toInt() : 0,
        courses: _str(j['courses']),
        summary: _str(j['summary']),
        highlights: ((j['highlights'] as List?) ?? const []).map(_str).toList(),
        warnings: ((j['warnings'] as List?) ?? const []).map(_str).toList(),
        comments: ((j['comments'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => TeacherComment.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        source: _str(j['source']),
      );

  String get ratingText => rating.toStringAsFixed(2);
  String get rollCallText =>
      rollCall == null ? '—' : '${rollCall!.toStringAsFixed(1)}%';
}

class TeacherReviewBook {
  final String source;
  final List<TeacherReview> teachers;

  const TeacherReviewBook({required this.source, required this.teachers});

  factory TeacherReviewBook.fromJson(Map<String, dynamic> j) =>
      TeacherReviewBook(
        source: _str(j['source']),
        teachers: ((j['teachers'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => TeacherReview.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );

  List<TeacherReview> search(String q) {
    final key = q.trim();
    if (key.isEmpty) return teachers;
    return teachers
        .where((t) =>
            t.name.contains(key) ||
            t.dept.contains(key) ||
            t.courses.contains(key))
        .toList();
  }

  static List<String> splitTeacherNames(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[\(（][^\)）]*[\)）]'), ' ').trim();
    if (cleaned.isEmpty) return const [];
    final names = <String>[];
    for (final part in cleaned.split(RegExp(r'[,，、/;；\s]+'))) {
      final name = part.trim();
      if (name.isNotEmpty && !names.contains(name)) names.add(name);
    }
    return names;
  }

  TeacherReview? findByName(String raw) {
    final key = raw.trim();
    if (key.isEmpty) return null;
    for (final t in teachers) {
      if (t.name == key) return t;
    }
    for (final t in teachers) {
      if (key.contains(t.name)) return t;
    }
    return null;
  }
}

class TeacherReviewSite {
  const TeacherReviewSite({
    this.id = '',
    required this.name,
    required this.baseUrl,
    required this.note,
    this.kind = '',
    this.searchPath,
    this.teacherPath,
    this.searchApi,
    this.teacherPage,
    this.commentsApi,
    this.scriptId,
  });

  final String id;
  final String name;
  final String baseUrl;
  final String note;
  final String kind;
  final String? searchPath;
  final String? teacherPath;
  final String? searchApi;
  final String? teacherPage;
  final String? commentsApi;
  final String? scriptId;

  factory TeacherReviewSite.fromJson(Map<String, dynamic> j) {
    final name = _str(j['name']).trim();
    final baseUrl = _str(j['baseUrl']).trim();
    if (name.isEmpty || baseUrl.isEmpty) {
      throw const FormatException('查老师站点缺少 name 或 baseUrl');
    }
    String? opt(dynamic v) {
      final s = _str(v).trim();
      return s.isEmpty ? null : s;
    }

    return TeacherReviewSite(
      id: _str(j['id']).trim(),
      name: name,
      baseUrl: baseUrl,
      note: _str(j['note']).trim(),
      kind: _str(j['kind']).trim(),
      searchPath: opt(j['searchPath']),
      teacherPath: opt(j['teacherPath']),
      searchApi: opt(j['searchApi']),
      teacherPage: opt(j['teacherPage']),
      commentsApi: opt(j['commentsApi']),
      scriptId: opt(j['scriptId']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'baseUrl': baseUrl,
        'note': note,
        'kind': kind,
        'searchPath': searchPath,
        'teacherPath': teacherPath,
        'searchApi': searchApi,
        'teacherPage': teacherPage,
        'commentsApi': commentsApi,
        'scriptId': scriptId,
      };

  Uri uri({String? query, String? teacherId}) {
    final base = Uri.parse(baseUrl);
    final id = teacherId?.trim() ?? '';
    if (id.isNotEmpty && teacherPath != null) {
      return base.resolve(
        teacherPath!.replaceAll('{id}', Uri.encodeComponent(id)),
      );
    }
    final q = query?.trim() ?? '';
    if (q.isNotEmpty && searchPath != null) {
      return base.resolve('$searchPath?q=${Uri.encodeQueryComponent(q)}');
    }
    return base;
  }

  String actionLabel({String? query, String? teacherId}) {
    final id = teacherId?.trim() ?? '';
    if (id.isNotEmpty && teacherPath != null) return '直达教师主页';
    final q = query?.trim() ?? '';
    if (q.isNotEmpty && searchPath != null) return '搜索“$q”';
    if (q.isNotEmpty) return '进入后搜索“$q”';
    return '打开网站';
  }
}

class TeacherReviewScript {
  const TeacherReviewScript({
    required this.id,
    this.siteId = '',
    required this.filename,
    this.language = 'python',
    this.description = '',
    this.usage = '',
    required this.source,
  });

  final String id;
  final String siteId;
  final String filename;
  final String language;
  final String description;
  final String usage;
  final String source;

  factory TeacherReviewScript.fromJson(Map<String, dynamic> j) {
    final filename = _str(j['filename']).trim();
    final source = _str(j['source']);
    if (filename.isEmpty || source.trim().isEmpty) {
      throw const FormatException('查老师拉取脚本缺少 filename 或 source');
    }
    return TeacherReviewScript(
      id: _str(j['id']).trim().isEmpty
          ? filename.replaceAll(RegExp(r'\.py$'), '')
          : _str(j['id']).trim(),
      siteId: _str(j['siteId']).trim(),
      filename: filename,
      language: _str(j['language']).trim().isEmpty
          ? 'python'
          : _str(j['language']).trim(),
      description: _str(j['description']).trim(),
      usage: _str(j['usage']).trim(),
      source: source,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'siteId': siteId,
        'filename': filename,
        'language': language,
        'description': description,
        'usage': usage,
        'source': source,
      };
}

class TeacherReviewSiteConfig {
  const TeacherReviewSiteConfig({
    this.version = '',
    this.source = '',
    this.updatedAt = '',
    required this.sites,
    this.scripts = const [],
  });

  final String version;
  final String source;
  final String updatedAt;
  final List<TeacherReviewSite> sites;
  final List<TeacherReviewScript> scripts;

  factory TeacherReviewSiteConfig.fromRawJson(dynamic raw) {
    final root = raw is Map ? Map<String, dynamic>.from(raw) : null;
    if (root == null) {
      throw const FormatException('查老师站点配置格式错误：顶层应为对象');
    }
    final sitesRaw = root['sites'];
    if (sitesRaw is! List) {
      throw const FormatException('查老师站点配置缺少 sites 数组');
    }
    final sites = sitesRaw
        .whereType<Map>()
        .map((e) => TeacherReviewSite.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    if (sites.isEmpty) {
      throw const FormatException('查老师站点配置的 sites 为空');
    }
    final scripts = ((root['scripts'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => TeacherReviewScript.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return TeacherReviewSiteConfig(
      version: _str(root['version']).trim(),
      source: _str(root['source']).trim(),
      updatedAt: _str(root['updatedAt']).trim(),
      sites: sites,
      scripts: scripts,
    );
  }

  static TeacherReviewSiteConfig parseText(String raw) {
    final text = raw.replaceFirst('\uFEFF', '').trim();
    if (text.isEmpty) {
      throw const FormatException('查老师站点配置为空');
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } catch (e) {
      throw FormatException('查老师站点配置不是有效 JSON：$e');
    }
    return TeacherReviewSiteConfig.fromRawJson(decoded);
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'source': source,
        'updatedAt': updatedAt,
        'sites': sites.map((e) => e.toJson()).toList(),
        'scripts': scripts.map((e) => e.toJson()).toList(),
      };

  TeacherReviewScript? scriptForSite(TeacherReviewSite site) {
    for (final script in scripts) {
      if (site.scriptId != null &&
          site.scriptId!.isNotEmpty &&
          script.id == site.scriptId) {
        return script;
      }
      if (site.id.isNotEmpty && script.siteId == site.id) {
        return script;
      }
    }
    return null;
  }
}

const List<TeacherReviewSite> teacherReviewSites = [
  TeacherReviewSite(
    id: 'chalaoshi_main',
    name: '查老师主站',
    baseUrl: 'https://chalaoshi.de/',
    note: '官方主站 · 国内部分网络需科学上网',
    kind: 'official',
    searchPath: '/search',
    teacherPath: 't/{id}/',
    scriptId: 'chalaoshi_main',
  ),
  TeacherReviewSite(
    id: 'chalaoshi_mirror',
    name: '查老师离线版',
    baseUrl: 'https://chalaoshi.yangshu233.space/',
    note: '第三方离线镜像 · 数据来自查老师公开数据',
    kind: 'mirror',
    teacherPath: 't/{id}',
    scriptId: 'chalaoshi_mirror',
  ),
  TeacherReviewSite(
    id: 'chalaoshi_arpa1',
    name: '查老师官方备用 1',
    baseUrl: 'https://c.1.2.0.c.f.f.0.7.0.0.6.2.ip6.arpa/',
    note: '官方 arpa 备用域名 · IPv6 访问',
    kind: 'official_backup',
    searchPath: '/search',
    teacherPath: 't/{id}/',
    scriptId: 'chalaoshi_arpa1',
  ),
  TeacherReviewSite(
    id: 'chalaoshi_arpa2',
    name: '查老师官方备用 2',
    baseUrl: 'https://chalaoshi.f.c.9.0.9.1.0.0.0.7.4.0.1.0.0.2.ip6.arpa/',
    note: '官方 arpa 备用域名 · IPv6 访问',
    kind: 'official_backup',
    searchPath: '/search',
    teacherPath: 't/{id}/',
    scriptId: 'chalaoshi_arpa2',
  ),
];

class AnalyzedClass {
  final TeachingClass cls;
  final List<String> blockers;
  final List<String> needDrop;
  final List<String> blockedByFixed;

  /// 已选上位课程中覆盖该候选课程的课程号（命中后归入「覆盖已满足」）。
  final List<String> coveredBy;

  /// 该候选课程可覆盖的已选低位课程号（提示可替代关系）。
  final List<String> coveredSelected;

  const AnalyzedClass({
    required this.cls,
    required this.blockers,
    required this.needDrop,
    required this.blockedByFixed,
    this.coveredBy = const [],
    this.coveredSelected = const [],
  });

  String get kcdm => cls.kcdm;
  bool get isFree => blockers.isEmpty;
  bool get isHopeless => blockers.isNotEmpty && blockedByFixed.isNotEmpty;
  bool get isCovered => coveredBy.isNotEmpty;
}

class SubsetUnlock {
  final List<String> drop;
  final List<String> unlockedCodes;
  final List<String> newlyCodes; // 相对少退 1 门才新增的课

  const SubsetUnlock({
    required this.drop,
    required this.unlockedCodes,
    required this.newlyCodes,
  });
}

class CreditPlan {
  final String kcdm;
  final String jsxm;
  final List<String> drop;
  final double total;

  const CreditPlan({
    required this.kcdm,
    required this.jsxm,
    required this.drop,
    required this.total,
  });
}

class AnalysisResult {
  final DateTime at;
  final double baseCredits;
  final List<String> droppable;
  final List<String> fixed;
  final List<AnalyzedClass> free;
  final Map<int, List<AnalyzedClass>> unlock;
  final List<AnalyzedClass> hopeless;
  final List<String> notOpen;
  final List<String> notQueried;
  final List<AnalyzedClass> covered;
  final Map<String, List<String>> coveredCodes;
  final Map<String, List<String>> contribution;
  final List<SubsetUnlock> subsets;
  final List<CreditPlan> plans;
  final int queriedClassCount;

  const AnalysisResult({
    required this.at,
    required this.baseCredits,
    required this.droppable,
    required this.fixed,
    required this.free,
    required this.unlock,
    required this.hopeless,
    required this.notOpen,
    required this.notQueried,
    this.covered = const [],
    this.coveredCodes = const {},
    required this.contribution,
    required this.subsets,
    required this.plans,
    required this.queriedClassCount,
  });
}

class SelectionJson {
  static String encode(Object o) => jsonEncode(o);
  static dynamic decode(String s) => jsonDecode(s);
}
