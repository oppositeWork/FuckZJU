import 'dart:async';

import 'package:flutter/cupertino.dart';

import 'package:fuckzju/modules/account/account_page.dart';
import 'package:fuckzju/modules/account/account_service.dart';
import 'package:fuckzju/modules/common/native_bridge.dart';
import 'package:fuckzju/modules/common/ui.dart';
import 'package:fuckzju/modules/run/run_advanced_page.dart';
import 'package:fuckzju/modules/run/run_controller.dart';

String _two(int n) => n.toString().padLeft(2, '0');

/// 校园跑（NeverRun）：面向用户的简化页面，高级选项收纳在「高级」中。
class RunPage extends StatefulWidget {
  const RunPage({super.key});

  @override
  State<RunPage> createState() => _RunPageState();
}

class _RunPageState extends State<RunPage> with WidgetsBindingObserver {
  final RunController _ctrl = RunController.instance;
  final TextEditingController _user = TextEditingController();
  final TextEditingController _pass = TextEditingController();
  Timer? _ticker;
  String _unifiedUser = '';
  bool _showManualLogin = false;
  bool _batteryOk = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_ctrl.selectedCredential != null ||
          _ctrl.autoSchedule != null ||
          _ctrl.submitting) {
        setState(() {});
      }
    });
  }

  Future<void> _init() async {
    await _ctrl.init();
    await _loadUnified();
    await _refreshBattery();
    await _ctrl.checkAutoSubmitResult();
    if (_ctrl.isLoggedIn) {
      unawaited(_ctrl.refreshStatus());
    }
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshBattery();
      unawaited(_ctrl.syncAfterResume());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _loadUnified() async {
    try {
      final zju = await AccountService.instance.loadZju();
      final u = zju.username.trim();
      _unifiedUser = u;
      if (u.isNotEmpty) {
        _user.text = _ctrl.username.isNotEmpty ? _ctrl.username : u;
        if (_pass.text.isEmpty) _pass.text = zju.password;
      }
    } catch (_) {}
  }

  Future<void> _refreshBattery() async {
    final ok = await NativeBridge.isIgnoringBatteryOptimization();
    if (mounted && ok != _batteryOk) {
      setState(() => _batteryOk = ok);
    }
  }

  Future<void> _ignoreBattery() async {
    final ignored = await NativeBridge.isIgnoringBatteryOptimization();
    if (ignored) {
      await _refreshBattery();
      return;
    }
    await NativeBridge.requestIgnoreBatteryOptimization();
  }

  Future<void> _openAccountCenter() async {
    await Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => const AccountPage()),
    );
    await _loadUnified();
    if (mounted) setState(() {});
  }

  Future<void> _openAdvanced() async {
    await Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => const RunAdvancedPage()),
    );
    await _loadUnified();
    await _refreshBattery();
    if (_ctrl.isLoggedIn) {
      unawaited(_ctrl.refreshStatus());
    }
    if (mounted) setState(() {});
  }

  Future<void> _loginUnified() async {
    final zju = await AccountService.instance.loadZju();
    if (zju.username.trim().isEmpty || zju.password.isEmpty) {
      if (mounted) {
        await showCupertinoDialog<void>(
          context: context,
          builder: (ctx) => CupertinoAlertDialog(
            title: const Text('尚未绑定统一账号'),
            content: const Text('请先在账号中心保存学号和密码，再回来一键登录。'),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('取消'),
              ),
              CupertinoDialogAction(
                isDefaultAction: true,
                onPressed: () {
                  Navigator.of(ctx).pop();
                  _openAccountCenter();
                },
                child: const Text('去绑定'),
              ),
            ],
          ),
        );
      }
      return;
    }
    final ok = await _ctrl.loginWithPassword(zju.username, zju.password);
    if (ok) unawaited(_ctrl.refreshStatus());
  }

  Future<void> _loginManual() async {
    final ok = await _ctrl.loginWithPassword(_user.text, _pass.text);
    if (ok) {
      _pass.clear();
      unawaited(_ctrl.refreshStatus());
    }
  }

  Future<void> _pickAutoTime() async {
    final now = DateTime.now();
    final current =
        _ctrl.autoSchedule?.submitAt ?? _ctrl.selectedReadyAt ?? now;
    var picked = current.isBefore(now) ? now : current;
    final result = await showCupertinoModalPopup<DateTime>(
      context: context,
      builder: (ctx) => Container(
        height: 320,
        color: CupertinoColors.systemBackground.resolveFrom(ctx),
        child: Column(
          children: [
            Row(
              children: [
                CupertinoButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('取消'),
                ),
                const Spacer(),
                CupertinoButton(
                  onPressed: () => Navigator.of(ctx).pop(picked),
                  child: const Text('确定'),
                ),
              ],
            ),
            Expanded(
              child: CupertinoDatePicker(
                mode: CupertinoDatePickerMode.dateAndTime,
                initialDateTime: picked,
                minimumDate: now,
                use24hFormat: true,
                onDateTimeChanged: (v) => picked = v,
              ),
            ),
          ],
        ),
      ),
    );
    if (result != null) {
      await _ctrl.setAutoSubmitTime(result);
    }
  }

  Future<void> _confirmSubmit() async {
    final cred = _ctrl.selectedCredential;
    if (cred == null) return;
    final tooEarly = _ctrl.selectedTooEarly;
    final hasSchedule = _ctrl.autoSchedule != null;
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('提交运动记录'),
        content: Text(
          '将立即提交本次运动记录。'
          '${tooEarly ? '凭证时间距今不足 30 分钟，可能不计入有效成绩。' : ''}'
          '${hasSchedule ? '当前的定时自动提交将被取消。' : ''}'
          '提交后该凭证会标记为已使用，是否继续？',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('提交'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _ctrl.submitSelected();
  }

  String _fmtShort(String raw) {
    final d = DateTime.tryParse(raw.trim())?.toLocal();
    if (d == null) return raw;
    return '${_two(d.hour)}:${_two(d.minute)}';
  }

  String _fmtFull(DateTime d) {
    final l = d.toLocal();
    final now = DateTime.now();
    final sameDay =
        l.year == now.year && l.month == now.month && l.day == now.day;
    final hm = '${_two(l.hour)}:${_two(l.minute)}';
    return sameDay ? '今天 $hm' : '${_two(l.month)}-${_two(l.day)} $hm';
  }

  String _fmtRemain(Duration d) {
    final total = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h 小时 $m 分 ${s.toString().padLeft(2, '0')} 秒';
    }
    return '$m 分 ${s.toString().padLeft(2, '0')} 秒';
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: const Text('校园跑'),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size(44, 32),
          onPressed: _openAdvanced,
          child: const Text('高级'),
        ),
      ),
      child: SafeArea(
        child: ListenableBuilder(
          listenable: _ctrl,
          builder: (context, _) {
            return ListView(
              padding: const EdgeInsets.only(top: 8, bottom: 40),
              children: [
                if (_ctrl.error != null && _ctrl.error!.isNotEmpty)
                  _buildErrorBox(),
                if (!_ctrl.isLoggedIn)
                  _buildLoginSection()
                else ...[
                  _buildProfileSection(),
                  _buildRunSection(),
                ],
                _buildAdvancedTile(),
                _buildFooterNote(),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildErrorBox() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: CupertinoColors.systemRed
              .resolveFrom(context)
              .withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1, right: 6),
              child: Icon(
                CupertinoIcons.exclamationmark_circle_fill,
                size: 16,
                color: CupertinoColors.systemRed,
              ),
            ),
            Expanded(
              child: Text(
                _ctrl.error!,
                style: const TextStyle(
                  fontSize: 13,
                  color: CupertinoColors.systemRed,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoginSection() {
    final hasUnified = _unifiedUser.isNotEmpty;
    const hintStyle = TextStyle(
      fontSize: 12,
      color: CupertinoColors.secondaryLabel,
    );
    return FzSection(
      title: '登录 NeverRun',
      children: [
        const Text(
          '使用浙大统一身份认证登录。密码仅用于换取登录凭证，不会保存在本机。',
          style: hintStyle,
        ),
        const SizedBox(height: 8),
        if (hasUnified) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: CupertinoColors.systemGreen
                  .resolveFrom(context)
                  .withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(
                  CupertinoIcons.person_crop_circle_fill,
                  size: 20,
                  color: CupertinoColors.systemGreen,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '统一身份认证已绑定',
                        style: TextStyle(
                          fontSize: 12,
                          color: CupertinoColors.secondaryLabel,
                        ),
                      ),
                      Text(
                        _unifiedUser,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          FzButton(
            text: _ctrl.loggingIn ? '登录中…' : '使用统一账号一键登录',
            icon: CupertinoIcons.person_crop_circle_fill,
            enabled: !_ctrl.loggingIn,
            onTap: _ctrl.loggingIn ? null : _loginUnified,
          ),
          FzButton(
            text: '管理账号中心',
            icon: CupertinoIcons.gear,
            color: CupertinoColors.systemGrey,
            enabled: !_ctrl.loggingIn,
            onTap: _ctrl.loggingIn ? null : _openAccountCenter,
          ),
        ] else ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: CupertinoColors.systemBlue
                  .resolveFrom(context)
                  .withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text(
              '尚未绑定统一身份认证账号，绑定后即可一键登录校园跑。',
              style: TextStyle(
                  fontSize: 12, color: CupertinoColors.secondaryLabel),
            ),
          ),
          const SizedBox(height: 6),
          FzButton(
            text: '前往账号中心绑定',
            icon: CupertinoIcons.person_crop_circle_fill,
            onTap: _openAccountCenter,
          ),
        ],
        if (hasUnified && !_showManualLogin)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 32),
              onPressed: () => setState(() => _showManualLogin = true),
              child: const Text(
                '使用其他学号手动登录',
                style: TextStyle(fontSize: 13),
              ),
            ),
          ),
        if (!hasUnified || _showManualLogin) ...[
          const SizedBox(height: 8),
          FzTextField(
            label: '学号',
            controller: _user,
            placeholder: '学号',
            keyboardType: TextInputType.number,
          ),
          FzTextField(
            label: '统一身份认证密码',
            controller: _pass,
            placeholder: '密码（仅用于本次登录）',
            obscureText: true,
            onSubmitted: (_) => _loginManual(),
          ),
          FzButton(
            text: _ctrl.loggingIn ? '登录中…' : '登录',
            icon: CupertinoIcons.person_crop_circle_fill,
            enabled: !_ctrl.loggingIn,
            onTap: _ctrl.loggingIn ? null : _loginManual,
          ),
        ],
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: Text(
            '已有 Token？可在右上角「高级」中导入。',
            style: TextStyle(
              fontSize: 11,
              color: CupertinoColors.tertiaryLabel,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildProfileSection() {
    final runs = _ctrl.alreadyRuns;
    final inTime = _ctrl.inSportTime;
    return FzSection(
      title: '状态',
      children: [
        Row(
          children: [
            const Icon(
              CupertinoIcons.person_crop_circle_fill,
              size: 20,
              color: CupertinoColors.systemGreen,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '已登录：${_ctrl.username}',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 30),
              onPressed:
                  (_ctrl.busy || _ctrl.submitting) ? null : _ctrl.refreshStatus,
              child: _ctrl.busy
                  ? const CupertinoActivityIndicator(radius: 7)
                  : const Text('刷新', style: TextStyle(fontSize: 13)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _chip(
              inTime == null ? '运动时间未知' : (inTime ? '当前可提交' : '当前非运动时间'),
              inTime == null
                  ? CupertinoColors.systemGrey
                  : (inTime
                      ? CupertinoColors.systemGreen
                      : CupertinoColors.systemOrange),
            ),
            _chip(
              runs == null ? '已跑次数未知' : '本学期已跑 $runs 次',
              CupertinoColors.activeBlue,
            ),
          ],
        ),
        if (inTime == false)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              '当前不在运动时间段，仍可获取凭证，但提交可能不计入有效成绩。',
              style: TextStyle(
                fontSize: 12,
                color: CupertinoColors.systemOrange,
              ),
            ),
          ),
      ],
    );
  }

  Widget _chip(String text, CupertinoDynamicColor color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.resolveFrom(context).withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: color.resolveFrom(context),
        ),
      ),
    );
  }

  Widget _buildRunSection() {
    final cred = _ctrl.selectedCredential;
    return FzSection(
      title: '本次跑步',
      children: [
        if (cred == null)
          ..._buildNoCredential()
        else
          ..._buildCredential(cred),
        if (_ctrl.submitting) ...[
          const SizedBox(height: 8),
          _buildProgressBox(),
        ],
        if (_ctrl.finished && !_ctrl.submitting) ...[
          const SizedBox(height: 8),
          const Row(
            children: [
              Icon(
                CupertinoIcons.check_mark_circled_solid,
                size: 16,
                color: CupertinoColors.systemGreen,
              ),
              SizedBox(width: 6),
              Text(
                '提交完成',
                style: TextStyle(
                  fontSize: 13,
                  color: CupertinoColors.systemGreen,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  List<Widget> _buildNoCredential() {
    final done = _ctrl.credentials.where((c) => c.used).length;
    return [
      const Text(
        '还没有运动凭证。获取凭证后需等待约 30 分钟再提交。',
        style: TextStyle(fontSize: 13, color: CupertinoColors.secondaryLabel),
      ),
      const SizedBox(height: 8),
      FzSwitchRow(
        label: '满 30 分钟后自动提交',
        subtitle: '开启后获取凭证会自动安排在可提交时提交',
        value: _ctrl.autoSubmitEnabled,
        onChanged:
            _ctrl.submitting ? (_) {} : (v) => _ctrl.setAutoSubmitEnabled(v),
      ),
      const SizedBox(height: 4),
      FzButton(
        text: _ctrl.requesting ? '获取中…' : '开始跑步（获取运动凭证）',
        icon: CupertinoIcons.add_circled_solid,
        enabled: !_ctrl.requesting && !_ctrl.submitting,
        onTap: (_ctrl.requesting || _ctrl.submitting)
            ? null
            : () => _ctrl.requestSportId(),
      ),
      if (done > 0)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '已完成 $done 次，历史凭证可在「高级」中清除。',
            style: const TextStyle(
              fontSize: 11,
              color: CupertinoColors.tertiaryLabel,
            ),
          ),
        ),
    ];
  }

  List<Widget> _buildCredential(RunSportCredential cred) {
    final tooEarly = _ctrl.selectedTooEarly;
    final sched = _ctrl.autoSchedule;
    final CupertinoDynamicColor statusColor =
        tooEarly ? CupertinoColors.systemOrange : CupertinoColors.systemGreen;
    final hasUsed = _ctrl.credentials.any((c) => c.used);
    return [
      Row(
        children: [
          Icon(
            CupertinoIcons.ticket_fill,
            size: 18,
            color: statusColor.resolveFrom(context),
          ),
          const SizedBox(width: 6),
          const Expanded(
            child: Text(
              '运动凭证已就绪',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
          Text(
            '获取于 ${_fmtShort(cred.timestamp)}',
            style: const TextStyle(
              fontSize: 11,
              color: CupertinoColors.secondaryLabel,
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: statusColor.resolveFrom(context).withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(
              tooEarly
                  ? CupertinoIcons.clock_fill
                  : CupertinoIcons.check_mark_circled_solid,
              size: 18,
              color: statusColor.resolveFrom(context),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tooEarly ? '还需等待约 30 分钟' : '可以提交了',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: statusColor.resolveFrom(context),
                    ),
                  ),
                  Text(
                    _ctrl.selectedWaitText,
                    style: const TextStyle(
                      fontSize: 12,
                      color: CupertinoColors.secondaryLabel,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      FzSwitchRow(
        label: '满 30 分钟后自动提交',
        subtitle:
            sched != null ? '已安排：${_fmtFull(sched.submitAt)}' : '到点自动提交，无需守着手机',
        value: _ctrl.autoSubmitEnabled,
        onChanged:
            _ctrl.submitting ? (_) {} : (v) => _ctrl.setAutoSubmitEnabled(v),
      ),
      if (sched != null) _buildScheduleBox(sched),
      const SizedBox(height: 8),
      if (!_ctrl.submitting)
        FzButton(
          text: '立即提交',
          icon: CupertinoIcons.paperplane_fill,
          color: CupertinoColors.systemGreen,
          onTap: _confirmSubmit,
        )
      else
        FzButton(
          text: '停止提交',
          icon: CupertinoIcons.stop_fill,
          color: CupertinoColors.systemRed,
          onTap: _ctrl.stopSubmit,
        ),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          children: [
            CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 30),
              onPressed: (_ctrl.requesting || _ctrl.submitting)
                  ? null
                  : () => _ctrl.requestSportId(),
              child: Text(
                _ctrl.requesting ? '获取中…' : '再获取一个凭证',
                style: const TextStyle(fontSize: 13),
              ),
            ),
            const Spacer(),
            if (hasUsed)
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 30),
                onPressed: _ctrl.submitting ? null : _ctrl.clearUsedCredentials,
                child: const Text(
                  '清除已使用',
                  style: TextStyle(fontSize: 13),
                ),
              ),
          ],
        ),
      ),
    ];
  }

  Widget _buildScheduleBox(RunAutoSchedule s) {
    final remain = s.submitAt.difference(DateTime.now());
    final overdue = remain.isNegative;
    final blue = CupertinoColors.activeBlue.resolveFrom(context);
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: blue.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: blue.withValues(alpha: 0.28), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(CupertinoIcons.timer, size: 18, color: blue),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '将于 ${_fmtFull(s.submitAt)} 自动提交',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            overdue ? '即将自动提交…' : '距离自动提交还有 ${_fmtRemain(remain)}',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: blue,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (_ctrl.autoScheduleTooEarly)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                '该时间距获取凭证不足 30 分钟，可能被判为过早提交。',
                style: TextStyle(
                  fontSize: 12,
                  color: CupertinoColors.systemOrange,
                ),
              ),
            ),
          if (!_batteryOk)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '建议允许后台运行，避免到点时被系统限制。',
                      style: TextStyle(
                        fontSize: 12,
                        color: CupertinoColors.systemOrange,
                      ),
                    ),
                  ),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 28),
                    onPressed: _ignoreBattery,
                    child: const Text('去设置', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: CupertinoButton(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  color: CupertinoColors.systemGrey
                      .resolveFrom(context)
                      .withValues(alpha: 0.16),
                  onPressed: _ctrl.submitting ? null : _pickAutoTime,
                  child: Text(
                    s.custom ? '修改时间' : '自定义时间',
                    style: TextStyle(
                      fontSize: 13,
                      color: CupertinoColors.label.resolveFrom(context),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: CupertinoButton(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  color: CupertinoColors.systemRed
                      .resolveFrom(context)
                      .withValues(alpha: 0.12),
                  onPressed: _ctrl.submitting ? null : _ctrl.cancelAutoSubmit,
                  child: const Text(
                    '取消定时',
                    style: TextStyle(
                        fontSize: 13, color: CupertinoColors.systemRed),
                  ),
                ),
              ),
            ],
          ),
          if (s.custom)
            Align(
              alignment: Alignment.centerLeft,
              child: CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 28),
                onPressed: _ctrl.submitting ? null : _ctrl.resetAutoSubmitTime,
                child: const Text(
                  '恢复默认（30 分钟后）',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildProgressBox() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: CupertinoColors.activeBlue
            .resolveFrom(context)
            .withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const CupertinoActivityIndicator(radius: 8),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _ctrl.submitProgressText,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAdvancedTile() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _openAdvanced,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color:
                CupertinoColors.secondarySystemBackground.resolveFrom(context),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(
                CupertinoIcons.gear_alt_fill,
                size: 18,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '高级设置',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                    ),
                    Text(
                      '服务器、Token 导入、自定义数据与日志',
                      style: TextStyle(
                        fontSize: 11,
                        color: CupertinoColors.secondaryLabel,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                CupertinoIcons.chevron_right,
                size: 16,
                color: CupertinoColors.tertiaryLabel,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFooterNote() {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Text(
        '说明：校园跑直接调用 NeverRun 后端。定时自动提交会优先在应用内准时执行，'
        '应用不在前台时由系统后台任务尽力执行；建议允许后台运行并保持网络畅通。',
        style: TextStyle(
          fontSize: 12,
          color: CupertinoColors.secondaryLabel,
        ),
      ),
    );
  }
}
