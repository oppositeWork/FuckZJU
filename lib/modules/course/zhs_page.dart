import 'dart:async';

import 'package:flutter/cupertino.dart';

import 'package:fuckzju/modules/common/ui.dart';
import 'package:fuckzju/modules/course/zhs_ai_settings_page.dart';
import 'package:fuckzju/modules/course/zhs_controller.dart';
import 'package:fuckzju/modules/course/zhs_models.dart';

/// 智慧树自动刷课页面（对齐 fuckZHS 全部功能）。
class ZhsPage extends StatefulWidget {
  const ZhsPage({super.key});

  @override
  State<ZhsPage> createState() => _ZhsPageState();
}

class _ZhsPageState extends State<ZhsPage> {
  final ZhsController _ctrl = ZhsController.instance;

  final TextEditingController _label = TextEditingController();
  final TextEditingController _username = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _speed = TextEditingController();
  final TextEditingController _endThreshold = TextEditingController();
  final TextEditingController _limit = TextEditingController();
  final TextEditingController _aiCourseId = TextEditingController();
  final TextEditingController _aiClassId = TextEditingController();
  final TextEditingController _pushplusToken = TextEditingController();
  final TextEditingController _barkToken = TextEditingController();

  bool _saveCookies = true;
  bool _aiEnabled = false;
  bool _useZhidaoAi = true;
  bool _pptProvide = true;
  bool _noExam = false;
  bool _pushplusEnable = false;
  bool _barkEnable = false;

