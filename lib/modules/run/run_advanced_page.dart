import 'package:flutter/cupertino.dart';
import 'package:url_launcher/url_launcher_string.dart';

import 'package:fuckzju/modules/common/native_bridge.dart';
import 'package:fuckzju/modules/common/ui.dart';
import 'package:fuckzju/modules/run/run_client.dart';
import 'package:fuckzju/modules/run/run_controller.dart';

/// 校园跑高级设置：服务器、Token 导入、自定义数据、日志等低频功能。
class RunAdvancedPage extends StatefulWidget {
  const RunAdvancedPage({super.key});

  @override
  State<RunAdvancedPage> createState() => _RunAdvancedPageState();
}

class _RunAdvancedPageState extends State<RunAdvancedPage> {
  final RunController _ctrl = RunController.instance;
  final TextEditingController _base = TextEditingController();
  final TextEditingController _html = TextEditingController();
  final TextEditingController _dist = TextEditingController();
  final TextEditingController _pace = TextEditingController();
  bool _batteryOk = true;

  static const String _zjuamUrl =
      'https://zjuam.zju.edu.cn/cas/login?service=http://www.tyys.zju.edu.cn/cgapp-server/cas/appLogin';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await _ctrl.init();
    _base.text = _ctrl.baseUrl;
    _dist.text = _ctrl.distanceKm.toString();
    _pace.text = _ctrl.paceMinPerKm.toString();
    final ok = await NativeBridge.isIgnoringBatteryOptimization();
    if (!mounted) return;
    setState(() => _batteryOk = ok);
  }

  @override
  void dispose() {
    _base.dispose();
    _html.dispose();
    _dist.dispose();
    _pace.dispose();
    super.dispose();
  }

  Future<void> _syncBaseUrl() async {
    _ctrl.updateBaseUrl(_base.text);
    await _ctrl.saveBaseUrl();
    _base.text = _ctrl.baseUrl;
  }

  Future<void> _importToken() async {
    await _syncBaseUrl();
    final ok = await _ctrl.importToken(_html.text);
    if (ok && mounted) {
      _html.clear();
      setState(() {});
    }
  }

  Future<void> _openWebsite() async {
    await _syncBaseUrl();
    await launchUrlString(
      '${RunClient.normalizeBaseUrl(_ctrl.baseUrl)}#/',
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _openZjuam() async {
    await launchUrlString(_zjuamUrl, mode: LaunchMode.externalApplication);
  }

  Future<void> _ignoreBattery() async {
    final ignored = await NativeBridge.isIgnoringBatteryOptimization();
    if (ignored) {
      if (mounted) {
        setState(() => _batteryOk = true);
        await showCupertinoDialog<void>(
          context: context,
          builder: (ctx) => CupertinoAlertDialog(
            title: const Text('已在电池优化白名单'),
            content: const Text('当前应用无需额外设置。'),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('好的'),
              ),
            ],
          ),
        );
      }
      return;
    }
    await NativeBridge.requestIgnoreBatteryOptimization();
  }

  Future<void> _logout() async {
    await _ctrl.logout();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('高级设置'),
      ),
      child: SafeArea(
        child: ListenableBuilder(
          listenable: _ctrl,
          builder: (context, _) {
            return ListView(
              padding: const EdgeInsets.only(top: 8, bottom: 40),
              children: [
                _buildServerSection(),
                _buildTokenSection(),
                _buildCustomSection(),
                _buildAccountSection(),
                _buildLogSection(),
                _buildBatterySection(),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Text(
                    '说明：校园跑功能直接调用 NeverRun 后端接口，'
                    '登录后仅在本机保存学号与 Token，浙大密码不会落盘。',
                    style: TextStyle(
                      fontSize: 12,
                      color: CupertinoColors.secondaryLabel,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildServerSection() {
    return FzSection(
      title: '服务器',
      children: [
        FzTextField(
          label: 'NeverRun 后端地址',
          controller: _base,
          placeholder: kDefaultRunBaseUrl,
          keyboardType: TextInputType.url,
          onSubmitted: (_) => _syncBaseUrl(),
        ),
        const Padding(
          padding: EdgeInsets.only(left: 2, top: 2, bottom: 4),
          child: Text(
            '默认直连演示站后端（doomshriek.5dbwat4.top），一般无需修改。'
            '修改地址后回车保存。',
            style: TextStyle(
              fontSize: 12,
              color: CupertinoColors.secondaryLabel,
            ),
          ),
        ),
        FzButton(
          text: '打开 NeverRun 网页版',
          icon: CupertinoIcons.globe,
          color: CupertinoColors.systemIndigo,
          onTap: _openWebsite,
        ),
      ],
    );
  }

  Widget _buildTokenSection() {
    return FzSection(
      title: '通过 Token 导入登录',
      children: [
        const Padding(
          padding: EdgeInsets.only(left: 2, bottom: 4),
          child: Text(
            '在浏览器打开下方 ZJUAM 登录页并登录，复制页面 HTML 源码粘贴到此处，'
            '程序会自动提取 token 并校验。',
            style: TextStyle(
              fontSize: 12,
              color: CupertinoColors.secondaryLabel,
            ),
          ),
        ),
        FzButton(
          text: '打开 ZJUAM 登录页',
          icon: CupertinoIcons.link,
          color: CupertinoColors.systemIndigo,
          onTap: _openZjuam,
        ),
        FzTextField(
          label: 'ZJUAM 页面 HTML 源码',
          controller: _html,
          placeholder: "window.app.getUserName('学号','token') 所在源码",
          maxLines: 4,
        ),
        FzButton(
          text: _ctrl.loggingIn ? '校验中…' : '从源码导入 Token',
          icon: CupertinoIcons.arrow_down_doc,
          color: CupertinoColors.systemTeal,
          enabled: !_ctrl.loggingIn,
          onTap: _ctrl.loggingIn ? null : _importToken,
        ),
      ],
    );
  }

  Widget _buildCustomSection() {
    return FzSection(
      title: '自定义跑步数据',
      children: [
        FzSwitchRow(
          label: '自定义跑步数据',
          subtitle: '开启后提交 distance_km / pace_min_per_km 等覆盖参数',
          value: _ctrl.customEnabled,
          onChanged: _ctrl.submitting ? (_) {} : _ctrl.setCustomEnabled,
        ),
        if (_ctrl.customEnabled) ...[
          FzTextField(
            label: '距离（km）',
            controller: _dist,
            placeholder: '3.1',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: _ctrl.updateDistance,
          ),
          FzTextField(
            label: '配速（分钟/公里）',
            controller: _pace,
            placeholder: '8',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: _ctrl.updatePace,
          ),
          FzSwitchRow(
            label: '忽略预判（ignore_prejudgement）',
            subtitle: '跳过站点对运动时间等条件的预判断',
            value: _ctrl.ignorePrejudgement,
            onChanged: _ctrl.submitting ? (_) {} : _ctrl.setIgnorePrejudgement,
          ),
        ],
      ],
    );
  }

  Widget _buildAccountSection() {
    final hasUsed = _ctrl.credentials.any((c) => c.used);
    return FzSection(
      title: '账号与凭证',
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Icon(
                _ctrl.isLoggedIn
                    ? CupertinoIcons.check_mark_circled_solid
                    : CupertinoIcons.xmark_circle,
                size: 18,
                color: _ctrl.isLoggedIn
                    ? CupertinoColors.systemGreen
                    : CupertinoColors.tertiaryLabel,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _ctrl.isLoggedIn ? '已登录：${_ctrl.username}' : '未登录',
                  style: const TextStyle(fontSize: 14),
                ),
              ),
            ],
          ),
        ),
        if (hasUsed)
          FzButton(
            text: '清除已使用凭证',
            icon: CupertinoIcons.trash,
            color: CupertinoColors.systemGrey,
            enabled: !_ctrl.submitting,
            onTap: _ctrl.submitting ? null : _ctrl.clearUsedCredentials,
          ),
        if (_ctrl.isLoggedIn)
          FzButton(
            text: '退出登录',
            icon: CupertinoIcons.power,
            color: CupertinoColors.systemRed,
            enabled: !_ctrl.submitting,
            onTap: _ctrl.submitting ? null : _logout,
          ),
      ],
    );
  }

  Widget _buildLogSection() {
    final showSteps = _ctrl.submitting ||
        _ctrl.finished ||
        _ctrl.steps.any((s) => s.status != 'idle');
    return FzSection(
      title: '提交详情与运行日志',
      children: [
        if (showSteps) ...[
          for (final s in _ctrl.steps) _stepRow(s),
          const SizedBox(height: 6),
        ],
        FzLogView(logs: _ctrl.logs, height: 220),
        FzButton(
          text: '清空日志',
          icon: CupertinoIcons.trash,
          color: CupertinoColors.systemGrey,
          onTap: _ctrl.clearLogs,
        ),
      ],
    );
  }

  Widget _stepRow(RunStepState s) {
    Widget icon;
    switch (s.status) {
      case 'active':
        icon = const CupertinoActivityIndicator(radius: 7);
        break;
      case 'success':
        icon = const Icon(
          CupertinoIcons.check_mark_circled_solid,
          size: 16,
          color: CupertinoColors.systemGreen,
        );
        break;
      case 'error':
        icon = const Icon(
          CupertinoIcons.exclamationmark_circle_fill,
          size: 16,
          color: CupertinoColors.systemRed,
        );
        break;
      default:
        icon = Icon(
          CupertinoIcons.circle,
          size: 14,
          color: CupertinoColors.tertiaryLabel.resolveFrom(context),
        );
    }
    final active = s.status == 'active';
    final failed = s.status == 'error';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 20,
            height: 20,
            child: Center(child: icon),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: active || s.status == 'success' || failed
                        ? FontWeight.w600
                        : FontWeight.w400,
                    color: failed
                        ? CupertinoColors.systemRed
                        : (s.status == 'idle'
                            ? CupertinoColors.secondaryLabel
                            : CupertinoColors.label),
                  ),
                ),
                if (s.detail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      s.detail,
                      style: const TextStyle(
                        fontSize: 11,
                        color: CupertinoColors.secondaryLabel,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBatterySection() {
    return FzSection(
      title: '后台运行',
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            _batteryOk
                ? '已加入电池优化白名单，后台定时提交更稳定。'
                : '尚未加入电池优化白名单，系统可能在到点时限制后台任务运行。',
            style: TextStyle(
              fontSize: 12,
              color: _batteryOk
                  ? CupertinoColors.secondaryLabel
                  : CupertinoColors.systemOrange,
            ),
          ),
        ),
        FzButton(
          text: _batteryOk ? '检查电池优化设置' : '忽略电池优化（推荐）',
          icon: CupertinoIcons.battery_100,
          color: CupertinoColors.systemGrey,
          onTap: _ignoreBattery,
        ),
      ],
    );
  }
}
