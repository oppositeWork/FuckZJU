import 'package:flutter/cupertino.dart';

import 'package:fuckzju/modules/account/account_page.dart';
import 'package:fuckzju/modules/account/account_service.dart';
import 'package:fuckzju/modules/common/ui.dart';
import 'package:fuckzju/modules/seat/seat_config.dart';
import 'package:fuckzju/modules/seat/seat_controller.dart';

/// 图书馆抢座的账号设置（从抢座页迁移至设置）。
class SeatAccountPage extends StatefulWidget {
  const SeatAccountPage({super.key});

  @override
  State<SeatAccountPage> createState() => _SeatAccountPageState();
}

class _SeatAccountPageState extends State<SeatAccountPage> {
  final SeatController _ctrl = SeatController.instance;
  final TextEditingController _user = TextEditingController();
  final TextEditingController _pass = TextEditingController();
  final TextEditingController _cookie = TextEditingController();
  final TextEditingController _token = TextEditingController();
  bool _useUnified = true;
  String _unifiedUser = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await _ctrl.init();
    final cfg = _ctrl.config;
    _user.text = cfg.username;
    _pass.text = cfg.password;
    _cookie.text = cfg.cookie;
    _token.text = cfg.token;
    final zju = await AccountService.instance.loadZju();
    if (!mounted) return;
    setState(() {
      _useUnified = cfg.useUnifiedAccount;
      _unifiedUser = zju.username;
    });
  }

  Future<void> _refreshUnifiedUser() async {
    final zju = await AccountService.instance.loadZju();
    if (!mounted) return;
    setState(() => _unifiedUser = zju.username);
  }

  Future<void> _save() async {
    final next = SeatConfig.fromJson(_ctrl.config.toJson());
    next.useUnifiedAccount = _useUnified;
    next.username = _user.text.trim();
    next.password = _pass.text;
    next.cookie = _cookie.text.trim();
    next.token = _token.text.trim();
    await _ctrl.updateConfig(next);
  }

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _cookie.dispose();
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('抢座账号与登录'),
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(top: 8, bottom: 40),
          children: [
            FzSection(
              title: '账号',
              children: [
                FzSwitchRow(
                  label: '使用统一账号中心的浙大账号',
                  subtitle: '默认开启；登录时实时读取账号中心绑定的学号与密码',
                  value: _useUnified,
                  onChanged: (v) {
                    setState(() => _useUnified = v);
                    _save();
                  },
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _unifiedUser.isEmpty
                              ? '统一账号：未绑定'
                              : '统一账号：$_unifiedUser',
                          style: const TextStyle(fontSize: 14),
                        ),
                      ),
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 0),
                        onPressed: () async {
                          await Navigator.of(context).push(
                            CupertinoPageRoute<void>(
                              builder: (_) => const AccountPage(),
                            ),
                          );
                          await _refreshUnifiedUser();
                        },
                        child: const Text('管理账号中心',
                            style: TextStyle(fontSize: 13)),
                      ),
                    ],
                  ),
                ),
                if (!_useUnified) ...[
                  FzTextField(
                    label: '学号',
                    controller: _user,
                    placeholder: '学号',
                    keyboardType: TextInputType.number,
                    onChanged: (_) => _save(),
                  ),
                  FzTextField(
                    label: '统一身份认证密码',
                    controller: _pass,
                    placeholder: '密码',
                    obscureText: true,
                    onChanged: (_) => _save(),
                  ),
                ],
                FzTextField(
                  label: 'Cookie（可选，优先级高于账号密码）',
                  controller: _cookie,
                  placeholder: '粘贴浏览器 Cookie',
                  maxLines: 2,
                  onChanged: (_) => _save(),
                ),
                FzTextField(
                  label: 'Token（可选，通常自动获取）',
                  controller: _token,
                  placeholder: 'bearer token',
                  onChanged: (_) => _save(),
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 2, top: 6),
                  child: Text(
                    '默认使用统一身份认证账号登录：开启上方开关后，无需在这里填写学号密码，'
                    '修改账号中心的账号信息会自动生效。仅在遇到图形验证码或特殊情况下才需要关闭开关或填写 Cookie。',
                    style: TextStyle(
                      fontSize: 12,
                      color: CupertinoColors.secondaryLabel,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
