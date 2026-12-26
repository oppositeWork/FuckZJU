import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:url_launcher/url_launcher_string.dart';

import 'package:fuckzju/modules/common/ui.dart';
import 'package:fuckzju/modules/selection/selection_controller.dart';
import 'package:fuckzju/modules/selection/selection_models.dart';

/// 选课助手：已选课表 / 候选教学班 / 冲突与退课求解 / 教师评价。
class SelectionPage extends StatefulWidget {
  const SelectionPage({super.key});

  @override
  State<SelectionPage> createState() => _SelectionPageState();
}

class _SelectionPageState extends State<SelectionPage> {
  final SelectionController _ctrl = SelectionController.instance;
  final TextEditingController _baseCtrl = TextEditingController();
  final TextEditingController _extraCtrl = TextEditingController();
  final TextEditingController _reviewCtrl = TextEditingController();
  final TextEditingController _analysisSearchCtrl = TextEditingController();
  final TextEditingController _serverCtrl = TextEditingController();
  final TextEditingController _planFilterCtrl = TextEditingController();
  int _tab = 0;
  PlanCategory _planCategory = PlanCategory.main;
  MainPlanGroup _mainGroup = MainPlanGroup.major;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    await _ctrl.init();
    if (!mounted) return;
    _serverCtrl.text = _ctrl.planServerUrl;
    final b = _ctrl.baseOverride;
    if (b != null) _baseCtrl.text = _fmt(b);
    setState(() {});
  }

  @override
  void dispose() {
    _baseCtrl.dispose();
    _extraCtrl.dispose();
    _reviewCtrl.dispose();
    _analysisSearchCtrl.dispose();
    _serverCtrl.dispose();
    _planFilterCtrl.dispose();
    super.dispose();
  }

  void _applyBase() {
    final t = _baseCtrl.text.trim();
    _ctrl.setBaseOverride(t);
    if (t.isEmpty) _baseCtrl.clear();
    FocusScope.of(context).unfocus();
  }

  void _addExtra() {
    final t = _extraCtrl.text.trim();
    if (t.isEmpty) return;
    _ctrl.addExtraCodes(t);
    _extraCtrl.clear();
    FocusScope.of(context).unfocus();
  }

  Future<void> _pickYear() async {
    if (_ctrl.busy) return;
    const years = ['2024-2025', '2025-2026', '2026-2027', '2027-2028'];
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('选择学年'),
        message: Text('当前：${_ctrl.semesterLabel}（切换会清空本学期课表与候选缓存）'),
        actions: [
          for (final y in years)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.pop(ctx);
                unawaited(_ctrl.setSemester(y, _ctrl.xqm, _ctrl.xqmmc));
              },
              child: Text(y),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
      ),
    );
  }

  Future<void> _showSessionMenu() async {
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('教务会话'),
        message: Text(_ctrl.lastLoginNote.isEmpty
            ? '可清除当前教务会话，下次拉取会重新用统一账号登录'
            : _ctrl.lastLoginNote),
        actions: [
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.pop(ctx);
              unawaited(_ctrl.clearSession());
            },
            child: const Text('清除教务会话'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
      ),
    );
  }

  Future<void> _openCourseReviews({
    required String courseName,
    required String rawTeachers,
  }) async {
    final names = TeacherReviewBook.splitTeacherNames(rawTeachers);
    TeacherReview? primaryReview;
    for (final name in names) {
      final review =
          _ctrl.reviewForTeacher(name) ?? _ctrl.onlineReviewForTeacher(name);
      if (review != null) {
        primaryReview = review;
        break;
      }
    }
    final siteQuery =
        primaryReview?.name ?? (names.isNotEmpty ? names.first : '');
    final title = courseName.trim().isEmpty ? '课程' : courseName.trim();
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) {
        final bottom = MediaQuery.of(ctx).padding.bottom;
        final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);
        final source = _ctrl.reviews?.source ?? '';
        return Container(
          height: MediaQuery.of(ctx).size.height * 0.8,
          decoration: BoxDecoration(
            color: CupertinoColors.systemGroupedBackground.resolveFrom(ctx),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '教师评价 · $title',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w600),
                        ),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: () => Navigator.pop(ctx),
                        child: const Icon(CupertinoIcons.xmark_circle_fill,
                            size: 26, color: CupertinoColors.systemGrey),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + bottom),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (source.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              '离线内置：$source · 未收录教师会自动在线获取评价',
                              style: TextStyle(fontSize: 11, color: secondary),
                            ),
                          ),
                        if (names.isEmpty)
                          const _Hint('该课程未提供任课教师信息，可在下方查老师站点手动搜索。')
                        else
                          for (final name in names) ...[
                            _buildTeacherReviewEntry(ctx, name),
                            const SizedBox(height: 8),
                          ],
                        const SizedBox(height: 2),
                        _ReviewSitesCard(
                          query: siteQuery,
                          teacherId: primaryReview?.tid,
                          onOpen: _openSite,
                          onSync: _syncReviewSites,
                          onOpenScripts: _openReviewScripts,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTeacherReviewEntry(BuildContext sheetCtx, String name) {
    final review = _ctrl.reviewForTeacher(name);
    if (review != null) {
      return _ReviewCard(review: review, initiallyExpanded: true);
    }
    return _OnlineTeacherReviewEntry(
      key: ValueKey('online-review-$name'),
      name: name,
      onOpenWeb: () {
        Navigator.of(sheetCtx).pop();
        unawaited(_openWebSitesSheet(query: name));
      },
    );
  }

  Future<void> _openWebSitesSheet({String? query}) async {
    final q = query?.trim() ?? '';
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) {
        final bottom = MediaQuery.of(ctx).padding.bottom;
        return Container(
          decoration: BoxDecoration(
            color: CupertinoColors.systemGroupedBackground.resolveFrom(ctx),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          q.isEmpty ? '查老师网页版' : '网页查评价 · $q',
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w600),
                        ),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: () => Navigator.pop(ctx),
                        child: const Icon(CupertinoIcons.xmark_circle_fill,
                            size: 26, color: CupertinoColors.systemGrey),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _ReviewSitesCard(
                    query: q,
                    onOpen: _openSite,
                    onSync: _syncReviewSites,
                    onOpenScripts: _openReviewScripts,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _syncReviewSites() async {
    final ok = await _ctrl.syncReviewConfig();
    if (!mounted) return;
    if (!ok) {
      await _showNotice(
        '刷新查老师站点配置失败',
        _ctrl.reviewConfigError ?? '请检查服务端地址与网络后重试',
      );
      return;
    }
    final cfg = _ctrl.reviewConfig;
    await _showNotice(
      '查老师站点配置已同步',
      '${cfg.sites.length} 个站点 / ${cfg.scripts.length} 个拉取脚本'
          '${cfg.version.isEmpty ? '' : ' · 版本 ${cfg.version}'}',
    );
  }

  Future<void> _openReviewScripts() async {
    int? selectedIndex;
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) {
        final bottom = MediaQuery.of(ctx).padding.bottom;
        final height = MediaQuery.of(ctx).size.height;
        final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);
        final bg = CupertinoColors.systemGroupedBackground.resolveFrom(ctx);
        return Container(
          height: height * 0.78,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: SafeArea(
            top: false,
            child: StatefulBuilder(
              builder: (ctx, setSheetState) {
                final scripts = _ctrl.reviewScripts;
                final selected = selectedIndex != null &&
                        selectedIndex! >= 0 &&
                        selectedIndex! < scripts.length
                    ? scripts[selectedIndex!]
                    : null;
                if (selected != null) {
                  final siteName = _reviewSiteName(selected.siteId);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
                        child: Row(
                          children: [
                            CupertinoButton(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              minimumSize: const Size(28, 28),
                              onPressed: () => setSheetState(() {
                                selectedIndex = null;
                              }),
                              child: const Icon(CupertinoIcons.chevron_back,
                                  size: 22),
                            ),
                            Expanded(
                              child: Text(
                                selected.filename,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            CupertinoButton(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              minimumSize: const Size(28, 28),
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: selected.source),
                                );
                                if (mounted) {
                                  unawaited(_showNotice(
                                    '已复制拉取脚本',
                                    selected.filename,
                                  ));
                                }
                              },
                              child: const Text('复制源码',
                                  style: TextStyle(fontSize: 13)),
                            ),
                            CupertinoButton(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(28, 28),
                              onPressed: () => Navigator.pop(ctx),
                              child: const Icon(
                                  CupertinoIcons.xmark_circle_fill,
                                  size: 26,
                                  color: CupertinoColors.systemGrey),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (siteName.isNotEmpty ||
                                selected.description.isNotEmpty)
                              Text(
                                '${siteName.isEmpty ? '' : '$siteName · '}${selected.description}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: secondary,
                                  height: 1.35,
                                ),
                              ),
                            if (selected.usage.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                selected.usage,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: secondary,
                                  fontFamily: 'monospace',
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      Expanded(
                        child: Container(
                          margin: EdgeInsets.fromLTRB(12, 0, 12, 12 + bottom),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: CupertinoColors.systemBackground
                                .resolveFrom(ctx),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: CupertinoColors.separator.resolveFrom(ctx),
                              width: 0.5,
                            ),
                          ),
                          child: SingleChildScrollView(
                            child: Text(
                              selected.source,
                              style: const TextStyle(
                                fontSize: 11,
                                fontFamily: 'monospace',
                                height: 1.4,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 8, 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '查老师拉取脚本（${scripts.length}）',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          CupertinoButton(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(28, 28),
                            onPressed: () => Navigator.pop(ctx),
                            child: const Icon(CupertinoIcons.xmark_circle_fill,
                                size: 26, color: CupertinoColors.systemGrey),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        '与站点配置一同从服务端同步并缓存；点击条目查看完整源码，可复制后在电脑上运行。',
                        style: TextStyle(
                          fontSize: 11,
                          color: secondary,
                          height: 1.35,
                        ),
                      ),
                    ),
                    Expanded(
                      child: scripts.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  '当前站点配置未包含拉取脚本。\n请检查服务端 /api/teacher-review-sites 后刷新配置。',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: secondary,
                                    height: 1.5,
                                  ),
                                ),
                              ),
                            )
                          : ListView.separated(
                              padding:
                                  EdgeInsets.fromLTRB(16, 0, 16, 16 + bottom),
                              itemCount: scripts.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (_, i) {
                                final script = scripts[i];
                                final siteName = _reviewSiteName(script.siteId);
                                return GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => setSheetState(() {
                                    selectedIndex = i;
                                  }),
                                  child: Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: CupertinoColors
                                          .secondarySystemBackground
                                          .resolveFrom(ctx),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                script.filename,
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              if (script
                                                  .description.isNotEmpty) ...[
                                                const SizedBox(height: 2),
                                                Text(
                                                  '${siteName.isEmpty ? '' : '$siteName · '}${script.description}',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: secondary,
                                                    height: 1.35,
                                                  ),
                                                ),
                                              ],
                                              if (script.usage.isNotEmpty) ...[
                                                const SizedBox(height: 4),
                                                Text(
                                                  script.usage,
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    color: secondary,
                                                    fontFamily: 'monospace',
                                                    height: 1.35,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Icon(
                                          CupertinoIcons.chevron_right,
                                          size: 18,
                                          color: secondary,
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  String _reviewSiteName(String siteId) {
    for (final site in _ctrl.reviewSites) {
      if (site.id == siteId) return site.name;
    }
    return '';
  }

  void _openSite(TeacherReviewSite site, String? query, String? teacherId) {
    unawaited(_launchSite(site, query, teacherId));
  }

  Future<void> _launchSite(
    TeacherReviewSite site,
    String? query,
    String? teacherId,
  ) async {
    final uri = site.uri(query: query, teacherId: teacherId);
    try {
      final ok = await launchUrlString(
        uri.toString(),
        mode: LaunchMode.externalApplication,
      );
      if (!ok) _showOpenFailed(uri.toString());
    } catch (_) {
      _showOpenFailed(uri.toString());
    }
  }

  void _showOpenFailed(String url) {
    if (!mounted) return;
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('无法打开网站'),
        content: Text('请确认已安装浏览器，或稍后重试：\n$url'),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx),
            child: const Text('好的'),
          ),
        ],
      ),
    );
  }

  Future<void> _showNotice(String title, String message) async {
    if (!mounted) return;
    await showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        content: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(message, style: const TextStyle(fontSize: 13)),
        ),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx),
            child: const Text('好的'),
          ),
        ],
      ),
    );
  }

  Future<void> _saveServerAndSync() async {
    final ok = await _ctrl.setPlanServerUrl(_serverCtrl.text);
    if (!mounted) return;
    if (!ok) {
      await _showNotice('服务地址无效', _ctrl.error ?? '请输入有效的服务地址');
      return;
    }
    _serverCtrl.text = _ctrl.planServerUrl;
    await _syncPlans();
  }

  Future<void> _syncPlans() async {
    await Future.wait([
      _ctrl.syncCatalog(),
      _ctrl.syncReviewConfig(silent: true),
    ]);
    if (!mounted) return;
    final err = _ctrl.error;
    if (err != null && err.isNotEmpty) {
      await _showNotice('拉取培养方案失败', err);
    }
  }

  Future<void> _resetPlans() async {
    await _ctrl.resetCatalog();
    if (!mounted) return;
    final err = _ctrl.error;
    if (err != null && err.isNotEmpty) {
      await _showNotice('恢复内置失败', err);
      return;
    }
    await _showNotice(
      '已恢复内置培养方案',
      '当前共 ${_ctrl.catalog?.plans.length ?? 0} 个方案 / ${_ctrl.catalogCourseCount} 门课程。',
    );
  }

  Future<void> _openImportPlans() async {
    final textCtrl = TextEditingController();
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) {
        final bottom = MediaQuery.of(ctx).padding.bottom;
        final height = MediaQuery.of(ctx).size.height;
        final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);
        return Container(
          height: height * 0.8,
          decoration: BoxDecoration(
            color: CupertinoColors.systemGroupedBackground.resolveFrom(ctx),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottom),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '导入培养方案 JSON',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(28, 28),
                        onPressed: () async {
                          final data =
                              await Clipboard.getData(Clipboard.kTextPlain);
                          final text = data?.text ?? '';
                          if (text.trim().isNotEmpty) textCtrl.text = text;
                        },
                        child:
                            const Text('粘贴剪贴板', style: TextStyle(fontSize: 13)),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(28, 28),
                        onPressed: () => Navigator.pop(ctx),
                        child: const Icon(CupertinoIcons.xmark_circle_fill,
                            size: 26, color: CupertinoColors.systemGrey),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 2, right: 4),
                    child: Text(
                      '支持完整培养方案目录（plans）、旧版 tracks、按类别分组的 categories，或单个方案对象。'
                      '分类键：主修 / 辅修学位 / 辅修 / 微辅修 / 转专业要求。',
                      style: TextStyle(
                        fontSize: 11,
                        color: secondary,
                        height: 1.35,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: CupertinoTextField(
                      controller: textCtrl,
                      maxLines: null,
                      expands: true,
                      textAlignVertical: TextAlignVertical.top,
                      placeholder:
                          '{\n  "version": "2026.12.25",\n  "plans": [ ... ]\n}',
                      placeholderStyle: TextStyle(
                        fontSize: 12,
                        color: CupertinoColors.placeholderText.resolveFrom(ctx),
                      ),
                      style: const TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                        height: 1.35,
                      ),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color:
                            CupertinoColors.systemBackground.resolveFrom(ctx),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: CupertinoColors.separator.resolveFrom(ctx),
                          width: 0.5,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _SmallAction(
                          text: '取消',
                          onTap: () => Navigator.pop(ctx),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _SmallAction(
                          text: '导入并应用',
                          onTap: () async {
                            final ok =
                                await _ctrl.importCatalogJson(textCtrl.text);
                            if (!ctx.mounted) return;
                            if (ok) {
                              Navigator.of(ctx).pop();
                              if (mounted) {
                                unawaited(_showNotice(
                                  '导入成功',
                                  '已应用 ${_ctrl.catalog?.plans.length ?? 0} 个方案 / ${_ctrl.catalogCourseCount} 门课程。',
                                ));
                              }
                            } else {
                              await _showNotice(
                                '导入失败',
                                _ctrl.error ?? '无法解析该 JSON',
                              );
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    textCtrl.dispose();
  }

  Future<void> _openPlanDetail(TrainingPlan plan) async {
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) {
        final bottom = MediaQuery.of(ctx).padding.bottom;
        final height = MediaQuery.of(ctx).size.height;
        final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);
        final categoryColor =
            _planCategoryColor(plan.category).resolveFrom(ctx);
        final courseLabel = plan.courses.isEmpty
            ? ''
            : (plan.hasSelectableCourses
                ? '${plan.courses.length} 门课程'
                : '${plan.courses.length} 条课程信息');
        final metaParts = <String>[
          if (plan.grade.isNotEmpty) plan.grade,
          if (plan.major.isNotEmpty) plan.major,
          if (courseLabel.isNotEmpty) courseLabel,
        ];
        return Container(
          height: height * 0.78,
          decoration: BoxDecoration(
            color: CupertinoColors.systemGroupedBackground.resolveFrom(ctx),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          plan.name,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(30, 30),
                        onPressed: () => Navigator.pop(ctx),
                        child: const Icon(CupertinoIcons.xmark_circle_fill,
                            size: 26, color: CupertinoColors.systemGrey),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + bottom),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _Pill(plan.category.label, categoryColor),
                            if (plan.badge.isNotEmpty)
                              _Pill(plan.badge, CupertinoColors.systemBlue),
                          ],
                        ),
                        if (metaParts.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              metaParts.join(' · '),
                              style: TextStyle(
                                fontSize: 12,
                                color: secondary,
                              ),
                            ),
                          ),
                        if (plan.description.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              plan.description,
                              style: const TextStyle(
                                fontSize: 13,
                                height: 1.45,
                              ),
                            ),
                          ),
                        if (plan.requirements.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          const Text(
                            '要求 / 说明',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: CupertinoColors.secondarySystemBackground
                                  .resolveFrom(ctx),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final r in plan.requirements)
                                  Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 3),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '• ',
                                          style: TextStyle(
                                            fontSize: 12,
                                            height: 1.45,
                                            color: categoryColor,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        Expanded(
                                          child: Text(
                                            r,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              height: 1.45,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Text(
                          plan.hasSelectableCourses
                              ? '课程清单（${plan.courses.length} 门）'
                              : (plan.courses.isEmpty
                                  ? '课程清单'
                                  : '核心课程 / 课程信息（${plan.courses.length} 条）'),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        if (plan.courses.isEmpty)
                          const _Hint('该方案无单独课程清单，详见上方要求与说明。')
                        else
                          for (final c in plan.courses)
                            _buildPlanCourseCard(ctx, c),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPlanCourseCard(BuildContext ctx, CourseInfo c) {
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);
    final metaParts = <String>[
      if (c.code.isNotEmpty) c.code,
      if (c.credits != null) '${_fmt(c.credits!)} 学分',
      if (c.term.isNotEmpty) c.term,
      if (c.category.isNotEmpty) c.category,
      if (c.required) '必修',
    ];
    final meta = metaParts.join(' · ');
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: CupertinoColors.systemBackground.resolveFrom(ctx),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: CupertinoColors.separator.resolveFrom(ctx),
          width: 0.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            c.name,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              meta,
              style: TextStyle(fontSize: 11, color: secondary),
            ),
          ],
          if (c.notes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                c.notes,
                style: const TextStyle(
                  fontSize: 11,
                  height: 1.35,
                  color: CupertinoColors.systemOrange,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPlanCategoryHeader(
    PlanCategory category,
    List<TrainingPlan> plans, {
    String groupLabel = '',
  }) {
    final color = _planCategoryColor(category).resolveFrom(context);
    final selectable = plans.where((p) => p.hasSelectableCourses).toList();
    final selected =
        selectable.where((p) => _ctrl.tracks.contains(p.id)).length;
    final countLabel = selectable.length == plans.length
        ? '${plans.length} 个方案'
        : '${plans.length} 个方案（${selectable.length} 个可查询）';
    final selectedLabel =
        selectable.isEmpty ? '仅查看' : '已选 $selected/${selectable.length}';
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Text(
              groupLabel.isEmpty
                  ? category.label
                  : '${category.label} · $groupLabel',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                countLabel,
                style: TextStyle(
                  fontSize: 11,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
              ),
            ),
            Text(
              selectedLabel,
              style: TextStyle(
                fontSize: 11,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: const Text('选课助手'),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size(32, 32),
          onPressed: _showSessionMenu,
          child: const Icon(CupertinoIcons.ellipsis_circle, size: 24),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: _ctrl,
          builder: (context, _) {
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                  child: CupertinoSlidingSegmentedControl<int>(
                    groupValue: _tab,
                    padding: const EdgeInsets.all(2),
                    children: const {
                      0: Padding(
                        padding: EdgeInsets.symmetric(vertical: 6),
                        child: Text('选课'),
                      ),
                      1: Padding(
                        padding: EdgeInsets.symmetric(vertical: 6),
                        child: Text('冲突与评价'),
                      ),
                    },
                    onValueChanged: (v) {
                      if (v != null) setState(() => _tab = v);
                    },
                  ),
                ),
                _buildStatus(),
                Expanded(
                  child: IndexedStack(
                    index: _tab,
                    children: [
                      _buildSelectTab(context),
                      _buildAnalysisTab(context),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildStatus() {
    if (_ctrl.busy) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: CupertinoColors.activeBlue
                .resolveFrom(context)
                .withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              const CupertinoActivityIndicator(radius: 8),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _ctrl.statusText.isEmpty ? '处理中…' : _ctrl.statusText,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final err = _ctrl.error;
    if (err == null || err.isEmpty) return const SizedBox.shrink();
    final red = CupertinoColors.systemRed.resolveFrom(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        decoration: BoxDecoration(
          color: red.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(CupertinoIcons.exclamationmark_triangle_fill,
                size: 16, color: red),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                err,
                style: TextStyle(fontSize: 13, color: red),
              ),
            ),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(28, 28),
              onPressed: _ctrl.clearError,
              child: Icon(CupertinoIcons.xmark, size: 16, color: red),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectTab(BuildContext context) {
    final catalog = _ctrl.catalog;
    final pool = _ctrl.candidatePool;
    final filter = _planFilterCtrl.text.trim().toLowerCase();
    final categoryPlans =
        catalog?.plansOf(_planCategory) ?? const <TrainingPlan>[];
    final groupPlans = _planCategory == PlanCategory.main
        ? categoryPlans.where((p) => p.mainGroup == _mainGroup).toList()
        : categoryPlans;
    final visiblePlans = filter.isEmpty
        ? groupPlans
        : groupPlans.where((p) {
            final hay = '${p.name} ${p.major} ${p.badge} ${p.grade} '
                    '${p.description}'
                .toLowerCase();
            return hay.contains(filter);
          }).toList();
    final selectablePlans =
        catalog?.plans.where((p) => p.hasSelectableCourses).toList() ??
            const <TrainingPlan>[];
    final selectedSelectable =
        selectablePlans.where((p) => _ctrl.tracks.contains(p.id)).length;
    final groups = <String, List<SelectedCourse>>{};
    for (final c in _ctrl.selected) {
      if (c.kcdm.isEmpty) continue;
      groups.putIfAbsent(c.kcdm, () => []).add(c);
    }
    final entries = groups.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    const xqmOptions = {
      '1|秋': '秋',
      '1|冬': '冬',
      '2|春': '春',
      '2|夏': '夏',
    };

    return ListView(
      padding: const EdgeInsets.only(top: 4, bottom: 40),
      children: [
        FzSection(
          title: '学期',
          children: [
            Row(
              children: [
                CupertinoButton(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  onPressed: _ctrl.busy ? null : _pickYear,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _ctrl.xnm,
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w600),
                      ),
                      const Icon(CupertinoIcons.chevron_down, size: 14),
                    ],
                  ),
                ),
                const Spacer(),
                if (_ctrl.kbFetchedAt != null)
                  Text(
                    '课表更新 ${_fmtStamp(_ctrl.kbFetchedAt!)}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: CupertinoColors.secondaryLabel,
                    ),
                  ),
              ],
            ),
            CupertinoSlidingSegmentedControl<String>(
              groupValue: _ctrl.xqm,
              children: {
                for (final e in xqmOptions.entries)
                  e.key: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Text(e.value),
                  ),
              },
              onValueChanged: (v) {
                if (v == null || _ctrl.busy) return;
                final name = xqmOptions[v] ?? '春';
                unawaited(_ctrl.setSemester(_ctrl.xnm, v, name));
              },
            ),
          ],
        ),
        FzSection(
          title: '已选课表',
          children: [
            FzButton(
              text: _ctrl.busy ? '处理中…' : '拉取课表与教学班（${_ctrl.xqmmc}学期）',
              icon: CupertinoIcons.download_circle,
              enabled: !_ctrl.busy,
              onTap: _ctrl.pullAll,
            ),
            Row(
              children: [
                Text(
                  '已选 ${_ctrl.selected.length} 条 · 基础学分 ${_fmt(_ctrl.computedBaseCredits)}',
                  style: const TextStyle(fontSize: 12),
                ),
                if (_ctrl.baseOverride != null)
                  const Padding(
                    padding: EdgeInsets.only(left: 6),
                    child: Text(
                      '（已手动覆盖）',
                      style: TextStyle(
                          fontSize: 12, color: CupertinoColors.systemOrange),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            if (entries.isEmpty)
              const _Hint('尚未拉取课表，或本学期没有已选课程。')
            else
              for (final e in entries) _buildSelectedTile(e.key, e.value),
            const SizedBox(height: 4),
            FzTextField(
              label: '基础学分（可手动覆盖；留空恢复自动计算）',
              controller: _baseCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              placeholder: '当前 ${_fmt(_ctrl.computedBaseCredits)}',
              onSubmitted: (_) => _applyBase(),
              suffix: CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(28, 28),
                onPressed: _applyBase,
                child: const Text('应用', style: TextStyle(fontSize: 13)),
              ),
            ),
            if (entries.isNotEmpty) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: _SmallAction(
                      text: '仅必修固定',
                      onTap: _ctrl.busy ? null : _ctrl.markOnlyRequiredFixed,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SmallAction(
                      text: '非必修可退',
                      onTap: _ctrl.busy ? null : _ctrl.markNonRequiredDroppable,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
        FzSection(
          title: '培养方案同步',
          children: [
            if (catalog == null)
              const _Hint('内置课程清单未加载。')
            else ...[
              Text(
                '来源：${_ctrl.catalogOrigin}'
                '${catalog.version.isEmpty ? '' : ' · 版本 ${catalog.version}'}'
                '${_ctrl.catalogFetchedAt == null ? '' : ' · 同步 ${_fmtStamp(_ctrl.catalogFetchedAt!)}'} · '
                '${catalog.plans.length} 个方案 / ${_ctrl.catalogCourseCount} 门课程',
                style: const TextStyle(
                  fontSize: 12,
                  color: CupertinoColors.secondaryLabel,
                ),
              ),
              if (_ctrl.catalogSyncing)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      CupertinoActivityIndicator(radius: 7),
                      SizedBox(width: 8),
                      Text(
                        '正在拉取服务端培养方案…',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              FzTextField(
                label: '培养方案服务地址（启动时自动拉取）',
                controller: _serverCtrl,
                placeholder: 'https://fzju.coolopw.xin 或 http://127.0.0.1:8765',
                keyboardType: TextInputType.url,
                onSubmitted: (_) => _saveServerAndSync(),
              ),
              Row(
                children: [
                  Expanded(
                    child: _SmallAction(
                      text: _ctrl.catalogSyncing ? '拉取中…' : '保存并拉取',
                      onTap: _ctrl.busy || _ctrl.catalogSyncing
                          ? null
                          : _saveServerAndSync,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SmallAction(
                      text: '立即刷新',
                      onTap: _ctrl.busy || _ctrl.catalogSyncing
                          ? null
                          : _syncPlans,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: _SmallAction(
                      text: '导入 JSON',
                      onTap: _ctrl.busy || _ctrl.catalogSyncing
                          ? null
                          : _openImportPlans,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SmallAction(
                      text: '恢复内置',
                      onTap: _ctrl.busy || _ctrl.catalogSyncing
                          ? null
                          : _resetPlans,
                    ),
                  ),
                ],
              ),
              const _Hint(
                '服务端接口：GET /api/selection-plans。App 启动时自动拉取并缓存到本地；失败则沿用本地缓存或内置清单。查老师备选站点与各站点拉取脚本也会从同一服务地址同步（GET /api/teacher-review-sites）。默认使用公网 https://fzju.coolopw.xin；本地联调可改为 http://127.0.0.1:8765 并执行 adb reverse tcp:8765 tcp:8765。',
              ),
            ],
          ],
        ),
        FzSection(
          title: '候选范围（主修 / 辅修学位 / 辅修 / 微辅修 / 转专业要求）',
          children: [
            if (catalog == null)
              const _Hint('内置课程清单未加载。')
            else ...[
              Text(
                '可查询方案已勾选 $selectedSelectable/${selectablePlans.length} · '
                '候选 ${pool.length} 门 · 已查询 ${_ctrl.queriedCandidateCount}/${pool.length}',
                style: const TextStyle(
                  fontSize: 12,
                  color: CupertinoColors.secondaryLabel,
                ),
              ),
              FzTextField(
                label: '筛选方案（主修 / 转专业 / 学院 / 专业关键词）',
                controller: _planFilterCtrl,
                placeholder: '如 计算机、金融、文学院、2026级',
                onChanged: (_) => setState(() {}),
                suffix: _planFilterCtrl.text.isEmpty
                    ? null
                    : CupertinoButton(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(28, 28),
                        onPressed: () {
                          _planFilterCtrl.clear();
                          setState(() {});
                        },
                        child: const Icon(CupertinoIcons.clear_thick_circled,
                            size: 18),
                      ),
              ),
              if (filter.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '当前分类筛选到 ${visiblePlans.length}/${groupPlans.length} 个方案'
                    '${visiblePlans.isEmpty ? '，可清空关键词或切换分类' : ''}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: CupertinoColors.secondaryLabel,
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: CupertinoSlidingSegmentedControl<PlanCategory>(
                  groupValue: _planCategory,
                  padding: const EdgeInsets.all(2),
                  children: {
                    for (final cat in PlanCategory.values)
                      cat: Padding(
                        padding: const EdgeInsets.symmetric(
                            vertical: 6, horizontal: 2),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            cat == PlanCategory.transfer ? '转专业' : cat.label,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                  },
                  onValueChanged: (v) {
                    if (v != null) setState(() => _planCategory = v);
                  },
                ),
              ),
              if (_planCategory == PlanCategory.main) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: CupertinoSlidingSegmentedControl<MainPlanGroup>(
                    groupValue: _mainGroup,
                    padding: const EdgeInsets.all(2),
                    children: {
                      for (final g in MainPlanGroup.values)
                        g: Padding(
                          padding: const EdgeInsets.symmetric(
                              vertical: 5, horizontal: 4),
                          child: Text(g.label,
                              style: const TextStyle(fontSize: 12)),
                        ),
                    },
                    onValueChanged: (v) {
                      if (v != null) setState(() => _mainGroup = v);
                    },
                  ),
                ),
                if (_mainGroup == MainPlanGroup.major)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 4),
                    child: Text(
                      '专业 = 专业基础课 + 专业必修课',
                      style: TextStyle(
                        fontSize: 11,
                        color: CupertinoColors.secondaryLabel,
                      ),
                    ),
                  )
                else if (_mainGroup == MainPlanGroup.pe)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '本学期可选体育课程共 ${groupPlans.fold<int>(0, (n, p) => n + p.courses.length)} 门，'
                      '刷新课表时自动从教务同步',
                      style: const TextStyle(
                        fontSize: 11,
                        color: CupertinoColors.secondaryLabel,
                      ),
                    ),
                  ),
              ],
              _buildPlanCategoryHeader(
                _planCategory,
                visiblePlans,
                groupLabel:
                    _planCategory == PlanCategory.main ? _mainGroup.label : '',
              ),
              if (visiblePlans.isEmpty)
                const _Hint('当前分类下没有匹配的方案，可切换上方分类或清空筛选关键词。')
              else
                for (final plan in visiblePlans)
                  _PlanRow(
                    plan: plan,
                    value: _ctrl.tracks.contains(plan.id),
                    onChanged: plan.hasSelectableCourses &&
                            !_ctrl.busy &&
                            !_ctrl.catalogSyncing
                        ? (v) => _ctrl.toggleTrack(plan.id, v)
                        : null,
                    onOpen: () => _openPlanDetail(plan),
                  ),
            ],
            const SizedBox(height: 4),
            FzTextField(
              label: '手动添加候选课程号',
              controller: _extraCtrl,
              placeholder: '如 MATH1301M，多个用空格或逗号分隔',
              textCapitalization: TextCapitalization.characters,
              onSubmitted: (_) => _addExtra(),
              suffix: CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(28, 28),
                onPressed: _addExtra,
                child: const Text('添加', style: TextStyle(fontSize: 13)),
              ),
            ),
            if (_ctrl.extraCodes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final code in _ctrl.extraCodes)
                      GestureDetector(
                        onTap: _ctrl.busy
                            ? null
                            : () => _ctrl.removeExtraCode(code),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: CupertinoColors.systemBackground
                                .resolveFrom(context),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: CupertinoColors.separator
                                  .resolveFrom(context),
                              width: 0.5,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(code, style: const TextStyle(fontSize: 12)),
                              const SizedBox(width: 4),
                              const Icon(CupertinoIcons.xmark,
                                  size: 11,
                                  color: CupertinoColors.secondaryLabel),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (_ctrl.candidateErrors.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '查询失败 ${_ctrl.candidateErrors.length} 门：'
                  '${_ctrl.candidateErrors.entries.take(4).map((e) => '${e.key}（${e.value}）').join('、')}'
                  '${_ctrl.candidateErrors.length > 4 ? ' …' : ''}',
                  style: const TextStyle(
                      fontSize: 12, color: CupertinoColors.systemOrange),
                ),
              ),
            const SizedBox(height: 4),
            const _Hint(
                '点击上方「拉取课表与教学班」后，切到「冲突与评价」查看分层结果与教师评价。本工具只做查询与求解，不会自动提交选课或退课。'),
          ],
        ),
        FzSection(
          title: '运行日志',
          children: [
            FzLogView(logs: _ctrl.logs, height: 160),
          ],
        ),
      ],
    );
  }

  Widget _buildSelectedTile(String code, List<SelectedCourse> list) {
    final first = list.first;
    final teachers = <String>{};
    final times = <String>{};
    final places = <String>{};
    for (final c in list) {
      if (c.jsxm.trim().isNotEmpty) teachers.add(c.jsxm.trim());
      if (c.sksj.trim().isNotEmpty) times.add(_plainSksj(c.sksj));
      if (c.skdd.trim().isNotEmpty) places.add(_plainSkdd(c.skdd));
    }
    final name = first.kcmc.isEmpty ? _courseName(code) : first.kcmc;
    final credit =
        first.xf > 0 ? first.xf : (_ctrl.catalog?.byCode[code]?.credits ?? 0);
    final meta = [
      code,
      if (credit > 0) '${_fmt(credit)} 学分',
      if (teachers.isNotEmpty) teachers.join('、'),
    ].join(' · ');
    final canDrop = _ctrl.droppable.contains(code);
    final rawTeachers = teachers.join('、');
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: teachers.isEmpty
          ? null
          : () => unawaited(_openCourseReviews(
                courseName: name,
                rawTeachers: rawTeachers,
              )),
      onSecondaryTap: teachers.isEmpty
          ? null
          : () => unawaited(_openCourseReviews(
                courseName: name,
                rawTeachers: rawTeachers,
              )),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
        decoration: BoxDecoration(
          color: CupertinoColors.systemBackground.resolveFrom(context),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: CupertinoColors.separator.resolveFrom(context),
            width: 0.5,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    meta,
                    style: const TextStyle(
                      fontSize: 12,
                      color: CupertinoColors.secondaryLabel,
                    ),
                  ),
                  if (times.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text('时间 ${times.join(' / ')}',
                          style: const TextStyle(fontSize: 12)),
                    ),
                  if (places.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text('地点 ${places.join(' / ')}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: CupertinoColors.secondaryLabel,
                          )),
                    ),
                  if (list.every((c) => c.online))
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Text(
                        '在线课程（无固定时段）',
                        style: TextStyle(
                            fontSize: 12, color: CupertinoColors.systemTeal),
                      ),
                    ),
                ],
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Text(
                    '可退',
                    style: TextStyle(
                      fontSize: 11,
                      color: CupertinoColors.secondaryLabel,
                    ),
                  ),
                ),
                CupertinoSwitch(
                  value: canDrop,
                  onChanged:
                      _ctrl.busy ? null : (v) => _ctrl.setDroppable(code, v),
                  activeTrackColor: CupertinoTheme.of(context).primaryColor,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAnalysisTab(BuildContext context) {
    final a = _ctrl.analysis;
    if (a == null) {
      return ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 40),
        children: [
          FzSection(
            title: '冲突求解',
            children: [
              const _Hint('先拉取已选课表，再拉取候选教学班，然后点击求解。'),
              FzButton(
                text: '开始求解',
                icon: CupertinoIcons.check_mark_circled_solid,
                enabled: !_ctrl.busy,
                onTap: _ctrl.runAnalysis,
              ),
            ],
          ),
          _buildReviewSection(),
        ],
      );
    }

    final unlockKeys = a.unlock.keys.toList()..sort();
    final q = _analysisSearchCtrl.text.trim().toLowerCase();
    bool classMatches(TeachingClass cls) {
      if (q.isEmpty) return true;
      final hay = '${cls.kcmc} ${cls.kcdm} ${cls.jsxm} ${cls.sksj} '
              '${_courseName(cls.kcdm)}'
          .toLowerCase();
      return hay.contains(q);
    }

    final covered = a.covered.where((x) => classMatches(x.cls)).toList();
    final coveredCodes = a.coveredCodes.entries.where((e) {
      if (q.isEmpty) return true;
      return '${_courseName(e.key)} ${e.key}'.toLowerCase().contains(q);
    }).toList()
      ..sort((x, y) => x.key.compareTo(y.key));
    final free = a.free.where((x) => classMatches(x.cls)).toList();
    final unlockFiltered = <int, List<AnalyzedClass>>{};
    for (final n in unlockKeys) {
      final list = a.unlock[n]!.where((x) => classMatches(x.cls)).toList();
      if (list.isNotEmpty) unlockFiltered[n] = list;
    }
    final unlockCount =
        unlockFiltered.values.fold<int>(0, (n, list) => n + list.length);
    final hopeless = a.hopeless.where((x) => classMatches(x.cls)).toList();
    final notOpen = a.notOpen.where((code) {
      if (q.isEmpty) return true;
      return '${_courseName(code)} $code'.toLowerCase().contains(q);
    }).toList();
    final notQueried = a.notQueried.where((code) {
      if (q.isEmpty) return true;
      return '${_courseName(code)} $code'.toLowerCase().contains(q);
    }).toList();
    final matchedClassCount =
        covered.length + free.length + unlockCount + hopeless.length;
    final matchedCodeCount =
        coveredCodes.length + notOpen.length + notQueried.length;

    final meaningfulSubsets = a.subsets
        .where((s) => s.drop.isNotEmpty && s.newlyCodes.isNotEmpty)
        .toList()
      ..sort((x, y) {
        final c = x.drop.length.compareTo(y.drop.length);
        return c != 0 ? c : x.drop.join().compareTo(y.drop.join());
      });
    final plans = a.plans.take(30).toList();

    return ListView(
      padding: const EdgeInsets.only(top: 4, bottom: 40),
      children: [
        FzSection(
          title: '搜索备选课程',
          children: [
            FzTextField(
              label: '',
              controller: _analysisSearchCtrl,
              placeholder: '课程名 / 课程号 / 教师 / 上课时间',
              onChanged: (_) => setState(() {}),
              suffix: q.isEmpty
                  ? null
                  : CupertinoButton(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(28, 28),
                      onPressed: () {
                        _analysisSearchCtrl.clear();
                        setState(() {});
                      },
                      child: const Icon(CupertinoIcons.clear_thick_circled,
                          size: 18, color: CupertinoColors.secondaryLabel),
                    ),
            ),
            if (q.isNotEmpty)
              Text(
                matchedClassCount + matchedCodeCount == 0
                    ? '没有匹配「${_analysisSearchCtrl.text.trim()}」的备选课程'
                    : '匹配 $matchedClassCount 个教学班'
                        '${matchedCodeCount > 0 ? '、$matchedCodeCount 门未开/未查询课程' : ''}',
                style: const TextStyle(
                  fontSize: 12,
                  color: CupertinoColors.secondaryLabel,
                ),
              ),
          ],
        ),
        FzSection(
          title: '概览 · ${_ctrl.semesterLabel}',
          children: [
            FzButton(
              text: _ctrl.busy ? '处理中…' : '重新求解',
              icon: CupertinoIcons.arrow_clockwise,
              enabled: !_ctrl.busy,
              onTap: _ctrl.runAnalysis,
            ),
            _kv('基础学分',
                '${_fmt(a.baseCredits)}（${a.droppable.length} 门可退 / ${a.fixed.length} 门固定）'),
            _kv('候选教学班',
                '${a.queriedClassCount} 个（${_ctrl.queriedCandidateCount}/${_ctrl.candidatePool.length} 门已查询）'),
            _kv('求解时间', _fmtStamp(a.at)),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: _SmallAction(
                    text: '仅必修固定',
                    onTap: _ctrl.busy ? null : _ctrl.markOnlyRequiredFixed,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _SmallAction(
                    text: '非必修可退',
                    onTap: _ctrl.busy ? null : _ctrl.markNonRequiredDroppable,
                  ),
                ),
              ],
            ),
          ],
        ),
        _buildReviewSection(),
        FzSection(
          title:
              '已覆盖（${q.isEmpty ? a.covered.length + a.coveredCodes.length : '${covered.length + coveredCodes.length}/${a.covered.length + a.coveredCodes.length}'}）',
          children: [
            if (covered.isEmpty && coveredCodes.isEmpty)
              _Hint(q.isEmpty ? '没有已由已选上位课程覆盖的候选课程。' : '没有匹配的已覆盖课程。')
            else ...[
              for (final x in covered)
                _buildClassTile(
                  x.cls,
                  status: '已覆盖',
                  color: CupertinoColors.systemBlue,
                  coveredByName: x.coveredBy.map(_courseName).toList(),
                ),
              for (final e in coveredCodes)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    '${_courseName(e.key)}（${e.key}） ← '
                    '${e.value.map(_courseName).join('、')}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: CupertinoColors.systemBlue,
                      height: 1.35,
                    ),
                  ),
                ),
            ],
          ],
        ),
        FzSection(
          title:
              '① 不退即可选（${q.isEmpty ? a.free.length : '${free.length}/${a.free.length}'}）',
          children: [
            if (free.isEmpty)
              _Hint(q.isEmpty ? '当前不退任何课也没有可直接选的教学班。' : '没有匹配的「不退即可选」教学班。')
            else
              for (final x in free)
                _buildClassTile(
                  x.cls,
                  status: '可选',
                  color: CupertinoColors.systemGreen,
                  coveredSelectedNames:
                      x.coveredSelected.map(_courseName).toList(),
                ),
          ],
        ),
        FzSection(
          title:
              '② 退课解锁（${q.isEmpty ? unlockCount : '$unlockCount/${unlockKeys.fold<int>(0, (n, k) => n + a.unlock[k]!.length)}'}）',
          children: [
            if (unlockFiltered.isEmpty)
              _Hint(q.isEmpty ? '没有可通过退课解锁的教学班。' : '没有匹配的「退课解锁」教学班。')
            else
              for (final n in unlockFiltered.keys)
                for (final x in unlockFiltered[n]!)
                  _buildClassTile(
                    x.cls,
                    status: '退 $n 门',
                    color: CupertinoColors.systemOrange,
                    needDropNames: x.needDrop.map(_courseName).toList(),
                    coveredSelectedNames:
                        x.coveredSelected.map(_courseName).toList(),
                  ),
          ],
        ),
        FzSection(
          title:
              '③ 撞必修无解（${q.isEmpty ? hopeless.length : '${hopeless.length}/${a.hopeless.length}'}）',
          children: [
            if (hopeless.isEmpty)
              _Hint(q.isEmpty ? '没有被固定课程卡死的教学班。' : '没有匹配的「撞必修无解」教学班。')
            else
              for (final x in hopeless)
                _buildClassTile(
                  x.cls,
                  status: '撞必修',
                  color: CupertinoColors.systemRed,
                  needDropNames: x.needDrop.map(_courseName).toList(),
                  fixedNames: x.blockedByFixed.map(_courseName).toList(),
                  coveredSelectedNames:
                      x.coveredSelected.map(_courseName).toList(),
                ),
          ],
        ),
        FzSection(
          title: '④ 本学期不开 / 未查询',
          children: [
            if (q.isNotEmpty && notOpen.isEmpty && notQueried.isEmpty)
              const _Hint('没有匹配的未开/未查询课程。')
            else ...[
              _wrapCodes(
                  q.isEmpty
                      ? '本学期不开（${notOpen.length}）'
                      : '本学期不开（匹配 ${notOpen.length}/${a.notOpen.length}）',
                  notOpen,
                  CupertinoColors.secondaryLabel),
              const SizedBox(height: 6),
              _wrapCodes(
                  q.isEmpty
                      ? '尚未查询（${notQueried.length}）'
                      : '尚未查询（匹配 ${notQueried.length}/${a.notQueried.length}）',
                  notQueried,
                  CupertinoColors.systemOrange),
            ],
          ],
        ),
        FzSection(
          title: '解锁贡献（退一门能解锁什么）',
          children: [
            if (a.droppable.isEmpty)
              const _Hint('没有标记为「可退」的已选课程。')
            else
              for (final d in a.droppable)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 4,
                        child: Text(
                          _courseName(d),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4),
                        child: Icon(CupertinoIcons.arrow_right,
                            size: 12, color: CupertinoColors.secondaryLabel),
                      ),
                      Expanded(
                        flex: 5,
                        child: Text(
                          (a.contribution[d] ?? const <String>[]).isEmpty
                              ? '—'
                              : (a.contribution[d]!).map(_courseName).join('、'),
                          style: TextStyle(
                            fontSize: 13,
                            color:
                                (a.contribution[d] ?? const <String>[]).isEmpty
                                    ? CupertinoColors.secondaryLabel
                                    : CupertinoTheme.of(context).primaryColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
          ],
        ),
        FzSection(
          title: '退课组合（相对少退一门才新增的解锁）',
          children: [
            if (meaningfulSubsets.isEmpty)
              const _Hint('没有需要组合退多门才能解锁的课程。')
            else
              for (final s in meaningfulSubsets)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '退 ${s.drop.length} 门：${s.drop.map(_courseName).join(' + ')}',
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '解锁 ${s.unlockedCodes.map(_courseName).join('、')}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      if (s.newlyCodes.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            '其中新增：${s.newlyCodes.map(_courseName).join('、')}',
                            style: TextStyle(
                              fontSize: 12,
                              color: CupertinoColors.systemOrange
                                  .resolveFrom(context),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
          ],
        ),
        FzSection(
          title: '学分账（基础 ${_fmt(a.baseCredits)} 学分）',
          children: [
            if (plans.isEmpty)
              const _Hint('缺少候选课程学分数据，无法生成学分账。')
            else
              for (final p in plans) _buildPlanRow(p, a.baseCredits),
            if (a.plans.length > plans.length)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '共 ${a.plans.length} 条，仅显示前 ${plans.length} 条',
                  style: const TextStyle(
                    fontSize: 12,
                    color: CupertinoColors.secondaryLabel,
                  ),
                ),
              ),
          ],
        ),
        const FzSection(
          title: '提醒',
          children: [
            _Hint('结果基于已拉取课表与候选教学班静态求解，不包含教务系统的实时余量与选课规则；'
                '本工具不会自动提交选课或退课，请在教务系统自行操作。'),
          ],
        ),
      ],
    );
  }

  Widget _buildPlanRow(CreditPlan p, double base) {
    final delta = p.total - base;
    final deltaText = '${delta >= 0 ? '+' : ''}${_fmt(delta)}';
    final color = delta >= 0
        ? CupertinoColors.systemGreen.resolveFrom(context)
        : CupertinoColors.systemRed.resolveFrom(context);
    final name = _courseName(p.kcdm);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: p.jsxm.trim().isEmpty
          ? null
          : () => unawaited(_openCourseReviews(
                courseName: name,
                rawTeachers: p.jsxm,
              )),
      onSecondaryTap: p.jsxm.trim().isEmpty
          ? null
          : () => unawaited(_openCourseReviews(
                courseName: name,
                rawTeachers: p.jsxm,
              )),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '选 $name${p.jsxm.isEmpty ? '' : '（${p.jsxm}）'}',
                    style: const TextStyle(fontSize: 13),
                  ),
                  if (p.drop.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '退 ${p.drop.map(_courseName).join(' + ')}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: CupertinoColors.secondaryLabel,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${_fmt(p.total)} 学分',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 6),
            Text(deltaText, style: TextStyle(fontSize: 12, color: color)),
          ],
        ),
      ),
    );
  }

  Widget _buildClassTile(
    TeachingClass cls, {
    required String status,
    required CupertinoDynamicColor color,
    List<String> needDropNames = const [],
    List<String> fixedNames = const [],
    List<String> coveredByName = const [],
    List<String> coveredSelectedNames = const [],
  }) {
    final review = _ctrl.reviewForTeacher(cls.jsxm);
    final teacherQuery = _firstTeacherName(cls.jsxm);
    final courseName = cls.kcmc.isEmpty ? _courseName(cls.kcdm) : cls.kcmc;
    final hasTeachers = cls.jsxm.trim().isNotEmpty;
    final rs = cls.rs.trim();
    final rsColor = cls.overCapacity
        ? CupertinoColors.systemRed
        : (cls.full
            ? CupertinoColors.systemOrange
            : CupertinoColors.systemGreen);
    final meta = <String>[
      if (cls.jxfs.trim().isNotEmpty) cls.jxfs.trim(),
      if (cls.zxs.trim().isNotEmpty) '${cls.zxs.trim()} 学时',
      if (cls.restricted) '限 ${cls.mxdx.trim()}',
      if (cls.online) '在线',
    ];
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: hasTeachers
          ? () => unawaited(_openCourseReviews(
                courseName: courseName,
                rawTeachers: cls.jsxm,
              ))
          : null,
      onSecondaryTap: hasTeachers
          ? () => unawaited(_openCourseReviews(
                courseName: courseName,
                rawTeachers: cls.jsxm,
              ))
          : null,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: BoxDecoration(
          color: CupertinoColors.systemBackground.resolveFrom(context),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: CupertinoColors.separator.resolveFrom(context),
            width: 0.5,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    '$courseName · ${cls.kcdm}',
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 6),
                _pill(status, color),
              ],
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '教师：${cls.jsxm.trim().isEmpty ? '—' : cls.jsxm.trim()}',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                if (review != null)
                  GestureDetector(
                    onTap: () => unawaited(_openCourseReviews(
                      courseName: courseName,
                      rawTeachers: cls.jsxm,
                    )),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: _ratingColor(review.rating)
                            .resolveFrom(context)
                            .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(CupertinoIcons.star_fill,
                              size: 10,
                              color: _ratingColor(review.rating)
                                  .resolveFrom(context)),
                          const SizedBox(width: 2),
                          Text(
                            review.ratingText,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: _ratingColor(review.rating)
                                  .resolveFrom(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (teacherQuery.isNotEmpty)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unawaited(_openCourseReviews(
                      courseName: courseName,
                      rawTeachers: cls.jsxm,
                    )),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: CupertinoColors.systemBlue
                            .resolveFrom(context)
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(CupertinoIcons.star,
                              size: 11,
                              color: CupertinoColors.systemBlue
                                  .resolveFrom(context)),
                          const SizedBox(width: 2),
                          Text(
                            '查看评价',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: CupertinoColors.systemBlue
                                  .resolveFrom(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            if (cls.sksj.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text('时间 ${_plainSksj(cls.sksj)}',
                    style: const TextStyle(fontSize: 12)),
              ),
            if (cls.xxq.trim().isNotEmpty && cls.xxq.trim() != 'null')
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '校区 ${cls.xxq.trim()}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: CupertinoColors.secondaryLabel,
                  ),
                ),
              ),
            if (rs.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '容量：$rs',
                  style: TextStyle(
                    fontSize: 12,
                    color: rsColor.resolveFrom(context),
                  ),
                ),
              ),
            if (meta.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  meta.join(' · '),
                  style: const TextStyle(
                    fontSize: 12,
                    color: CupertinoColors.secondaryLabel,
                  ),
                ),
              ),
            if (needDropNames.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '需退：${needDropNames.join('、')}',
                  style: TextStyle(
                    fontSize: 12,
                    color: CupertinoColors.systemOrange.resolveFrom(context),
                  ),
                ),
              ),
            if (fixedNames.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '被固定课程阻挡：${fixedNames.join('、')}',
                  style: TextStyle(
                    fontSize: 12,
                    color: CupertinoColors.systemRed.resolveFrom(context),
                  ),
                ),
              ),
            if (coveredByName.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '已由已选课程覆盖：${coveredByName.join('、')}（无需再选）',
                  style: TextStyle(
                    fontSize: 12,
                    color: CupertinoColors.systemBlue.resolveFrom(context),
                  ),
                ),
              ),
            if (coveredSelectedNames.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '可覆盖已选课程：${coveredSelectedNames.join('、')}'
                  '（退课后按覆盖关系替代，需按学校流程申请免修）',
                  style: TextStyle(
                    fontSize: 12,
                    color: CupertinoColors.systemBlue.resolveFrom(context),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _wrapCodes(String label, List<String> codes, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            color: CupertinoColors.secondaryLabel,
          ),
        ),
        const SizedBox(height: 4),
        if (codes.isEmpty)
          Text('无', style: TextStyle(fontSize: 12, color: color))
        else
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final code in codes)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color:
                        CupertinoColors.systemBackground.resolveFrom(context),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: CupertinoColors.separator.resolveFrom(context),
                      width: 0.5,
                    ),
                  ),
                  child: Text(
                    _courseName(code),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildReviewSection() {
    final book = _ctrl.reviews;
    final q = _reviewCtrl.text.trim();
    final results = book?.search(q) ?? const <TeacherReview>[];
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);
    return FzSection(
      title: '教师评价',
      children: [
        FzTextField(
          label: '搜索教师评价（离线内置 ${book?.teachers.length ?? 0} 位教师）',
          controller: _reviewCtrl,
          placeholder: '教师姓名 / 院系 / 课程',
          onChanged: (_) => setState(() {}),
          onSubmitted: (value) {
            final q = value.trim();
            if (q.isEmpty) return;
            FocusScope.of(context).unfocus();
            unawaited(_openCourseReviews(courseName: q, rawTeachers: q));
          },
          suffix: q.isEmpty
              ? null
              : CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(28, 28),
                  onPressed: () {
                    _reviewCtrl.clear();
                    setState(() {});
                  },
                  child: const Icon(CupertinoIcons.clear_thick_circled,
                      size: 18, color: CupertinoColors.secondaryLabel),
                ),
        ),
        const _Hint('长按或右键课程卡片可直接查看任课教师评价，离线未收录会自动在线获取；输入教师姓名提交也可在线查询。'),
        if (q.isNotEmpty && results.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 2),
            child: _SmallAction(
              text: '在线查询「$q」的查老师评价',
              onTap: () => unawaited(
                _openCourseReviews(courseName: q, rawTeachers: q),
              ),
            ),
          ),
        if (q.isEmpty) ...[
          if (book == null)
            const _Hint('教师评价数据未加载。')
          else if (book.teachers.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 6),
              child: Text(
                '来源：${book.source} · 点击教师查看完整评价',
                style: TextStyle(fontSize: 11, color: secondary),
              ),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final r in book.teachers) _buildTeacherChip(r)],
            ),
          ],
        ] else if (book == null)
          const _Hint('教师评价数据未加载。')
        else if (results.isEmpty)
          _Hint('没有匹配「$q」的教师，可尝试搜姓名、院系或课程名。')
        else ...[
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 6),
            child: Text(
              '来源：${book.source} · 匹配 ${results.length}/${book.teachers.length} 位',
              style: TextStyle(fontSize: 11, color: secondary),
            ),
          ),
          for (final r in results)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _ReviewCard(review: r),
            ),
        ],
        const SizedBox(height: 8),
        _ReviewSitesCard(
          query: q,
          onOpen: _openSite,
          onSync: _syncReviewSites,
          onOpenScripts: _openReviewScripts,
        ),
      ],
    );
  }

  Widget _buildTeacherChip(TeacherReview r) {
    final color = _ratingColor(r.rating).resolveFrom(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => unawaited(
        _openCourseReviews(courseName: r.name, rawTeachers: r.name),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              r.name,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 4),
            Text(
              r.ratingText,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _courseName(String code) {
    for (final s in _ctrl.selected) {
      if (s.kcdm == code && s.kcmc.trim().isNotEmpty) return s.kcmc;
    }
    final catalog = _ctrl.catalog;
    if (catalog != null) {
      final name = catalog.nameForCode(code);
      if (name.trim().isNotEmpty && name.trim() != code) return name.trim();
    }
    final classes = _ctrl.queried[code];
    if (classes != null &&
        classes.isNotEmpty &&
        classes.first.kcmc.trim().isNotEmpty) {
      return classes.first.kcmc;
    }
    return code;
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          color: CupertinoColors.secondaryLabel,
        ),
      ),
    );
  }
}

