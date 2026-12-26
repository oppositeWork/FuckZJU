import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:hive/hive.dart';

import 'package:fuckzju/http/zjuServices/exceptions.dart';
import 'package:fuckzju/modules/account/account_service.dart';
import 'package:fuckzju/modules/selection/selection_models.dart';
import 'package:fuckzju/modules/selection/selection_plans_api.dart';
import 'package:fuckzju/modules/selection/selection_solver.dart';
import 'package:fuckzju/modules/selection/teacher_review_online.dart';
import 'package:fuckzju/modules/selection/zdbk_client.dart';

/// 选课助手状态：课表 / 候选教学班 / 冲突求解 / 教师评价。
class SelectionController extends ChangeNotifier {
  SelectionController._();

  static final SelectionController instance = SelectionController._();

  static const String _boxName = 'fzju_selection';
  static const String _stateKey = 'state_v1';
  static const String _catalogKey = 'catalog_v2';
  static const String _catalogMetaKey = 'catalog_meta_v2';
  static const String _reviewConfigKey = 'review_config_v1';
  static const String _reviewConfigMetaKey = 'review_config_meta_v1';
  static const String _serverUrlKey = 'plan_server_url';
  static const String _defaultPlanServerUrl = 'https://fzju.coolopw.xin';

  /// 旧版合并方向 ID → 新版分类方案 ID，用于兼容已持久化的勾选状态。
  static const Map<String, List<String>> _legacyTrackMigration = {
    'cs': ['cs_micro', 'cs_minor', 'cs_degree'],
    'se': ['se_micro', 'se_minor'],
    'isee': ['isee_micro', 'isee_minor'],
    'esee': ['esee_micro', 'esee_minor'],
    'finance': ['finance_micro', 'finance_minor', 'finance_degree'],
    'ai': ['ai_micro'],
    'general': ['main_pe', 'main_ideology', 'main_liberal'],
  };

  Box? _box;
  ZdbkClient? _client;
  bool _initialized = false;

  CourseCatalog? _catalog;
  CourseCatalog? _baseCatalog;
  List<CourseInfo> _peCourses = [];
  String _peSemesterKey = '';
  DateTime? _peFetchedAt;
  TeacherReviewSiteConfig? _reviewConfig;
  TeacherReviewBook? _reviews;
  final Map<String, _OnlineReviewEntry> _onlineReviews = {};
  final Map<String, Future<TeacherReview?>> _onlineReviewFutures = {};
  final Map<String, String> _onlineReviewErrors = {};
  static const Duration _onlineReviewTtl = Duration(minutes: 30);
  static const int _onlineReviewCacheLimit = 80;

  String xnm = '2026-2027';
  String xqm = '2|春';
  String xqmmc = '春';

  List<SelectedCourse> selected = [];
  DateTime? kbFetchedAt;
  Set<String> droppable = {};
  bool _droppableTouched = false;
  double? _baseOverride;

  Set<String> _tracks = {};
  bool _tracksInitialized = false;
  List<String> _extraCodes = [];

  Map<String, List<TeachingClass>> queried = {};
  Map<String, String> candidateErrors = {};

  bool _catalogSyncing = false;
  String _planServerUrl = _defaultPlanServerUrl;
  String _catalogOrigin = '内置';
  DateTime? _catalogFetchedAt;

  bool _reviewConfigSyncing = false;
  String _reviewConfigOrigin = '内置';
  DateTime? _reviewConfigFetchedAt;
  String? _reviewConfigError;

  AnalysisResult? _analysis;

  bool _busy = false;
  String _statusText = '';
  String? _error;
  final List<String> _logs = [];
  String _lastLoginNote = '';

  bool get initialized => _initialized;
  bool get busy => _busy;
  String get statusText => _statusText;
  String? get error => _error;
  List<String> get logs => List.unmodifiable(_logs);
  String get lastLoginNote => _lastLoginNote;
  CourseCatalog? get catalog => _catalog;
  TeacherReviewSiteConfig get reviewConfig =>
      _reviewConfig ??
      const TeacherReviewSiteConfig(
        source: '内置',
        sites: teacherReviewSites,
      );
  List<TeacherReviewSite> get reviewSites => reviewConfig.sites;
  List<TeacherReviewScript> get reviewScripts => reviewConfig.scripts;
  TeacherReviewBook? get reviews => _reviews;
  AnalysisResult? get analysis => _analysis;
  Set<String> get tracks => Set.unmodifiable(_tracks);
  List<String> get extraCodes => List.unmodifiable(_extraCodes);
  bool get droppableTouched => _droppableTouched;
  double? get baseOverride => _baseOverride;
  DateTime? get peFetchedAt => _peFetchedAt;
  int get peCourseCount => _peCourses.length;
  bool get catalogSyncing => _catalogSyncing;
  String get planServerUrl => _planServerUrl;
  String get catalogOrigin => _catalogOrigin;
  DateTime? get catalogFetchedAt => _catalogFetchedAt;
  int get catalogCourseCount => _catalog?.byCode.length ?? 0;
  bool get reviewConfigSyncing => _reviewConfigSyncing;
  String get reviewConfigOrigin => _reviewConfigOrigin;
  DateTime? get reviewConfigFetchedAt => _reviewConfigFetchedAt;
  String? get reviewConfigError => _reviewConfigError;

