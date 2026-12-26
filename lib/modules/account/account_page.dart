import 'package:flutter/cupertino.dart';
import 'package:get/get.dart';

import 'package:fuckzju/model/scholar.dart';
import 'package:fuckzju/modules/account/account_service.dart';
import 'package:fuckzju/modules/common/ui.dart';
import 'package:fuckzju/modules/course/zhs_controller.dart';

/// 统一账号中心：浙大统一身份认证与智慧树账号。
class AccountPage extends StatefulWidget {
  const AccountPage({super.key});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final TextEditingController _zjuUser = TextEditingController();
  final TextEditingController _zjuPass = TextEditingController();
  final TextEditingController _zhsUser = TextEditingController();
  final TextEditingController _zhsPass = TextEditingController();
  bool _busy = false;
  String _zjuStatus = '';
  String _zhsStatus = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final zju = await AccountService.instance.loadZju();
    final zhs = await AccountService.instance.loadZhs();
    final ctrl = ZhsController.instance;
    await ctrl.init();
    final acc = ctrl.account;
    if (!mounted) return;
    _zjuUser.text = zju.username;
    _zjuPass.text = zju.password;
    _zhsUser.text = zhs.username.isNotEmpty ? zhs.username : acc.username;
    _zhsPass.text = zhs.password.isNotEmpty ? zhs.password : acc.password;
  }

  Future<void> _saveZju() async {
    final u = _zjuUser.text.trim();
    final p = _zjuPass.text;
    if (u.isEmpty || p.isEmpty) {
      setState(() => _zjuStatus = '请填写学号和密码');
      return;
    }
    await AccountService.instance.saveZju(u, p);
    setState(() => _zjuStatus = '已保存');
  }

  Future<void> _verifyZju() async {
    final u = _zjuUser.text.trim();
    final p = _zjuPass.text;
    if (u.isEmpty || p.isEmpty) {
      setState(() => _zjuStatus = '请填写学号和密码');
      return;
    }
    setState(() {
      _busy = true;
      _zjuStatus = '正在登录…';
    });
    try {
      await AccountService.instance.saveZju(u, p);
      final scholar = Get.find<Rx<Scholar>>(tag: 'scholar');
      final errs = await scholar.value.login();
      if (errs.every((e) => e == null)) {
        await scholar.value.refresh(onPartialUpdate: scholar.refresh);
        scholar.refresh();
        if (!mounted) return;
        setState(() => _zjuStatus = '登录成功，已保存');
      } else {
        if (!mounted) return;
        final msg = errs.where((e) => e != null).join('\n');
        setState(() => _zjuStatus = '登录失败：$msg');
      }
    } catch (e) {
      if (mounted) setState(() => _zjuStatus = '登录失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveZhs() async {
    final u = _zhsUser.text.trim();
    final p = _zhsPass.text;
    await AccountService.instance.saveZhs(u, p);
    final ctrl = ZhsController.instance;
    await ctrl.init();
    final acc = ctrl.account;
    acc.username = u;
    acc.password = p;
    await ctrl.save();
    if (mounted) setState(() => _zhsStatus = '已保存并同步到智慧树模块当前账号');
  }

  @override
  void dispose() {
    _zjuUser.dispose();
    _zjuPass.dispose();
    _zhsUser.dispose();
    _zhsPass.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('账号中心'),
      ),
      child: ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 40),
        children: [
          FzSection(
            title: '浙江大学统一身份认证',
            children: [
              const Text(
                '用于 Celechron 学业/日程、图书馆抢座（免 Cookie）。密码仅保存在系统安全存储中。',
                style: TextStyle(fontSize: 12),
              ),
              FzTextField(
                label: '学号',
                controller: _zjuUser,
                placeholder: '学号',
                keyboardType: TextInputType.number,
              ),
              FzTextField(
                label: '统一身份认证密码',
                controller: _zjuPass,
                placeholder: '密码',
                obscureText: true,
              ),
              Row(
                children: [
                  Expanded(
                    child: FzButton(
                      text: '保存',
                      color: CupertinoColors.systemGrey.resolveFrom(context),
                      enabled: !_busy,
                      onTap: _saveZju,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FzButton(
                      text: '保存并验证登录',
                      enabled: !_busy,
                      onTap: _verifyZju,
                    ),
                  ),
                ],
              ),
              if (_zjuStatus.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(_zjuStatus, style: const TextStyle(fontSize: 12)),
                ),
            ],
          ),
          FzSection(
            title: '智慧树',
            children: [
              const Text(
                '用于自动刷课。也可以在「智慧树」页面扫码登录，各账号的登录状态由该模块自行保存。',
                style: TextStyle(fontSize: 12),
              ),
              FzTextField(
                label: '智慧树账号（手机号）',
                controller: _zhsUser,
                placeholder: '手机号',
                keyboardType: TextInputType.phone,
              ),
              FzTextField(
                label: '智慧树密码',
                controller: _zhsPass,
                placeholder: '密码',
                obscureText: true,
              ),
              FzButton(
                text: '保存并同步到智慧树当前账号',
                onTap: _saveZhs,
              ),
              if (_zhsStatus.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(_zhsStatus, style: const TextStyle(fontSize: 12)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