class _SmallAction extends StatelessWidget {
  const _SmallAction({required this.text, required this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return CupertinoButton(
      padding: const EdgeInsets.symmetric(vertical: 8),
      color: CupertinoColors.systemGrey5.resolveFrom(context),
      disabledColor: CupertinoColors.systemGrey6.resolveFrom(context),
      onPressed: onTap,
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: enabled
              ? CupertinoTheme.of(context).primaryColor
              : CupertinoColors.tertiaryLabel.resolveFrom(context),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.color);

  final String text;
  final CupertinoDynamicColor color;

  @override
  Widget build(BuildContext context) {
    final c = color.resolveFrom(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c),
      ),
    );
  }
}

Widget _pill(String text, CupertinoDynamicColor color) => _Pill(text, color);

Widget _kv(String k, String v) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            k,
            style: const TextStyle(
              fontSize: 12,
              color: CupertinoColors.secondaryLabel,
            ),
          ),
        ),
        Expanded(
          child: Text(v, style: const TextStyle(fontSize: 12)),
        ),
      ],
    ),
  );
}

CupertinoDynamicColor _ratingColor(double rating) {
  if (rating >= 9) return CupertinoColors.systemGreen;
  if (rating >= 8) return CupertinoColors.systemOrange;
  return CupertinoColors.systemRed;
}