  int _loadedIndex = -1;
  int _seenAiDetectTick = 0;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loading = true;
    _ctrl.init().then((_) {
      if (!mounted) return;
      _loading = false;
      setState(_loadFields);
      if (_ctrl.isLoggedIn &&
          _aiEnabled &&
          (_aiCourseId.text.trim().isEmpty || _aiClassId.text.trim().isEmpty)) {
        unawaited(_ctrl.fetchAiCourses());
      }
    });
  }

  void _loadFields() {
    final acc = _ctrl.account;
    _loadedIndex = _ctrl.activeIndex;
    _seenAiDetectTick = _ctrl.aiDetectTick;
    _label.text = acc.label;
    _username.text = acc.username;
    _password.text = acc.password;
    _saveCookies = acc.saveCookies;
    final cfg = acc.config;
    _speed.text = cfg.speed?.toString() ?? '';
    _endThreshold.text = '${cfg.endThreshold}';
    _limit.text = '${cfg.limitMinutes}';
    final ai = cfg.ai;
    _aiEnabled = ai.enabled;
    _useZhidaoAi = ai.useZhidaoAi;
    _pptProvide = ai.pptProvideToAi;
    _aiCourseId.text = acc.aiCourseId;
    _aiClassId.text = acc.aiClassId;
    _noExam = acc.noExam;
    final push = cfg.push;
    _pushplusEnable = push.pushplusEnable;
    _pushplusToken.text = push.pushplusToken;
    _barkEnable = push.barkEnable;
    _barkToken.text = push.barkToken;
  }

  ZhsAccount _applyFields() {
    final acc = _ctrl.account;
    acc.label = _label.text.trim().isEmpty ? '账号' : _label.text.trim();
    acc.username = _username.text.trim();
    acc.password = _password.text;
    acc.saveCookies = _saveCookies;
    final cfg = acc.config;
    final speed = double.tryParse(_speed.text.trim());
    cfg.speed = (speed == null || speed <= 0) ? null : speed;
    cfg.endThreshold =
        double.tryParse(_endThreshold.text.trim()) ?? 0.91;
    cfg.limitMinutes = int.tryParse(_limit.text.trim()) ?? 0;
    final ai = cfg.ai;
    ai.enabled = _aiEnabled;
    ai.useZhidaoAi = _useZhidaoAi;
    ai.pptProvideToAi = _pptProvide;
    acc.aiCourseId = _aiCourseId.text.trim();
    acc.aiClassId = _aiClassId.text.trim();
    acc.noExam = _noExam;
    final push = cfg.push;
    push.pushplusEnable = _pushplusEnable;
    push.pushplusToken = _pushplusToken.text.trim();
    push.barkEnable = _barkEnable;
    push.barkToken = _barkToken.text.trim();
    unawaited(_ctrl.persist());
    return acc;
  }

  void _syncAiFields() {
    final acc = _ctrl.account;
    if (_aiCourseId.text.trim() != acc.aiCourseId ||
        _aiClassId.text.trim() != acc.aiClassId) {
      _aiCourseId.text = acc.aiCourseId;
      _aiClassId.text = acc.aiClassId;
    }
  }

  void _applyDetectedCourse(ZhsAiCourse c) {
    _aiCourseId.text = '${c.courseId}';
    _aiClassId.text = '${c.classId}';
    _applyFields();
    setState(() {});
  }

  Future<void> _detectAiCourses() async {
    _applyFields();
    await _ctrl.fetchAiCourses();
    if (!mounted) return;
    _syncAiFields();
    final list = _ctrl.aiCourses;
    if (list.length <= 1) return;
    final picked = await showCupertinoModalPopup<ZhsAiCourse>(
      context: context,
      builder: (ctx) {
        return CupertinoActionSheet(
          title: const Text('选择 AI 课程'),
          message: const Text('检测到多门 AI 课程，点击填入课程 ID 与班级 ID'),
          actions: [
            for (final c in list)
              CupertinoActionSheetAction(
                onPressed: () => Navigator.of(ctx).pop(c),
                child: Text(
                  '${c.name}\n${c.courseId} / ${c.classId}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 15),
                ),
              ),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    _applyDetectedCourse(picked);
  }

  @override
  void dispose() {
    for (final c in [
      _label, _username, _password, _speed, _endThreshold, _limit,
      _aiCourseId, _aiClassId, _pushplusToken, _barkToken,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _showAccountSheet() async {
    final actions = <CupertinoActionSheetAction>[];
    for (var i = 0; i < _ctrl.accounts.length; i++) {
      final a = _ctrl.accounts[i];
      actions.add(CupertinoActionSheetAction(
        isDefaultAction: i == _ctrl.activeIndex,
        onPressed: () {
          Navigator.of(context).pop();
          if (i != _ctrl.activeIndex) {
            _applyFields();
            _ctrl.setActive(i);
            setState(_loadFields);
          }
        },
        child: Text(
            '${i == _ctrl.activeIndex ? '✓ ' : ''}${a.label}${a.username.isNotEmpty ? ' (${a.username})' : ''}'),
      ));
    }
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('切换智慧树账号'),
        message: const Text('每个账号独立保存登录状态与刷课设置'),
        actions: [
          ...actions,
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(ctx).pop();
              _applyFields();
              _ctrl.addAccount();
              setState(_loadFields);
            },
            child: const Text('添加账号'),
          ),
          if (_ctrl.accounts.length > 1)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.of(ctx).pop();
                _ctrl.removeAccount(_ctrl.activeIndex);
                setState(_loadFields);
              },
              child: const Text('删除当前账号'),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          child: const Text('取消'),
          onPressed: () => Navigator.of(ctx).pop(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('智慧树刷课'),
      ),
      child: _loading
          ? const Center(child: CupertinoActivityIndicator())
          : ListenableBuilder(
              listenable: _ctrl,
              builder: (context, _) {
                if (_loadedIndex != _ctrl.activeIndex &&
                    !_ctrl.running &&
                    !_ctrl.loggingIn) {
                  WidgetsBinding.instance
                      .addPostFrameCallback((_) => _loadFields());
                }
                if (_seenAiDetectTick != _ctrl.aiDetectTick) {
                  _seenAiDetectTick = _ctrl.aiDetectTick;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _syncAiFields();
                  });
                }
                return ListView(
                  padding: const EdgeInsets.only(top: 8, bottom: 40),
                  children: [
                    _buildAccountSection(context),
                    _buildLoginSection(context),
                    _buildRunSection(context),
                    _buildParamsSection(),
                    _buildCoursesSection(context),
                    _buildAiSection(context),
                    _buildPushSection(context),
                    _buildLogsSection(),
                  ],
                );
              },
            ),
    );
  }

  Widget _buildAccountSection(BuildContext context) {
    final acc = _ctrl.account;
    return FzSection(
      title: '账号管理',
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_ctrl.activeIndex + 1}/${_ctrl.accounts.length} · ${acc.label}',
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '状态：${_ctrl.statusText}${acc.cookies.isNotEmpty ? ' · 已保存 Cookie' : ''}',
                    style: TextStyle(
                      fontSize: 12,
                      color: acc.cookies.isNotEmpty
                          ? CupertinoColors.systemGreen.resolveFrom(context)
                          : CupertinoColors.secondaryLabel.resolveFrom(context),
                    ),
                  ),
                ],
              ),
            ),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              onPressed: (_ctrl.running || _ctrl.loggingIn)
                  ? null
                  : () {
                      _applyFields();
                      _showAccountSheet();
                    },
              child: const Text('切换 / 管理'),
            ),
          ],
        ),
        FzTextField(
          label: '备注名',
          controller: _label,
          placeholder: '账号备注',
          onChanged: (_) => _applyFields(),
        ),
      ],
    );
  }

  Widget _buildLoginSection(BuildContext context) {
    return FzSection(
      title: '登录智慧树',
      children: [
        FzTextField(
          label: '智慧树账号（手机号）',
          controller: _username,
          placeholder: '手机号',
          keyboardType: TextInputType.phone,
          onChanged: (_) => _applyFields(),
        ),
        FzTextField(
          label: '密码',
          controller: _password,
          placeholder: '密码',
          obscureText: true,
          onChanged: (_) => _applyFields(),
        ),
        FzSwitchRow(
          label: '保存登录 Cookie',
          subtitle: '下次无需重新登录',
          value: _saveCookies,
          onChanged: (v) {
            setState(() {
              _saveCookies = v;
              _applyFields();
            });
          },
        ),
        Row(
          children: [
            Expanded(
              child: FzButton(
                text: _ctrl.loggingIn ? '登录中…' : '密码登录',
                enabled: !_ctrl.loggingIn && !_ctrl.running,
                onTap: () {
                  _applyFields();
                  _ctrl.loginWithPassword();
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FzButton(
                text: '扫码登录',
                color: CupertinoColors.systemTeal.resolveFrom(context),
                enabled: !_ctrl.loggingIn && !_ctrl.running,
                onTap: () {
                  _applyFields();
                  _ctrl.loginWithQr();
                },
              ),
            ),
          ],
        ),
        FzButton(
          text: '网页登录（可过滑块验证）',
          color: CupertinoColors.systemIndigo.resolveFrom(context),
          enabled: !_ctrl.loggingIn && !_ctrl.running,
          onTap: () {
            _applyFields();
            _ctrl.loginWithWeb();
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            '智慧树已启用滑块验证，密码登录可能无法直接使用；网页登录会打开智慧树官方登录页，'
            '完成后自动获取 Cookie。',
            style: TextStyle(
              fontSize: 12,
              color: CupertinoColors.secondaryLabel.resolveFrom(context),
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: FzButton(
                text: '校验登录状态',
                color: CupertinoColors.systemGrey.resolveFrom(context),
                enabled: !_ctrl.loggingIn && !_ctrl.running && !_ctrl.fetching,
                onTap: () {
                  _applyFields();
                  _ctrl.verifyLogin();
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FzButton(
                text: '退出登录',
                color: CupertinoColors.systemRed.resolveFrom(context),
                enabled: !_ctrl.loggingIn && !_ctrl.running,
                onTap: () async {
                  await _ctrl.logout();
                  if (mounted) setState(_loadFields);
                },
              ),
            ),
          ],
        ),
        if (_ctrl.loggingIn && _ctrl.qrStatus.isNotEmpty) ...[
          const SizedBox(height: 8),
          Center(
            child: Container(
              width: 220,
              height: 220,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: CupertinoColors.white,
                borderRadius: BorderRadius.circular(12),
              ),
              child: _ctrl.qrImage != null
                  ? Image.memory(_ctrl.qrImage!,
                      width: 204, height: 204, gaplessPlayback: true)
                  : const Center(child: CupertinoActivityIndicator()),
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: Text(_ctrl.qrStatus, style: const TextStyle(fontSize: 13)),
          ),
          if (_ctrl.qrImage != null)
            FzButton(
              text: '取消扫码',
              color: CupertinoColors.systemGrey.resolveFrom(context),
              onTap: _ctrl.cancelQrLogin,
            ),
        ] else if (_ctrl.qrStatus.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _ctrl.qrStatus,
              style: const TextStyle(fontSize: 12),
            ),
          ),
      ],
    );
  }

  Widget _buildRunSection(BuildContext context) {
    return FzSection(
      title: '运行',
      children: [
        if (_ctrl.running) ...[
          Row(
            children: [
              const SizedBox(
                  width: 16, height: 16, child: CupertinoActivityIndicator()),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _ctrl.progressLabel ?? '任务运行中…',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              Text(
                '${(_ctrl.progressRatio * 100).toStringAsFixed(0)}%',
                style: const TextStyle(fontSize: 13),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '后台运行中，切换到其他页面不会中断',
            style: TextStyle(
              fontSize: 12,
              color: CupertinoColors.secondaryLabel.resolveFrom(context),
            ),
          ),
          const SizedBox(height: 6),
          FzButton(
            text: '停止任务',
            color: CupertinoColors.systemRed.resolveFrom(context),
            onTap: _ctrl.stop,
          ),
        ] else
          FzButton(
            text: '开始刷选中课程',
            color: CupertinoColors.systemGreen.resolveFrom(context),
            enabled: !_ctrl.loggingIn && !_ctrl.fetching,
            onTap: () {
              _applyFields();
              _ctrl.startSelectedCourses();
            },
          ),
      ],
    );
  }

  Widget _buildParamsSection() {
    return FzSection(
      title: '刷课参数',
      children: [
        FzTextField(
          label: '倍速（留空=默认：知到 1.5 / 翻转 1.25）',
          controller: _speed,
          placeholder: '如 1.5',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => _applyFields(),
        ),
        Row(
          children: [
            Expanded(
              child: FzTextField(
                label: '完成阈值（0~1）',
                controller: _endThreshold,
                placeholder: '0.91',
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => _applyFields(),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FzTextField(
                label: '时间限制（分钟，0 不限）',
                controller: _limit,
                placeholder: '0',
                keyboardType: TextInputType.number,
                onChanged: (_) => _applyFields(),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCoursesSection(BuildContext context) {
    final acc = _ctrl.account;
    return FzSection(
      title: '课程列表',
      children: [
        Row(
          children: [
            Expanded(
              child: FzButton(
                text: _ctrl.fetching ? '获取中…' : '获取课程列表',
                color: CupertinoColors.systemIndigo.resolveFrom(context),
                enabled: !_ctrl.fetching && !_ctrl.running && !_ctrl.loggingIn,
                onTap: () {
                  _applyFields();
                  _ctrl.fetchCourses();
                },
              ),
            ),
            const SizedBox(width: 8),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              onPressed: _ctrl.running
                  ? null
                  : () => _ctrl.selectAllCourses(
                      acc.courses.any((c) => !c.selected)),
              child: Text(
                acc.courses.any((c) => !c.selected) ? '全选' : '全不选',
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
        if (acc.courses.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '登录后点击「获取课程列表」，勾选需要刷的课程',
              style: TextStyle(
                fontSize: 12,
                color: CupertinoColors.tertiaryLabel.resolveFrom(context),
              ),
            ),
          ),
        for (final c in acc.courses)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                CupertinoCheckbox(
                  value: c.selected,
                  onChanged: _ctrl.running
                      ? null
                      : (v) => _ctrl.toggleCourse(c, v ?? false),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c.name, style: const TextStyle(fontSize: 14)),
                      Text(
                        '${c.kind == 'zhidao' ? '知到' : '翻转'} · ${c.id}',
                        style: TextStyle(
                          fontSize: 11,
                          color: CupertinoColors.secondaryLabel
                              .resolveFrom(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildAiSection(BuildContext context) {
    return FzSection(
      title: 'AI 课程（答题 / 视频）',
      children: [
        FzSwitchRow(
          label: '启用 AI 答题',
          subtitle: '考试遇到不会的题时调用 AI；关闭则随机选择',
          value: _aiEnabled,
          onChanged: (v) {
            setState(() {
              _aiEnabled = v;
              _applyFields();
            });
            if (v &&
                _ctrl.isLoggedIn &&
                (_aiCourseId.text.trim().isEmpty ||
                    _aiClassId.text.trim().isEmpty)) {
              unawaited(_ctrl.fetchAiCourses());
            }
          },
        ),
        if (_aiEnabled) ...[
          FzSwitchRow(
            label: '使用知到 AI（免费，需已登录）',
            subtitle: '关闭后改用「设置 → 智慧树刷课 → AI 答题 API 设置」中的 OpenAI 兼容接口',
            value: _useZhidaoAi,
            onChanged: (v) {
              setState(() {
                _useZhidaoAi = v;
                _applyFields();
              });
            },
          ),
          FzSwitchRow(
            label: '将 PPT 转为文本提供给 AI',
            subtitle: '使用 Moonshot 文件接口，API Key 在设置页配置',
            value: _pptProvide,
            onChanged: (v) {
              setState(() {
                _pptProvide = v;
                _applyFields();
              });
            },
          ),
          FzButton(
            text: '打开 AI 答题 API 设置',
            icon: CupertinoIcons.settings,
            color: CupertinoColors.systemGrey.resolveFrom(context),
            onTap: () {
              Navigator.of(context, rootNavigator: true).push(
                CupertinoPageRoute<void>(
                  builder: (_) => const ZhsAiSettingsPage(),
                ),
              );
            },
          ),
        ],
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: FzTextField(
                label: 'AI 课程 ID',
                controller: _aiCourseId,
                placeholder: 'courseId',
                keyboardType: TextInputType.number,
                onChanged: (_) => _applyFields(),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FzTextField(
                label: '班级 ID',
                controller: _aiClassId,
                placeholder: 'classId',
                keyboardType: TextInputType.number,
                onChanged: (_) => _applyFields(),
              ),
            ),
          ],
        ),
        FzButton(
          text: _ctrl.fetchingAi ? '正在检测 AI 课程…' : '自动检测 AI 课程 ID',
          icon: CupertinoIcons.search,
          color: CupertinoColors.systemBlue.resolveFrom(context),
          enabled: !_ctrl.running &&
              !_ctrl.loggingIn &&
              !_ctrl.fetching &&
              !_ctrl.fetchingAi,
          onTap: _detectAiCourses,
        ),
        if (_ctrl.aiCourses.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(left: 2, top: 4, bottom: 2),
            child: Text(
              '检测到的 AI 课程（点击填入）',
              style: TextStyle(
                fontSize: 12,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
            ),
          ),
          for (final c in _ctrl.aiCourses) _buildAiCourseRow(context, c),
        ],
        FzSwitchRow(
          label: '只学不考（不参加测试）',
          value: _noExam,
          onChanged: (v) {
            setState(() {
              _noExam = v;
              _applyFields();
            });
          },
        ),
        FzButton(
          text: '开始刷 AI 课程',
          color: CupertinoColors.systemPurple.resolveFrom(context),
          enabled: !_ctrl.running && !_ctrl.loggingIn,
          onTap: () {
            _applyFields();
            _ctrl.startAiCourse();
          },
        ),
      ],
    );
  }

  Widget _buildAiCourseRow(BuildContext context, ZhsAiCourse c) {
    final selected = _aiCourseId.text.trim() == '${c.courseId}' &&
        _aiClassId.text.trim() == '${c.classId}';
    return CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
      minimumSize: const Size(0, 0),
      onPressed: () => _applyDetectedCourse(c),
      child: Row(
        children: [
          Icon(
            selected
                ? CupertinoIcons.check_mark_circled_solid
                : CupertinoIcons.circle,
            size: 18,
            color: selected
                ? CupertinoColors.systemPurple.resolveFrom(context)
                : CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.name,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: CupertinoColors.label.resolveFrom(context),
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  '课程 ID ${c.courseId} · 班级 ID ${c.classId}',
                  style: TextStyle(
                    fontSize: 12,
                    color: CupertinoColors.secondaryLabel.resolveFrom(context),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPushSection(BuildContext context) {
    return FzSection(
      title: '消息推送',
      children: [
        FzSwitchRow(
          label: 'PushPlus 推送',
          value: _pushplusEnable,
          onChanged: (v) {
            setState(() {
              _pushplusEnable = v;
              _applyFields();
            });
          },
        ),
        if (_pushplusEnable)
          FzTextField(
            label: 'PushPlus Token',
            controller: _pushplusToken,
            placeholder: 'token',
            onChanged: (_) => _applyFields(),
          ),
        FzSwitchRow(
          label: 'Bark 推送（填完整地址，如 https://api.day.app/xxx）',
          value: _barkEnable,
          onChanged: (v) {
            setState(() {
              _barkEnable = v;
              _applyFields();
            });
          },
        ),
        if (_barkEnable)
          FzTextField(
            label: 'Bark 地址',
            controller: _barkToken,
            placeholder: 'https://api.day.app/xxxxx',
            onChanged: (_) => _applyFields(),
          ),
        FzButton(
          text: '发送测试推送',
          color: CupertinoColors.systemGrey.resolveFrom(context),
          onTap: () {
            _applyFields();
            _ctrl.sendTestPush();
          },
        ),
      ],
    );
  }

  Widget _buildLogsSection() {
    return FzSection(
      title: '运行日志',
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              onPressed: _ctrl.clearLogs,
              child: const Text('清空', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        FzLogView(
          logs: List<String>.of(_ctrl.logs),
          height: 260,
          emptyText: '暂无日志',
        ),
      ],
    );
  }
}
