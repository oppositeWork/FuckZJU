import 'dart:async';

import 'package:flutter/cupertino.dart';

import 'package:fuckzju/modules/account/account_page.dart';
import 'package:fuckzju/modules/account/account_service.dart';
import 'package:fuckzju/modules/common/ui.dart';
import 'package:fuckzju/modules/course/zhs_ai_settings_page.dart';
import 'package:fuckzju/modules/course/zhs_controller.dart';
import 'package:fuckzju/modules/elang/elang_controller.dart';
import 'package:fuckzju/modules/elang/elang_models.dart';
import 'package:fuckzju/modules/elang/elang_subject_page.dart';

/// 慧学外语（elang）阅读自动练习页面。
class ElangPage extends StatefulWidget {
  const ElangPage({super.key});

  @override
  State<ElangPage> createState() => _ElangPageState();
}

class _ElangPageState extends State<ElangPage> {
  final ElangController _ctrl = ElangController.instance;

  bool _loading = true;
  String _zjuUser = '';

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    await _ctrl.init();
    await _refreshZjuUser();
    if (!mounted) return;
    setState(() => _loading = false);
    if (_ctrl.isLoggedIn && _ctrl.subjects.isEmpty) {
      unawaited(_ctrl.loadSubjects());
    }
  }

  Future<void> _refreshZjuUser() async {
    String user = '';
    try {
      final zju = await AccountService.instance.loadZju();
      user = zju.username.trim();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _zjuUser = user);
  }

  Future<void> _openAccount() async {
    await Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => const AccountPage()),
    );
    await _refreshZjuUser();
  }

  Future<void> _openAiSettings() async {
    await Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => const ZhsAiSettingsPage()),
    );
    if (mounted) setState(() {});
  }

  String _expiryText() {
    if (!_ctrl.hasToken) return '';
    final expiry = _ctrl.tokenExpiry;
    if (expiry == null) return '有效期未知';
    final left = expiry.difference(DateTime.now());
    if (left.isNegative) return '已过期';
    if (left.inHours > 0) {
      return '剩余 ${left.inHours}小时${left.inMinutes % 60}分';
    }
    return '剩余 ${left.inMinutes.clamp(1, 59)}分钟';
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('慧学外语 elang'),
      ),
      child: _loading
          ? const Center(child: CupertinoActivityIndicator())
          : ListenableBuilder(
              listenable: _ctrl,
              builder: (context, _) {
                return ListView(
                  padding: const EdgeInsets.only(top: 8, bottom: 40),
                  children: [
                    if (_ctrl.isLoggedIn)
                      _buildAccountSection(context)
                    else
                      _buildLoginSection(context),
                    if (_ctrl.error != null) _buildErrorSection(context),
                    if (_ctrl.isLoggedIn) ..._buildSettingsSections(context),
                    if (_ctrl.running) _buildRunningSection(context),
                    _buildLogsSection(),
                    if (_ctrl.isLoggedIn) ..._buildSubjectsSections(context),
                    if (_ctrl.results.isNotEmpty) _buildResultsSection(context),
                    _buildDisclaimer(context),
                  ],
                );
              },
            ),
    );
  }

  Widget _buildLoginSection(BuildContext context) {
    return FzSection(
      title: '登录慧学外语',
      children: [
        Text(
          '使用浙大统一身份认证登录 elang.zju.edu.cn，复用账号中心保存的学号与密码；'
          '登录后仅在本地保存 elang 会话 token。',
          style: TextStyle(
            fontSize: 12,
            color: CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: CupertinoColors.systemBackground.resolveFrom(context),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: CupertinoColors.separator.resolveFrom(context),
              width: 0.5,
            ),
          ),
          child: Row(
            children: [
              Icon(
                CupertinoIcons.person_crop_circle_fill,
                size: 18,
                color: CupertinoColors.systemBlue.resolveFrom(context),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _zjuUser.isEmpty ? '账号中心尚未绑定统一身份认证账号' : '统一身份认证账号：$_zjuUser',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              if (_zjuUser.isEmpty)
                CupertinoButton(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  minimumSize: const Size(0, 0),
                  onPressed: _openAccount,
                  child: const Text('去绑定', style: TextStyle(fontSize: 13)),
                ),
            ],
          ),
        ),
        if (_ctrl.hasToken && _ctrl.isTokenExpired) ...[
          const SizedBox(height: 6),
          Text(
            '登录已过期，请重新登录',
            style: TextStyle(
              fontSize: 12,
              color: CupertinoColors.systemRed.resolveFrom(context),
            ),
          ),
        ],
        FzButton(
          text: _ctrl.loggingIn ? '登录中…' : '使用统一账号一键登录',
          icon: CupertinoIcons.arrow_right_to_line,
          enabled: !_ctrl.loggingIn && !_ctrl.running && _zjuUser.isNotEmpty,
          onTap: _ctrl.loginWithUnified,
        ),
        if (_zjuUser.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '请先在账号中心绑定统一身份认证账号后再登录。',
              style: TextStyle(
                fontSize: 12,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildErrorSection(BuildContext context) {
    return FzSection(
      title: '提示',
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              CupertinoIcons.exclamationmark_triangle_fill,
              size: 16,
              color: CupertinoColors.systemOrange.resolveFrom(context),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _ctrl.error!,
                style: const TextStyle(fontSize: 12, height: 1.4),
              ),
            ),
            CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(24, 24),
              onPressed: _ctrl.clearError,
              child: const Icon(CupertinoIcons.xmark_circle_fill, size: 18),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAccountSection(BuildContext context) {
    final expiryText = _expiryText();
    return FzSection(
      title: 'elang 账号',
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '已登录 · sid ${_ctrl.sid}',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '会话状态：$expiryText',
                    style: TextStyle(
                      fontSize: 12,
                      color: _ctrl.isLoggedIn
                          ? CupertinoColors.systemGreen.resolveFrom(context)
                          : CupertinoColors.systemRed.resolveFrom(context),
                    ),
                  ),
                ],
              ),
            ),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: const Size(0, 0),
              onPressed:
                  (_ctrl.running || _ctrl.loggingIn) ? null : _ctrl.logout,
              child: Text(
                '退出登录',
                style: TextStyle(
                  fontSize: 13,
                  color: CupertinoColors.systemRed.resolveFrom(context),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _buildSettingsSections(BuildContext context) {
    final ai = ZhsController.instance.aiApi;
    final aiReady =
        ai.openaiKey.trim().isNotEmpty && ai.openaiModel.trim().isNotEmpty;
    final aiSummary = aiReady
        ? '${ai.openaiModel} · ${ai.openaiBase.trim().isEmpty ? 'api.openai.com' : ai.openaiBase.trim()}'
        : '未配置（使用 AI 作答前请先填写）';
    final disablePointer = _ctrl.running;
    return [
      FzSection(
        title: '作答与验证码',
        children: [
          IgnorePointer(
            ignoring: disablePointer,
            child: Opacity(
              opacity: disablePointer ? 0.55 : 1,
              child: Column(
                children: [
                  FzSwitchRow(
                    label: '使用 AI 作答',
                    subtitle: '关闭后直接采用服务端下发的标准答案',
                    value: _ctrl.useAi,
                    onChanged: _ctrl.setUseAi,
                  ),
                  FzSwitchRow(
                    label: '离线 OCR 识别验证码',
                    subtitle: '关闭后触发风控验证码时手动输入；OCR 失败也会回退人工',
                    value: _ctrl.useOcr,
                    onChanged: _ctrl.setUseOcr,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('并行任务数', style: TextStyle(fontSize: 14)),
                            const SizedBox(height: 2),
                            Text(
                              '同时处理多篇资源；1 为逐篇顺序执行',
                              style: TextStyle(
                                fontSize: 11,
                                color: CupertinoColors.secondaryLabel
                                    .resolveFrom(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      CupertinoSlidingSegmentedControl<int>(
                        groupValue: _ctrl.concurrency,
                        padding: const EdgeInsets.all(2),
                        children: {
                          for (final n in ElangController.concurrencyOptions)
                            n: SizedBox(
                              width: 24,
                              child: Center(
                                child: Text('$n',
                                    style: const TextStyle(fontSize: 12)),
                              ),
                            ),
                        },
                        onValueChanged: (v) {
                          if (v != null) _ctrl.setConcurrency(v);
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _openAiSettings,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: CupertinoColors.systemBackground.resolveFrom(context),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: CupertinoColors.separator.resolveFrom(context),
                  width: 0.5,
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('AI 接口设置', style: TextStyle(fontSize: 14)),
                        const SizedBox(height: 2),
                        Text(
                          aiSummary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: CupertinoColors.secondaryLabel
                                .resolveFrom(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    CupertinoIcons.chevron_right,
                    size: 16,
                    color: CupertinoColors.tertiaryLabel.resolveFrom(context),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '复用「设置 → 智慧树刷课 → AI 答题 API 设置」中的 OpenAI 兼容接口，'
            '自动兼容带 /v1 与不带版本路径的 Base URL。',
            style: TextStyle(
              fontSize: 11,
              color: CupertinoColors.secondaryLabel.resolveFrom(context),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '每篇阅读资源提交前强制等待 120~135 秒（模拟阅读停留）；批量队列按并行数并发执行（1 为顺序）。',
            style: TextStyle(
              fontSize: 11,
              color: CupertinoColors.secondaryLabel.resolveFrom(context),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _buildRunningSection(BuildContext context) {
    return FzSection(
      title: '运行中',
      children: [
        Row(
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CupertinoActivityIndicator(),
            ),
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
        const SizedBox(height: 8),
        _ElangProgressBar(value: _ctrl.progressRatio),
        if (_ctrl.activeTaskStatuses.length > 1) ...[
          const SizedBox(height: 6),
          for (final status in _ctrl.activeTaskStatuses)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                status,
                style: TextStyle(
                  fontSize: 11,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
              ),
            ),
        ],
        const SizedBox(height: 8),
        Text(
          '后台运行中，切换页面不会中断；等待提交期间可随时停止（未提交的资源不会写入记录）。',
          style: TextStyle(
            fontSize: 11,
            color: CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
        ),
        const SizedBox(height: 6),
        FzButton(
          text: '停止练习',
          color: CupertinoColors.systemRed.resolveFrom(context),
          onTap: _ctrl.stopRun,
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
              minimumSize: const Size(0, 0),
              onPressed: _ctrl.clearLogs,
              child: const Text('清空', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        FzLogView(
          logs: List<String>.of(_ctrl.logs),
          height: 220,
          emptyText: '暂无日志',
        ),
      ],
    );
  }

  List<Widget> _buildSubjectsSections(BuildContext context) {
    final list = _ctrl.subjects;
    return [
      FzSection(
        title: '阅读主题',
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  list.isEmpty
                      ? '点击右侧按钮加载阅读主题列表'
                      : '共 ${list.length} 个主题 · 点击进入查看资源并批量练习',
                  style: TextStyle(
                    fontSize: 12,
                    color: CupertinoColors.secondaryLabel.resolveFrom(context),
                  ),
                ),
              ),
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: const Size(0, 0),
                onPressed: (_ctrl.loadingSubjects || _ctrl.running)
                    ? null
                    : _ctrl.loadSubjects,
                child: _ctrl.loadingSubjects
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CupertinoActivityIndicator(),
                      )
                    : const Text('刷新', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
          if (list.isEmpty && !_ctrl.loadingSubjects)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FzButton(
                text: '加载阅读主题',
                icon: CupertinoIcons.refresh,
                enabled: !_ctrl.running,
                onTap: _ctrl.loadSubjects,
              ),
            ),
          if (list.isNotEmpty)
            for (var i = 0; i < list.length; i++) ...[
              if (i > 0) _ElangDivider(),
              _SubjectRow(
                subject: list[i],
                onTap: _ctrl.running
                    ? null
                    : () async {
                        final before = _ctrl.results.length;
                        await Navigator.of(context).push(
                          CupertinoPageRoute<void>(
                            builder: (_) => ElangSubjectPage(subject: list[i]),
                          ),
                        );
                        if (!mounted) return;
                        if (_ctrl.results.length != before) {
                          unawaited(_ctrl.loadSubjects());
                        }
                      },
              ),
            ],
        ],
      ),
    ];
  }

  Widget _buildResultsSection(BuildContext context) {
    return FzSection(
      title: '本次结果',
      children: [
        for (var i = 0; i < _ctrl.results.length; i++) ...[
          if (i > 0) _ElangDivider(),
          _ResultRow(item: _ctrl.results[i]),
        ],
      ],
    );
  }

  Widget _buildDisclaimer(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 10, 28, 0),
      child: Text(
        '自动练习会调用学习日志、提交答案等写入接口，并在账号上产生不可撤销的学习记录；'
        '请确认符合课程要求并自行承担使用后果。',
        style: TextStyle(
          fontSize: 11,
          height: 1.4,
          color: CupertinoColors.tertiaryLabel.resolveFrom(context),
        ),
      ),
    );
  }
}

class _SubjectRow extends StatelessWidget {
  const _SubjectRow({required this.subject, required this.onTap});

  final ElangSubject subject;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    subject.name,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '共 ${subject.resourceNum} 个资源包 · '
                    '${subject.readNum > 0 ? subject.readNum : subject.studyNum} 人正在学',
                    style: TextStyle(
                      fontSize: 11,
                      color:
                          CupertinoColors.secondaryLabel.resolveFrom(context),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              CupertinoIcons.chevron_right,
              size: 16,
              color: CupertinoColors.tertiaryLabel.resolveFrom(context),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.item});

  final ElangResultItem item;

  @override
  Widget build(BuildContext context) {
    final color = item.ok
        ? CupertinoColors.systemGreen.resolveFrom(context)
        : CupertinoColors.systemRed.resolveFrom(context);
    final subtitle = item.ok
        ? '${item.rightCount}/${item.totalCount} 正确'
            '${item.createTime.isNotEmpty ? ' · ${item.createTime}' : ''}'
        : (item.error ?? '失败');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            item.ok
                ? CupertinoIcons.checkmark_circle_fill
                : CupertinoIcons.xmark_circle_fill,
            size: 18,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name, style: const TextStyle(fontSize: 14)),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.35,
                    color: item.ok
                        ? CupertinoColors.secondaryLabel.resolveFrom(context)
                        : color,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ElangDivider extends StatelessWidget {
  const _ElangDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 0.5,
      color: CupertinoColors.separator.resolveFrom(context),
    );
  }
}

class _ElangProgressBar extends StatelessWidget {
  const _ElangProgressBar({required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    final v = value.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: Container(
        height: 4,
        color: CupertinoColors.separator.resolveFrom(context),
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: v,
          child: Container(
            color: CupertinoTheme.of(context).primaryColor,
          ),
        ),
      ),
    );
  }
}