String _fmt(double v) {
  final s = v.toStringAsFixed(2);
  if (s.endsWith('00')) return v.toStringAsFixed(1);
  if (s.endsWith('0')) return s.substring(0, s.length - 1);
  return s;
}

String _fmtStamp(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

String _plainSksj(String raw) => raw
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '；')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String _plainSkdd(String raw) {
  final parts = <String>[];
  for (final seg in raw.split(RegExp(r'<br\s*/?>|\n', caseSensitive: false))) {
    final t = seg.trim();
    if (t.isNotEmpty && !parts.contains(t)) parts.add(t);
  }
  return parts.join(' / ');
}

String _firstTeacherName(String raw) {
  final cleaned = raw.replaceAll(RegExp(r'[\(（][^\)）]*[\)）]'), ' ').trim();
  if (cleaned.isEmpty) return '';
  final first = cleaned.split(RegExp(r'[,，、/;；]+')).first.trim();
  return first;
}

CupertinoDynamicColor _planCategoryColor(PlanCategory category) {
  switch (category) {
    case PlanCategory.main:
      return CupertinoColors.systemBlue;
    case PlanCategory.minorDegree:
      return CupertinoColors.systemPurple;
    case PlanCategory.minor:
      return CupertinoColors.systemTeal;
    case PlanCategory.microMinor:
      return CupertinoColors.systemOrange;
    case PlanCategory.transfer:
      return CupertinoColors.systemRed;
  }
}

