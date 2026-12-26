import 'package:flutter/cupertino.dart';

import 'package:fuckzju/modules/common/ui.dart';
import 'package:fuckzju/modules/course/zhs_controller.dart';

/// AI 答题的 API 设置（OpenAI 兼容接口 / Moonshot PPT 转文本），从智慧树刷课页迁移至设置页。
class ZhsAiSettingsPage extends StatefulWidget {
  const ZhsAiSettingsPage({super.key});

  @override
  State<ZhsAiSettingsPage> createState() => _ZhsAiSettingsPageState();
}

class _ZhsAiSettingsPageState extends State<ZhsAiSettingsPage> {
  final ZhsController _ctrl = ZhsController.instance;
  final TextEditingController _openaiBase = TextEditingController();
  final TextEditingController _openaiKey = TextEditingController();
  final TextEditingController _openaiModel = TextEditingController();
  final TextEditingController _moonshotBase = TextEditingController();
  final TextEditingController _moonshotKey = TextEditingController();
  bool _useStream = true;
  bool _deleteAfterConvert = true;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await _ctrl.init();
    if (!mounted) return;
    final ai = _ctrl.aiApi;
    _openaiBase.text = ai.openaiBase;
    _openaiKey.text = ai.openaiKey;
    _openaiModel.text = ai.openaiModel;
    _moonshotBase.text = ai.moonshotBase;
    _moonshotKey.text = ai.moonshotKey;
    setState(() {
      _useStream = ai.useStream;
      _deleteAfterConvert = ai.deleteAfterConvert;
      _loading = false;
    });
  }

  void _save() {
    _ctrl.updateAiApi(
      useStream: _useStream,
      openaiBase: _openaiBase.text,
      openaiKey: _openaiKey.text,
      openaiModel: _openaiModel.text,
      moonshotBase: _moonshotBase.text,
      moonshotKey: _moonshotKey.text,
      deleteAfterConvert: _deleteAfterConvert,
    );
  }

  @override
  void dispose() {
    for (final c in [
      _openaiBase,
      _openaiKey,
      _openaiModel,
      _moonshotBase,
      _moonshotKey,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('AI 答题 API 设置'),
      ),
      child: SafeArea(
        child: _loading
            ? const Center(child: CupertinoActivityIndicator())
            : ListView(
                padding: const EdgeInsets.only(top: 8, bottom: 40),
                children: [
                  FzSection(
                    title: 'OpenAI 兼容接口',
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(left: 2, bottom: 4),
                        child: Text(
                          '在智慧树刷课页关闭「使用知到 AI」时调用此接口答题，'
                          'API Base 会自动拼接 /v1/chat/completions；'
                          '慧学外语 elang 阅读练习也会复用此接口（兼容已带 /v1 的 Base）。',
                          style: TextStyle(
                            fontSize: 12,
                            color: CupertinoColors.secondaryLabel,
                          ),
                        ),
                      ),
                      FzTextField(
                        label: 'API Base',
                        controller: _openaiBase,
                        placeholder: 'https://api.openai.com',
                        keyboardType: TextInputType.url,
                        onChanged: (_) => _save(),
                      ),
                      FzTextField(
                        label: 'API Key',
                        controller: _openaiKey,
                        placeholder: 'sk-...',
                        obscureText: true,
                        onChanged: (_) => _save(),
                      ),
                      FzTextField(
                        label: '模型名称',
                        controller: _openaiModel,
                        placeholder: '例如 gpt-4o-mini、deepseek-chat',
                        onChanged: (_) => _save(),
                      ),
                      FzSwitchRow(
                        label: '流式返回（stream）',
                        subtitle: '兼容接口支持 SSE 流式输出时开启；知到 AI 同样生效',
                        value: _useStream,
                        onChanged: (v) {
                          setState(() => _useStream = v);
                          _save();
                        },
                      ),
                    ],
                  ),
                  FzSection(
                    title: 'PPT 转文本（Moonshot）',
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(left: 2, bottom: 4),
                        child: Text(
                          '在智慧树刷课页开启「将 PPT 转为文本提供给 AI」后生效。'
                          '程序会将知识点 PPT 上传至 Moonshot 文件接口提取文本，'
                          '作为 AI 答题的参考资料。',
                          style: TextStyle(
                            fontSize: 12,
                            color: CupertinoColors.secondaryLabel,
                          ),
                        ),
                      ),
                      FzTextField(
                        label: 'Moonshot Base URL',
                        controller: _moonshotBase,
                        placeholder: 'https://api.moonshot.cn/v1',
                        keyboardType: TextInputType.url,
                        onChanged: (_) => _save(),
                      ),
                      FzTextField(
                        label: 'Moonshot API Key',
                        controller: _moonshotKey,
                        placeholder: 'sk-...',
                        obscureText: true,
                        onChanged: (_) => _save(),
                      ),
                      FzSwitchRow(
                        label: '转换后立即删除云端文件',
                        value: _deleteAfterConvert,
                        onChanged: (v) {
                          setState(() => _deleteAfterConvert = v);
                          _save();
                        },
                      ),
                    ],
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                    child: Text(
                      '以上 API 设置全局生效，所有智慧树账号共用；'
                      'API Key 保存在本机应用数据中，不会上传到其他服务器。',
                      style: TextStyle(
                        fontSize: 12,
                        color: CupertinoColors.secondaryLabel,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