  /// 候选教学班接口的 xq 参数：1=秋冬，2=春夏。
  int get xqInt => xqm.startsWith('1') ? 1 : 2;

  String get _semesterKey => '$xnm|$xqm';

  CourseCatalog _withPeOverlay(CourseCatalog base) {
    if (_peCourses.isEmpty || _peSemesterKey != _semesterKey) return base;
    return base.withPeCourses(_peCourses);
  }

  String get semesterLabel => '$xnm $xqmmc学期';

  double get computedBaseCredits {
    final byCode = <String, double>{};
    final catalog = _catalog?.byCode ?? const <String, CourseInfo>{};
    for (final c in selected) {
      if (c.kcdm.isEmpty) continue;
      final credit = c.xf > 0 ? c.xf : (catalog[c.kcdm]?.credits ?? 0);
      if (credit > 0) byCode[c.kcdm] = credit;
    }
    var sum = 0.0;
    for (final v in byCode.values) {
      sum += v;
    }
    return double.parse(sum.toStringAsFixed(2));
  }

  double get effectiveBaseCredits => _baseOverride ?? computedBaseCredits;

  Set<String> get selectedCodes => selected.map((e) => e.kcdm).toSet();

  bool isRequiredCourse(String code) =>
      _catalog?.byCode[code]?.required ?? false;

  /// 当前查询范围内的候选课程（按已勾选方向 + 手动添加，排除已选课程）。
  List<CourseInfo> get candidatePool {
    final byCode = _catalog?.byCode ?? const <String, CourseInfo>{};
    final codes = <String>{};
    for (final p in _catalog?.plans ?? const <TrainingPlan>[]) {
      if (_tracks.contains(p.id)) {
        for (final c in p.selectableCourses) {
          codes.add(c.code);
        }
      }
    }
    for (final c in _extraCodes) {
      if (c.isNotEmpty) codes.add(c);
    }
    codes.removeAll(selectedCodes);
    final list = codes
        .map((code) => byCode[code] ?? CourseInfo(code: code, name: code))
        .toList()
      ..sort((a, b) => a.code.compareTo(b.code));
    return list;
  }

  int get queriedCandidateCount =>
      candidatePool.where((c) => queried.containsKey(c.code)).length;

  TeacherReview? reviewForTeacher(String rawName) =>
      _reviews?.findByName(rawName);