class _PlanRow extends StatelessWidget {
  const _PlanRow({
    required this.plan,
    required this.value,
    required this.onChanged,
    required this.onOpen,
  });

  final TrainingPlan plan;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);
    final accent = CupertinoTheme.of(context).primaryColor;
    final courseLabel = plan.courses.isEmpty
        ? ''
        : (plan.hasSelectableCourses
            ? '${plan.courses.length} 门课程'
            : '${plan.courses.length} 条课程信息');
    final metaParts = <String>[
      if (courseLabel.isNotEmpty) courseLabel,
      if (plan.grade.isNotEmpty) plan.grade,
      if (plan.major.isNotEmpty) plan.major,
    ];
    final meta = metaParts.join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onOpen,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${plan.name}${plan.badge.isEmpty ? '' : ' · ${plan.badge}'}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    meta,
                    style: TextStyle(fontSize: 11, color: secondary),
                  ),
                  if (plan.description.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        plan.description,
                        style: TextStyle(
                          fontSize: 11,
                          color: secondary,
                          height: 1.3,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      plan.requirements.isEmpty ? '查看课程清单 ›' : '查看要求与课程清单 ›',
                      style: TextStyle(
                        fontSize: 11,
                        color: accent,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: plan.category == PlanCategory.transfer &&
                    !plan.hasSelectableCourses
                ? ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 116),
                    child: Text(
                      '课程代码缺失，请咨询相关负责人',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.25,
                        color: secondary,
                      ),
                    ),
                  )
                : CupertinoSwitch(
                    value: plan.hasSelectableCourses ? value : false,
                    onChanged: plan.hasSelectableCourses ? onChanged : null,
                    activeTrackColor: accent,
                  ),
          ),
        ],
      ),
    );
  }
}

class _OnlineTeacherReviewEntry extends StatefulWidget {
  const _OnlineTeacherReviewEntry({
    super.key,
    required this.name,
    required this.onOpenWeb,
  });

  final String name;
  final VoidCallback onOpenWeb;

  @override
  State<_OnlineTeacherReviewEntry> createState() =>
      _OnlineTeacherReviewEntryState();
}

class _OnlineTeacherReviewEntryState extends State<_OnlineTeacherReviewEntry> {
  final SelectionController _ctrl = SelectionController.instance;
  TeacherReview? _review;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    final cached = _ctrl.onlineReviewForTeacher(widget.name);
    if (cached != null) {
      _review = cached;
    } else {
      _loading = true;
      Future.microtask(() => _fetchNow());
    }
  }

  Future<void> _fetchNow({bool refresh = false}) async {
    final result =
        await _ctrl.fetchOnlineTeacherReview(widget.name, refresh: refresh);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _review = result;
      _error = result == null
          ? (_ctrl.onlineReviewErrorFor(widget.name) ?? '在线获取评价失败')
          : null;
    });
  }

  void _retry({bool refresh = false}) {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    unawaited(_fetchNow(refresh: refresh));
  }

  @override
  Widget build(BuildContext context) {
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);
    final review = _review;
    if (review != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ReviewCard(review: review, initiallyExpanded: true),
          if (_loading)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  CupertinoActivityIndicator(radius: 7),
                  const SizedBox(width: 8),
                  const Text('正在刷新在线评价…', style: TextStyle(fontSize: 11)),
                ],
              ),
            )
          else
            Align(
              alignment: Alignment.centerRight,
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: const Size(0, 28),
                onPressed: () => _retry(refresh: true),
                child: const Text('刷新在线评价', style: TextStyle(fontSize: 12)),
              ),
            ),
        ],
      );
    }
    if (_loading) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: CupertinoColors.secondarySystemBackground.resolveFrom(context),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            CupertinoActivityIndicator(radius: 9),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.name,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '正在从查老师自动获取评价…',
                    style: TextStyle(fontSize: 11, color: secondary),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: CupertinoColors.secondarySystemBackground.resolveFrom(context),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.name,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 3),
          Text(
            _error ?? '在线未找到该教师的评价',
            style: TextStyle(fontSize: 12, color: secondary, height: 1.35),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              CupertinoButton(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: const Size(0, 30),
                onPressed: () => _retry(),
                child: const Text('重试', style: TextStyle(fontSize: 12)),
              ),
              CupertinoButton(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: const Size(0, 30),
                onPressed: widget.onOpenWeb,
                child: const Text('网页查评价', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReviewSitesCard extends StatelessWidget {
  const _ReviewSitesCard({
    required this.query,
    this.teacherId,
    required this.onOpen,
    required this.onSync,
    required this.onOpenScripts,
  });

  final String query;
  final String? teacherId;
  final void Function(TeacherReviewSite site, String? query, String? teacherId)
      onOpen;
  final Future<void> Function() onSync;
  final Future<void> Function() onOpenScripts;

  @override
  Widget build(BuildContext context) {
    final ctrl = SelectionController.instance;
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);
        final blue = CupertinoColors.systemBlue.resolveFrom(context);
        final red = CupertinoColors.systemRed.resolveFrom(context);
        final sites = ctrl.reviewSites;
        final scripts = ctrl.reviewScripts;
        final cfg = ctrl.reviewConfig;
        final meta = [
          '配置来源：${ctrl.reviewConfigOrigin}',
          if (cfg.version.isNotEmpty) '版本 ${cfg.version}',
          if (ctrl.reviewConfigFetchedAt != null)
            '同步 ${_fmtStamp(ctrl.reviewConfigFetchedAt!)}',
          '${sites.length} 个站点 / ${scripts.length} 个脚本',
        ].join(' · ');
        return Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: CupertinoColors.systemBackground.resolveFrom(context),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(CupertinoIcons.globe, size: 14, color: blue),
                  const SizedBox(width: 5),
                  const Text(
                    '查老师备选网站',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  Text(
                    '点击跳转浏览器',
                    style: TextStyle(fontSize: 10, color: secondary),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                meta,
                style: TextStyle(fontSize: 11, color: secondary, height: 1.35),
              ),
              const SizedBox(height: 2),
              Text(
                '离线内置评价未收录时，打开课程评价会自动在线获取；以下站点作为网页备用入口，站点与拉取脚本随服务端配置同步。',
                style: TextStyle(fontSize: 11, color: secondary, height: 1.35),
              ),
              if (ctrl.reviewConfigSyncing)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      CupertinoActivityIndicator(radius: 7),
                      const SizedBox(width: 8),
                      const Text(
                        '正在拉取站点与拉取脚本…',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              for (final site in sites)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onOpen(site, query, teacherId),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                site.name,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                '${site.note} · ${site.actionLabel(query: query, teacherId: teacherId)}',
                                style:
                                    TextStyle(fontSize: 11, color: secondary),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(CupertinoIcons.arrow_up_right_square,
                            size: 17, color: blue),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: _SmallAction(
                      text: ctrl.reviewConfigSyncing ? '同步中…' : '刷新配置',
                      onTap: ctrl.reviewConfigSyncing ? null : onSync,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SmallAction(
                      text: '查看脚本（${scripts.length}）',
                      onTap: onOpenScripts,
                    ),
                  ),
                ],
              ),
              if (ctrl.reviewConfigError != null &&
                  ctrl.reviewConfigError!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  ctrl.reviewConfigError!,
                  style: TextStyle(fontSize: 11, color: red, height: 1.35),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ReviewCard extends StatefulWidget {
  const _ReviewCard({required this.review, this.initiallyExpanded = false});

  final TeacherReview review;
  final bool initiallyExpanded;

  @override
  State<_ReviewCard> createState() => _ReviewCardState();
}

class _ReviewCardState extends State<_ReviewCard> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final r = widget.review;
    final ratingColor = _ratingColor(r.rating).resolveFrom(context);
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _expanded = !_expanded),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: CupertinoColors.secondarySystemBackground.resolveFrom(context),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.name,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                      if (r.dept.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            r.dept,
                            style: TextStyle(fontSize: 12, color: secondary),
                          ),
                        ),
                      if (r.source.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            r.source,
                            style: TextStyle(fontSize: 10, color: secondary),
                          ),
                        ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      r.ratingText,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: ratingColor,
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${r.rateCount} 人评分',
                          style: TextStyle(fontSize: 10, color: secondary),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          _expanded
                              ? CupertinoIcons.chevron_up
                              : CupertinoIcons.chevron_down,
                          size: 12,
                          color: secondary,
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                if (r.rollCall != null)
                  _miniTag(
                      '点名率 ${r.rollCallText}', CupertinoColors.systemOrange),
                _miniTag('评价 ${r.commentCount} 条', CupertinoColors.systemBlue),
                if (r.courses.isNotEmpty)
                  _miniTag(r.courses, CupertinoColors.systemTeal),
              ],
            ),
            if (r.summary.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  r.summary,
                  maxLines: _expanded ? null : 3,
                  overflow: _expanded ? null : TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, height: 1.4),
                ),
              ),
            if (_expanded) ...[
              if (r.highlights.isNotEmpty) ...[
                const SizedBox(height: 8),
                _bulletLines('好评', r.highlights, CupertinoColors.systemGreen),
              ],
              if (r.warnings.isNotEmpty) ...[
                const SizedBox(height: 6),
                _bulletLines('注意', r.warnings, CupertinoColors.systemRed),
              ],
              if (r.comments.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  '学生评价（${r.comments.length}）',
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                for (final c in r.comments.take(12))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(CupertinoIcons.hand_thumbsup_fill,
                                size: 10, color: secondary),
                            const SizedBox(width: 2),
                            Text('${c.likes}',
                                style:
                                    TextStyle(fontSize: 11, color: secondary)),
                            if (c.date.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: Text(c.date,
                                    style: TextStyle(
                                        fontSize: 11, color: secondary)),
                              ),
                          ],
                        ),
                        const SizedBox(height: 1),
                        Text(c.text,
                            style: const TextStyle(fontSize: 12, height: 1.4)),
                      ],
                    ),
                  ),
                if (r.comments.length > 12)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '仅显示前 12 条，共 ${r.comments.length} 条',
                      style: TextStyle(fontSize: 11, color: secondary),
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _miniTag(String text, CupertinoDynamicColor color) {
    final c = color.resolveFrom(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(text, style: TextStyle(fontSize: 11, color: c)),
    );
  }

  Widget _bulletLines(
      String title, List<String> lines, CupertinoDynamicColor color) {
    final c = color.resolveFrom(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c),
        ),
        const SizedBox(height: 2),
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 4, right: 5),
                  child: Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(line,
                      style: const TextStyle(fontSize: 12, height: 1.4)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