  TeacherReview? onlineReviewForTeacher(String rawName) {
    final key = rawName.trim();
    if (key.isEmpty) return null;
    final entry = _onlineReviews[key];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.fetchedAt) > _onlineReviewTtl) {
      _onlineReviews.remove(key);
      return null;
    }
    return entry.review;
  }

  String? onlineReviewErrorFor(String rawName) =>
      _onlineReviewErrors[rawName.trim()];

  bool isOnlineReviewLoading(String rawName) =>
      _onlineReviewFutures.containsKey(rawName.trim());

  Future<TeacherReview?> fetchOnlineTeacherReview(
    String rawName, {
    bool refresh = false,
  }) {
    final key = rawName.trim();
    if (key.isEmpty) return Future.value(null);
    final pending = _onlineReviewFutures[key];
    if (pending != null) return pending;
    if (!refresh) {
      final cached = onlineReviewForTeacher(key);
      if (cached != null) return Future.value(cached);
    } else {
      _onlineReviews.remove(key);
    }
    _onlineReviewErrors.remove(key);
    final future = () async {
      try {
        final review = await TeacherReviewOnlineService.fetchByName(
          key,
          reviewSites,
        );
        _onlineReviews[key] = _OnlineReviewEntry(
          review: review,
          fetchedAt: DateTime.now(),
        );
        _trimOnlineReviews();
        _onlineReviewErrors.remove(key);
        return review;
      } on TeacherReviewOnlineException catch (e) {
        _onlineReviewErrors[key] = e.message;
        return null;
      } catch (e) {
        _onlineReviewErrors[key] = '在线获取评价失败：${shortErrorText(e)}';
        return null;
      } finally {
        _onlineReviewFutures.remove(key);
        notifyListeners();
      }
    }();
    _onlineReviewFutures[key] = future;
    notifyListeners();
    return future;
  }

  void _trimOnlineReviews() {
    if (_onlineReviews.length <= _onlineReviewCacheLimit) return;
    final entries = _onlineReviews.entries.toList()
      ..sort((a, b) => a.value.fetchedAt.compareTo(b.value.fetchedAt));
    final overflow = entries.length - _onlineReviewCacheLimit;
    for (var i = 0; i < overflow; i++) {
      _onlineReviews.remove(entries[i].key);
    }
  }

  Future<void> init() async {
    if (_initialized) return;
    try {
      _box = await Hive.openBox(_boxName);
    } catch (e) {
      _addLog('打开选课本地存储失败：$e');
    }
    _restore();
    await _loadAssets();
    if (_catalog != null) {
      if (!_tracksInitialized) {
        _tracks = _defaultTrackIds(_catalog!);
        _tracksInitialized = true;
      } else {
        _tracks = _reconcileTrackIds(_catalog!, _tracks);
      }
      if (!_droppableTouched && selected.isNotEmpty) {
        _applyDefaultDroppable();
      }
    }
    if (selected.isNotEmpty && queried.isNotEmpty) {
      _analysis = _computeAnalysis();
    }
    _initialized = true;
    notifyListeners();
    if (_catalogOrigin != '外部导入') {
      unawaited(syncCatalog(silent: true));
    }
    unawaited(syncReviewConfig(silent: true));
  }

  Future<void> _loadAssets() async {
    await _loadCatalog();
    await _loadReviewConfig();
    try {
      final raw = await rootBundle.loadString('assets/teacher_reviews.json');
      _reviews =
          TeacherReviewBook.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (e) {
      _addLog('加载教师评价数据失败：$e');
    }
  }

  Future<void> _loadCatalog() async {
    final cached = _box?.get(_catalogKey);
    if (cached is String && cached.trim().isNotEmpty) {
      try {
        final parsed = CourseCatalog.parseText(cached);
        _baseCatalog = parsed;
        _catalog = _withPeOverlay(parsed);
        _catalogOrigin = '本地缓存';
        _catalogFetchedAt = null;
        final metaRaw = _box?.get(_catalogMetaKey);
        if (metaRaw is String && metaRaw.isNotEmpty) {
          final meta = jsonDecode(metaRaw);
          if (meta is Map) {
            final origin = '${meta['origin'] ?? ''}'.trim();
            if (origin.isNotEmpty) _catalogOrigin = origin;
            final fetched = '${meta['fetchedAt'] ?? ''}'.trim();
            if (fetched.isNotEmpty) {
              _catalogFetchedAt = DateTime.tryParse(fetched);
            }
          }
        }
        return;
      } catch (e) {
        _addLog('读取本地培养方案缓存失败：$e');
      }
    }
    await _loadBundledCatalog();
  }

  Future<bool> _loadBundledCatalog() async {
    try {
      final raw = await rootBundle.loadString('assets/selection_courses.json');
      final parsed = CourseCatalog.fromRawJson(jsonDecode(raw));
      if (parsed.plans.isEmpty) {
        _addLog('内置培养方案清单为空');
        return false;
      }
      _baseCatalog = parsed;
      _catalog = _withPeOverlay(parsed);
      _catalogOrigin = '内置';
      _catalogFetchedAt = null;
      return true;
    } catch (e) {
      _addLog('加载内置培养方案失败：$e');
      return false;
    }
  }

  Future<void> _loadReviewConfig() async {
    final cached = _box?.get(_reviewConfigKey);
    if (cached is String && cached.trim().isNotEmpty) {
      try {
        final parsed = TeacherReviewSiteConfig.parseText(cached);
        _reviewConfig = parsed;
        _reviewConfigOrigin = '本地缓存';
        _reviewConfigFetchedAt = null;
        final metaRaw = _box?.get(_reviewConfigMetaKey);
        if (metaRaw is String && metaRaw.isNotEmpty) {
          final meta = jsonDecode(metaRaw);
          if (meta is Map) {
            final origin = '${meta['origin'] ?? ''}'.trim();
            if (origin.isNotEmpty) _reviewConfigOrigin = origin;
            final fetched = '${meta['fetchedAt'] ?? ''}'.trim();
            if (fetched.isNotEmpty) {
              _reviewConfigFetchedAt = DateTime.tryParse(fetched);
            }
          }
        }
        return;
      } catch (e) {
        _addLog('读取本地查老师站点缓存失败：$e');
      }
    }
    await _loadBundledReviewConfig();
  }

  Future<bool> _loadBundledReviewConfig() async {
    try {
      final raw = await rootBundle.loadString(
        'assets/teacher_review_sites.json',
      );
      final parsed = TeacherReviewSiteConfig.parseText(raw);
      _reviewConfig = parsed;
      _reviewConfigOrigin = '内置';
      _reviewConfigFetchedAt = null;
      return true;
    } catch (e) {
      _reviewConfig = const TeacherReviewSiteConfig(
        source: '内置',
        sites: teacherReviewSites,
      );
      _reviewConfigOrigin = '内置';
      _reviewConfigFetchedAt = null;
      _addLog('加载内置查老师站点配置失败，已使用代码内置站点：$e');
      return false;
    }
  }

  Future<void> _persistReviewConfig() async {
    final box = _box;
    final config = _reviewConfig;
    if (box == null || config == null) return;
    try {
      await box.put(_reviewConfigKey, jsonEncode(config.toJson()));
      await box.put(
        _reviewConfigMetaKey,
        jsonEncode({
          'origin': _reviewConfigOrigin,
          'fetchedAt': _reviewConfigFetchedAt?.toIso8601String() ?? '',
          'serverUrl': _planServerUrl,
        }),
      );
    } catch (e) {
      _addLog('保存查老师站点缓存失败：$e');
    }
  }

  Future<bool> syncReviewConfig({bool silent = false}) async {
    if (_reviewConfigSyncing) return false;
    _reviewConfigSyncing = true;
    if (!silent) {
      _reviewConfigError = null;
      _addLog('拉取查老师站点配置：$planServerUrl');
    }
    notifyListeners();
    try {
      final raw = await SelectionPlansApi.fetchReviewConfigRaw(_planServerUrl);
      final parsed = TeacherReviewSiteConfig.parseText(raw);
      _reviewConfig = parsed;
      _reviewConfigOrigin = '服务端';
      _reviewConfigFetchedAt = DateTime.now();
      _reviewConfigError = null;
      notifyListeners();
      await _persistReviewConfig();
      _addLog(
        '查老师站点配置已同步：${parsed.sites.length} 个站点 / '
        '${parsed.scripts.length} 个脚本'
        '（${parsed.version.isEmpty ? '无版本号' : '版本 ${parsed.version}'}）',
      );
      return true;
    } on PlansApiException catch (e) {
      _handleReviewConfigSyncError(e.message, silent);
      return false;
    } catch (e) {
      _handleReviewConfigSyncError(shortErrorText(e), silent);
      return false;
    } finally {
      _reviewConfigSyncing = false;
      notifyListeners();
    }
  }

  void _handleReviewConfigSyncError(String message, bool silent) {
    if (silent) {
      _addLog('自动同步查老师站点配置未完成：$message（继续使用「$_reviewConfigOrigin」配置）');
      return;
    }
    _reviewConfigError = '拉取查老师站点配置失败：$message';
    _addLog(_reviewConfigError!);
  }

  Set<String> _defaultTrackIds(CourseCatalog catalog) => catalog.plans
      .where((p) =>
          p.category == PlanCategory.main &&
          p.hasSelectableCourses &&
          !p.id.startsWith('plan2026_'))
      .map((p) => p.id)
      .toSet();

  Set<String> _reconcileTrackIds(
    CourseCatalog catalog,
    Iterable<String> current,
  ) {
    final valid = catalog.plans.map((p) => p.id).toSet();
    final next = <String>{};
    for (final id in current) {
      if (valid.contains(id)) {
        next.add(id);
        continue;
      }
      final migrated = _legacyTrackMigration[id];
      if (migrated != null) {
        next.addAll(migrated.where(valid.contains));
      }
    }
    return next;
  }

  void _applyCatalog(
    CourseCatalog catalog, {
    required String origin,
    DateTime? fetchedAt,
  }) {
    _baseCatalog = catalog;
    _catalog = _withPeOverlay(catalog);
    _catalogOrigin = origin;
    _catalogFetchedAt = fetchedAt;
    _tracks = _reconcileTrackIds(catalog, _tracks);
    if (!_tracksInitialized) {
      _tracks = _defaultTrackIds(catalog);
      _tracksInitialized = true;
    }
    if (!_droppableTouched && selected.isNotEmpty) {
      _applyDefaultDroppable();
    }
    _recomputeAnalysis();
    notifyListeners();
  }

  Future<void> _persistCatalog() async {
    final box = _box;
    final catalog = _baseCatalog ?? _catalog;
    if (box == null || catalog == null) return;
    try {
      await box.put(_catalogKey, jsonEncode(catalog.toJson()));
      await box.put(
        _catalogMetaKey,
        jsonEncode({
          'origin': _catalogOrigin,
          'fetchedAt': _catalogFetchedAt?.toIso8601String() ?? '',
          'serverUrl': _planServerUrl,
        }),
      );
    } catch (e) {
      _addLog('保存培养方案缓存失败：$e');
    }
  }

  Future<bool> setPlanServerUrl(String raw) async {
    final normalized = SelectionPlansApi.normalizeBaseUrl(raw);
    if (normalized.isEmpty) {
      _error = '培养方案服务地址无效：请输入 http(s):// 地址或 主机:端口';
      notifyListeners();
      return false;
    }
    if (normalized == _planServerUrl) return true;
    _planServerUrl = normalized;
    try {
      await _box?.put(_serverUrlKey, normalized);
    } catch (e) {
      _addLog('保存培养方案服务地址失败：$e');
    }
    _addLog('培养方案服务地址已设为 $normalized');
    notifyListeners();
    return true;
  }

  Future<void> syncCatalog({bool silent = false}) async {
    if (_catalogSyncing) return;
    _catalogSyncing = true;
    if (!silent) {
      _error = null;
      _addLog('拉取培养方案：$planServerUrl');
    }
    notifyListeners();
    try {
      final raw = await SelectionPlansApi.fetchCatalogRaw(_planServerUrl);
      final parsed = CourseCatalog.parseText(raw);
      _applyCatalog(parsed, origin: '服务端', fetchedAt: DateTime.now());
      await _persistCatalog();
      _addLog(
        '培养方案已同步：${parsed.plans.length} 个方案 / ${parsed.byCode.length} 门课程'
        '（${parsed.version.isEmpty ? '无版本号' : '版本 ${parsed.version}'}）',
      );
    } on PlansApiException catch (e) {
      _handleCatalogSyncError(e.message, silent);
    } catch (e) {
      _handleCatalogSyncError(shortErrorText(e), silent);
    } finally {
      _catalogSyncing = false;
      notifyListeners();
    }
  }

  void _handleCatalogSyncError(String message, bool silent) {
    if (silent) {
      _addLog('自动同步培养方案未完成：$message（继续使用「$_catalogOrigin」清单）');
      return;
    }
    _error = '拉取培养方案失败：$message';
    _addLog(_error!);
  }

  Future<bool> importCatalogJson(String raw) async {
    if (_busy) {
      _error = '当前有任务进行中，请稍后再导入培养方案';
      notifyListeners();
      return false;
    }
    final text = raw.trim();
    if (text.isEmpty) {
      _error = '导入失败：内容为空';
      notifyListeners();
      return false;
    }
    try {
      final parsed = CourseCatalog.parseText(text);
      _error = null;
      _applyCatalog(parsed, origin: '外部导入', fetchedAt: DateTime.now());
      await _persistCatalog();
      _addLog(
        '已导入培养方案：${parsed.plans.length} 个方案 / ${parsed.byCode.length} 门课程'
        '（${parsed.source}${parsed.version.isEmpty ? '' : ' · ${parsed.version}'}）',
      );
      return true;
    } catch (e) {
      final msg = e is FormatException ? e.message : shortErrorText(e);
      _error = '导入失败：$msg';
      _addLog(_error!);
      return false;
    }
  }

  Future<void> resetCatalog() async {
    if (_busy) {
      _error = '当前有任务进行中，请稍后再恢复内置培养方案';
      notifyListeners();
      return;
    }
    _error = null;
    final ok = await _loadBundledCatalog();
    if (!ok) {
      _error = '恢复内置培养方案失败';
      notifyListeners();
      return;
    }
    final base = _baseCatalog ?? _catalog!;
    final reconciled = _reconcileTrackIds(base, _tracks);
    _tracks = reconciled.isEmpty ? _defaultTrackIds(base) : reconciled;
    _tracksInitialized = true;
    _applyCatalog(base, origin: '内置', fetchedAt: null);
    try {
      await _box?.delete(_catalogKey);
      await _box?.delete(_catalogMetaKey);
    } catch (e) {
      _addLog('清除培养方案缓存失败：$e');
    }
    _addLog('已恢复内置培养方案：${_catalog!.plans.length} 个方案');
    notifyListeners();
  }

  void _restore() {
    final savedUrl = _box?.get(_serverUrlKey);
    if (savedUrl is String && savedUrl.trim().isNotEmpty) {
      final normalized = SelectionPlansApi.normalizeBaseUrl(savedUrl);
      if (normalized.isNotEmpty) _planServerUrl = normalized;
    }
    final raw = _box?.get(_stateKey);
    if (raw is! String || raw.isEmpty) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      xnm = '${j['xnm'] ?? xnm}';
      xqm = '${j['xqm'] ?? xqm}';
      xqmmc = '${j['xqmmc'] ?? xqmmc}';
      selected = ((j['selected'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => SelectedCourse.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      droppable =
          ((j['droppable'] as List?) ?? const []).map((e) => '$e').toSet();
      _droppableTouched = j['droppableTouched'] == true;
      final bo = j['baseOverride'];
      _baseOverride = bo == null
          ? null
          : (bo is num ? bo.toDouble() : double.tryParse('$bo'));
      _tracks = ((j['tracks'] as List?) ?? const []).map((e) => '$e').toSet();
      _tracksInitialized = j['tracksInitialized'] == true;
      _extraCodes = ((j['extraCodes'] as List?) ?? const [])
          .map((e) => '$e')
          .where((e) => e.isNotEmpty)
          .toList();
      final q = j['queried'];
      if (q is Map) {
        queried = {};
        for (final e in q.entries) {
          final list = (e.value as List?) ?? const [];
          queried['${e.key}'] = list
              .whereType<Map>()
              .map((x) => TeachingClass.fromJson(Map<String, dynamic>.from(x)))
              .toList();
        }
      }
      final errs = j['candidateErrors'];
      if (errs is Map) {
        candidateErrors = errs.map((k, v) => MapEntry('$k', '$v'));
      }
      final kbt = j['kbFetchedAt'];
      if (kbt is String && kbt.isNotEmpty) {
        kbFetchedAt = DateTime.tryParse(kbt);
      }
      _peCourses = ((j['peCourses'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => CourseInfo.fromJson(Map<String, dynamic>.from(e)))
          .where((c) => c.code.isNotEmpty)
          .toList();
      _peSemesterKey = '${j['peSemester'] ?? ''}';
      final pef = j['peFetchedAt'];
      if (pef is String && pef.isNotEmpty) {
        _peFetchedAt = DateTime.tryParse(pef);
      }
    } catch (e) {
      _addLog('恢复本地选课状态失败：$e');
    }
  }

  Future<void> _saveState() async {
    final box = _box;
    if (box == null) return;
    try {
      final data = <String, dynamic>{
        'xnm': xnm,
        'xqm': xqm,
        'xqmmc': xqmmc,
        'selected': selected.map((e) => e.toJson()).toList(),
        'droppable': droppable.toList()..sort(),
        'droppableTouched': _droppableTouched,
        'baseOverride': _baseOverride,
        'tracks': _tracks.toList(),
        'tracksInitialized': _tracksInitialized,
        'extraCodes': _extraCodes,
        'queried': {
          for (final e in queried.entries)
            e.key: e.value.map((c) => c.toJson()).toList(),
        },
        'candidateErrors': candidateErrors,
        'kbFetchedAt': kbFetchedAt?.toIso8601String(),
        'peCourses': _peCourses.map((e) => e.toJson()).toList(),
        'peSemester': _peSemesterKey,
        'peFetchedAt': _peFetchedAt?.toIso8601String(),
      };
      await box.put(_stateKey, jsonEncode(data));
    } catch (e) {
      _addLog('保存选课状态失败：$e');
    }
  }

  void _persistSoon() {
    unawaited(_saveState());
  }

  void _addLog(String line) {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp = '${two(now.hour)}:${two(now.minute)}:${two(now.second)}';
    _logs.add('[$stamp] $line');
    if (_logs.length > 80) {
      _logs.removeRange(0, _logs.length - 80);
    }
    notifyListeners();
  }

  void _setBusy(bool v, [String text = '']) {
    _busy = v;
    _statusText = text;
    notifyListeners();
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    notifyListeners();
  }

  void _applyDefaultDroppable() {
    droppable = selected
        .where((c) => c.kcdm.isNotEmpty && !isRequiredCourse(c.kcdm))
        .map((c) => c.kcdm)
        .toSet();
  }

  Future<ZdbkClient> _ensureClient() async => _client ??= ZdbkClient();

  /// 所有教务请求统一走这里：认证失效就自动用统一账号 CAS 登录一次并重试。
  Future<T> _withRelogin<T>(
      Future<T> Function(ZdbkClient client) action) async {
    final client = await _ensureClient();
    try {
      return await action(client);
    } on ZdbkException catch (e) {
      if (e.kind != ZdbkErrorKind.auth) rethrow;
      _addLog('教务会话不可用：${e.message}；尝试用统一身份认证登录…');
      final creds = await AccountService.instance.loadZju();
      if (creds.username.trim().isEmpty || creds.password.isEmpty) {
        throw const ZdbkException('请先在「账号中心」绑定统一身份认证账号',
            kind: ZdbkErrorKind.auth);
      }
      _lastLoginNote = '正在登录统一身份认证…';
      _statusText = '正在登录统一身份认证…';
      notifyListeners();
      await client.login(creds.username, creds.password, onLog: _addLog);
      _lastLoginNote = '已登录统一身份认证';
      _statusText = '正在拉取数据…';
      notifyListeners();
      return await action(client);
    }
  }

  Future<void> setSemester(
      String newXnm, String newXqm, String newXqmmc) async {
    if (newXnm == xnm && newXqm == xqm && newXqmmc == xqmmc) return;
    if (_busy) return;
    xnm = newXnm;
    xqm = newXqm;
    xqmmc = newXqmmc;
    _peCourses = [];
    _peSemesterKey = '';
    _peFetchedAt = null;
    if (_baseCatalog != null) _catalog = _baseCatalog;
    selected = [];
    kbFetchedAt = null;
    droppable = {};
    _droppableTouched = false;
    _baseOverride = null;
    queried = {};
    candidateErrors = {};
    _analysis = null;
    _error = null;
    _addLog('切换学期：$xnm $xqm');
    notifyListeners();
    await _saveState();
  }

  Future<void> pullKb() async {
    if (_busy) return;
    _error = null;
    _setBusy(true, '正在拉取课表…');
    try {
      final list = await _withRelogin((client) {
        _addLog('拉取课表：$xnm $xqm');
        return client.fetchKb(xnm: xnm, xqm: xqm, xqmmc: xqmmc);
      });
      selected = list;
      kbFetchedAt = DateTime.now();
      if (!_droppableTouched) {
        _applyDefaultDroppable();
      } else {
        final codes = selectedCodes;
        droppable = droppable.where(codes.contains).toSet();
      }
      _addLog(
          '课表已更新：${selected.length} 门 / ${computedBaseCredits.toStringAsFixed(1)} 学分');
      _recomputeAnalysis();
      _setBusy(false);
      await _saveState();
    } on ZdbkException catch (e) {
      _error = e.message;
      _addLog('拉取课表失败：${e.message}');
    } catch (e) {
      _error = '拉取课表失败：${shortErrorText(e)}';
      _addLog(_error!);
    } finally {
      if (_busy) _setBusy(false);
    }
  }

  Future<void> pullAll() async {
    if (_busy) return;
    await pullKb();
    if (_error != null || _busy) return;
    await _refreshPeCoursesSafely();
    if (_error != null || _busy) return;
    if (candidatePool.isEmpty) {
      _addLog('候选列表为空，已仅更新课表；请勾选培养方案或手动添加课程号');
      notifyListeners();
      return;
    }
    await refreshCandidates();
  }

  Future<void> _refreshPeCoursesSafely() async {
    if (_busy) return;
    final key = _semesterKey;
    _setBusy(true, '正在获取本学期体育课程…');
    try {
      final courses = await _withRelogin((client) {
        _addLog('拉取本学期体育课程列表：$xnm $xqmmc');
        return client.fetchPeCourses(xnm: xnm, xq: xqInt);
      });
      if (key != _semesterKey) return;
      if (courses.isEmpty) {
        _addLog('体育课程列表为空，保留现有体育课程清单');
        return;
      }
      _peCourses = courses;
      _peSemesterKey = key;
      _peFetchedAt = DateTime.now();
      final base = _baseCatalog ?? _catalog;
      if (base != null) {
        _catalog = _withPeOverlay(base);
      }
      _addLog('体育课程已更新：${courses.length} 门可选');
      notifyListeners();
      await _saveState();
    } on ZdbkException catch (e) {
      if (e.kind == ZdbkErrorKind.auth) {
        _error = e.message;
        _addLog('拉取体育课程失败：${e.message}');
      } else {
        _addLog('拉取体育课程失败：${e.message}（继续使用现有体育课程清单）');
      }
    } catch (e) {
      _addLog('拉取体育课程失败：${shortErrorText(e)}（继续使用现有体育课程清单）');
    } finally {
      if (_busy) _setBusy(false);
    }
  }

  Future<void> refreshCandidates() async {
    if (_busy) return;
    final pool = candidatePool;
    if (pool.isEmpty) {
      _error = '候选列表为空：请勾选至少一个专业方向，或手动添加课程号';
      notifyListeners();
      return;
    }
    _error = null;
    _setBusy(true, '准备拉取 ${pool.length} 门候选教学班…');
    final names = {for (final c in pool) c.code: c.name};
    final xkkhs = {
      for (final c in pool)
        if (c.xkkhTemplate.isNotEmpty) c.code: c.xkkhTemplate,
    };
    final dls = {
      for (final c in pool)
        if (c.enrollDl.isNotEmpty) c.code: c.enrollDl,
    };
    try {
      final res = await _withRelogin((client) {
        _addLog('拉取候选教学班：${pool.length} 门（每批 4 门并发）');
        return client.fetchJxb(
          pool.map((e) => e.code).toList(),
          xnm: xnm,
          xq: xqInt,
          dl: 'xk_b',
          names: names,
          xkkhByCode: xkkhs,
          dlByCode: dls,
          onProgress: (done, total) {
            if (!_busy) return;
            _statusText = '拉取教学班 $done/$total';
            notifyListeners();
          },
        );
      });
      queried = res.classes;
      candidateErrors = res.errors;
      final open = res.classes.values.where((l) => l.isNotEmpty).length;
      _addLog(
          '候选拉取完成：${res.classes.length} 门有响应（$open 门开课，${res.errors.length} 门失败）');
      if (res.errors.isNotEmpty) {
        final sample = res.errors.entries
            .take(4)
            .map((e) => '${e.key}(${e.value})')
            .join('、');
        _addLog('失败课程：$sample${res.errors.length > 4 ? ' …' : ''}');
      }
      _recomputeAnalysis();
      _setBusy(false);
      await _saveState();
    } on ZdbkException catch (e) {
      _error = e.message;
      _addLog('拉取候选教学班失败：${e.message}');
    } catch (e) {
      _error = '拉取候选教学班失败：${shortErrorText(e)}';
      _addLog(_error!);
    } finally {
      if (_busy) _setBusy(false);
    }
  }

  AnalysisResult _computeAnalysis() {
    final credits = <String, double>{};
    final byCode = _catalog?.byCode ?? const <String, CourseInfo>{};
    for (final e in byCode.entries) {
      if (e.value.credits != null) credits[e.key] = e.value.credits!;
    }
    final pool = candidatePool.map((e) => e.code).toList();
    final names = {for (final c in candidatePool) c.code: c.name};
    final filtered = <String, List<TeachingClass>>{};
    for (final code in pool) {
      if (queried.containsKey(code)) filtered[code] = queried[code]!;
    }
    return SelectionSolver.analyze(
      selected: selected,
      queried: filtered,
      allCandidateCodes: pool,
      droppable: droppable,
      catalogCredits: credits,
      baseCredits: _baseOverride,
      coverage: _catalog?.coverage ?? const CourseCoverage(),
      candidateNames: names,
    );
  }

  void _recomputeAnalysis() {
    if (selected.isNotEmpty && queried.isNotEmpty) {
      _analysis = _computeAnalysis();
    } else {
      _analysis = null;
    }
  }

  void runAnalysis() {
    if (_busy) return;
    if (selected.isEmpty) {
      _error = '请先拉取已选课表';
      notifyListeners();
      return;
    }
    if (queried.isEmpty) {
      _error = '请先拉取候选教学班';
      notifyListeners();
      return;
    }
    _error = null;
    _analysis = _computeAnalysis();
    _addLog(
        '冲突求解完成：不退可选 ${_analysis!.free.length} 班，撞必修 ${_analysis!.hopeless.length} 班，本学期不开 ${_analysis!.notOpen.length} 门');
    notifyListeners();
  }

  void setDroppable(String code, bool value) {
    _droppableTouched = true;
    if (value) {
      droppable.add(code);
    } else {
      droppable.remove(code);
    }
    if (_analysis != null) _recomputeAnalysis();
    notifyListeners();
    _persistSoon();
  }

  void markOnlyRequiredFixed() {
    _droppableTouched = true;
    droppable.clear();
    if (_analysis != null) _recomputeAnalysis();
    notifyListeners();
    _persistSoon();
  }

  void markNonRequiredDroppable() {
    _droppableTouched = true;
    droppable = selected
        .where((c) => c.kcdm.isNotEmpty && !isRequiredCourse(c.kcdm))
        .map((c) => c.kcdm)
        .toSet();
    if (_analysis != null) _recomputeAnalysis();
    notifyListeners();
    _persistSoon();
  }

  void setBaseOverride(String raw) {
    final t = raw.trim();
    if (t.isEmpty) {
      if (_baseOverride == null) return;
      _baseOverride = null;
    } else {
      final v = double.tryParse(t);
      if (v == null || v < 0) return;
      if (_baseOverride == v) return;
      _baseOverride = v;
    }
    if (_analysis != null) _recomputeAnalysis();
    notifyListeners();
    _persistSoon();
  }

  void toggleTrack(String id, bool value) {
    _tracksInitialized = true;
    if (value) {
      _tracks.add(id);
    } else {
      _tracks.remove(id);
    }
    if (_analysis != null) _recomputeAnalysis();
    notifyListeners();
    _persistSoon();
  }

  void addExtraCodes(String raw) {
    final parts = raw
        .toUpperCase()
        .split(RegExp(r'[\s,，;；、]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty);
    var changed = false;
    for (final p in parts) {
      if (!_extraCodes.contains(p)) {
        _extraCodes.add(p);
        changed = true;
      }
    }
    if (!changed) return;
    if (_analysis != null) _recomputeAnalysis();
    notifyListeners();
    _persistSoon();
  }

  void removeExtraCode(String code) {
    if (_extraCodes.remove(code)) {
      if (_analysis != null) _recomputeAnalysis();
      notifyListeners();
      _persistSoon();
    }
  }

  Future<void> clearSession() async {
    _client?.close();
    _client = null;
    _lastLoginNote = '';
    _addLog('已清除教务会话（课表与候选缓存保留）');
    notifyListeners();
  }
}

class _OnlineReviewEntry {
  const _OnlineReviewEntry({required this.review, required this.fetchedAt});

  final TeacherReview review;
  final DateTime fetchedAt;
}
