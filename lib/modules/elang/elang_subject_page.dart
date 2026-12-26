import 'dart:async';

import 'package:flutter/cupertino.dart';

import 'package:fuckzju/modules/common/ui.dart';
import 'package:fuckzju/modules/elang/elang_client.dart';
import 'package:fuckzju/modules/elang/elang_controller.dart';
import 'package:fuckzju/modules/elang/elang_models.dart';

/// 单个阅读主题下的资源列表与批量练习入口。
class ElangSubjectPage extends StatefulWidget {
  const ElangSubjectPage({super.key, required this.subject});

  final ElangSubject subject;

  @override
  State<ElangSubjectPage> createState() => _ElangSubjectPageState();
}

class _ElangSubjectPageState extends State<ElangSubjectPage> {
  final ElangController _ctrl = ElangController.instance;

  bool _loading = true;
  String? _error;
  List<ElangResource> _resources = [];
  final Set<int> _selected = <int>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _ctrl.loadResources(widget.subject.id);
      if (!mounted) return;
      setState(() {
        _resources = list;
        _loading = false;
        _selected
            .removeWhere((id) => !list.any((r) => r.id == id && !r.learned));
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is ElangException ? e.message : '$e';
      });
    }
  }

  List<ElangResource> get _unlearned =>
      _resources.where((r) => !r.learned).toList();

  void _toggle(ElangResource r, bool v) {
    if (r.learned || _ctrl.running) return;
    setState(() {
      if (v) {
        _selected.add(r.id);
      } else {
        _selected.remove(r.id);
      }
    });
  }

  void _selectAll() {
    if (_ctrl.running) return;
    setState(() {
      _selected
        ..clear()
        ..addAll(_unlearned.map((e) => e.id));
    });
  }

  void _clearSelection() {
    if (_ctrl.running) return;
    setState(_selected.clear);
  }

  Future<void> _start() async {
    final selected = _resources
        .where((r) => _selected.contains(r.id) && !r.learned)
        .toList();
    if (selected.isEmpty || _ctrl.running) return;
    await _ctrl.startBatch(selected);
    if (!mounted) return;
    setState(() {
      _selected.removeWhere((id) => selected.any((r) => r.id == id));
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(
          widget.subject.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      child: ListenableBuilder(
        listenable: _ctrl,
        builder: (context, _) {
          if (_loading && _resources.isEmpty) {
            return const Center(child: CupertinoActivityIndicator());
          }
          return ListView(
            padding: const EdgeInsets.only(top: 8, bottom: 40),
            children: [
              if (!_ctrl.isLoggedIn) _buildNotLoggedIn(context),
              _buildBatchSection(context),
              if (_error != null) _buildErrorSection(context),
              if (_ctrl.running || _ctrl.logs.isNotEmpty)
                _buildLogsSection(context),
              _buildResourcesSection(context),
              if (_ctrl.results.isNotEmpty) _buildResultsSection(context),
            ],
          );
        },
      ),
    );
  }

  Widget _buildNotLoggedIn(BuildContext context) {
    return FzSection(
      title: '登录状态',
      children: [
        Text(
          _ctrl.isTokenExpired
              ? 'elang 登录已过期，请返回上一页重新登录后再试。'
              : '请先返回上一页登录 elang。',
          style: TextStyle(
            fontSize: 13,
            color: CupertinoColors.systemRed.resolveFrom(context),
          ),
        ),
      ],
    );
  }

  Widget _buildBatchSection(BuildContext context) {
    final unlearned = _unlearned;
    final selectedCount =
        _resources.where((r) => _selected.contains(r.id) && !r.learned).length;
    final modeText =
        '${_ctrl.useAi ? 'AI 作答' : '标准答案'} · ${_ctrl.useOcr ? '离线 OCR 验证码' : '人工输入验证码'}'
        ' · ${_ctrl.concurrency <= 1 ? '顺序执行' : '并行 ${_ctrl.concurrency}'}';
    return FzSection(
      title: '批量阅读练习',
      children: [
        Text(
          '未学 ${unlearned.length} / 共 ${_resources.length} 篇 · 已选 $selectedCount 篇 · $modeText',
          style: TextStyle(
            fontSize: 12,
            color: CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '每篇提交前强制等待 120~135 秒（模拟阅读停留），按并行数同时处理多篇；'
          '中途停止时未提交的资源不会写入记录。',
          style: TextStyle(
            fontSize: 11,
            height: 1.35,
            color: CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
        ),
        const SizedBox(height: 8),
        if (_ctrl.running) ...[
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
                  _ctrl.progressLabel ?? '运行中…',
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
          _SubjectProgressBar(value: _ctrl.progressRatio),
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
          FzButton(
            text: '停止练习',
            color: CupertinoColors.systemRed.resolveFrom(context),
            onTap: _ctrl.stopRun,
          ),
        ] else ...[
          Row(
            children: [
              Expanded(
                child: CupertinoButton(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  onPressed: unlearned.isEmpty ? null : _selectAll,
                  child: Text(
                    '全选未学（${unlearned.length}）',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
              Expanded(
                child: CupertinoButton(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  onPressed: selectedCount == 0 ? null : _clearSelection,
                  child: const Text('清空选择', style: TextStyle(fontSize: 13)),
                ),
              ),
            ],
          ),
          FzButton(
            text: '开始批量练习（已选 $selectedCount 篇）',
            icon: CupertinoIcons.play_fill,
            enabled: selectedCount > 0 && _ctrl.isLoggedIn,
            onTap: _start,
          ),
        ],
      ],
    );
  }

  Widget _buildErrorSection(BuildContext context) {
    return FzSection(
      title: '资源加载失败',
      children: [
        Text(
          _error!,
          style: TextStyle(
            fontSize: 12,
            height: 1.4,
            color: CupertinoColors.systemRed.resolveFrom(context),
          ),
        ),
        const SizedBox(height: 6),
        FzButton(
          text: '重新加载',
          icon: CupertinoIcons.refresh,
          enabled: !_loading,
          onTap: _load,
        ),
      ],
    );
  }

  Widget _buildLogsSection(BuildContext context) {
    return FzSection(
      title: '运行日志',
      children: [
        FzLogView(
          logs: List<String>.of(_ctrl.logs),
          height: 220,
          emptyText: '暂无日志',
        ),
      ],
    );
  }

  Widget _buildResourcesSection(BuildContext context) {
    return FzSection(
      title: '资源列表',
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _resources.isEmpty
                    ? '该主题暂无资源'
                    : '未学 ${_unlearned.length} 篇 · 已学 ${_resources.length - _unlearned.length} 篇',
                style: TextStyle(
                  fontSize: 12,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
              ),
            ),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              minimumSize: const Size(0, 0),
              onPressed: (_loading || _ctrl.running) ? null : _load,
              child: _loading
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CupertinoActivityIndicator(),
                    )
                  : const Text('刷新', style: TextStyle(fontSize: 13)),
            ),
          ],
        ),
        if (_resources.isEmpty && !_loading)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '没有可展示的资源，可在右上角刷新重试。',
              style: TextStyle(
                fontSize: 12,
                color: CupertinoColors.tertiaryLabel.resolveFrom(context),
              ),
            ),
          ),
        for (var i = 0; i < _resources.length; i++) ...[
          if (i > 0) _SubjectDivider(),
          _buildResourceRow(context, _resources[i]),
        ],
      ],
    );
  }

  Widget _buildResourceRow(BuildContext context, ElangResource r) {
    final disabled = r.learned || _ctrl.running;
    final checked = r.learned || _selected.contains(r.id);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: disabled ? null : () => _toggle(r, !checked),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            CupertinoCheckbox(
              value: checked,
              onChanged: disabled ? null : (v) => _toggle(r, v ?? false),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                r.name,
                style: TextStyle(
                  fontSize: 14,
                  color: r.learned
                      ? CupertinoColors.secondaryLabel.resolveFrom(context)
                      : CupertinoColors.label.resolveFrom(context),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: r.learned
                    ? CupertinoColors.systemGreen
                        .resolveFrom(context)
                        .withValues(alpha: 0.15)
                    : CupertinoColors.systemOrange
                        .resolveFrom(context)
                        .withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                r.learned ? '已学' : '未学',
                style: TextStyle(
                  fontSize: 11,
                  color: r.learned
                      ? CupertinoColors.systemGreen.resolveFrom(context)
                      : CupertinoColors.systemOrange.resolveFrom(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultsSection(BuildContext context) {
    return FzSection(
      title: '本次结果',
      children: [
        for (var i = 0; i < _ctrl.results.length; i++) ...[
          if (i > 0) _SubjectDivider(),
          _SubjectResultRow(item: _ctrl.results[i]),
        ],
      ],
    );
  }
}

class _SubjectResultRow extends StatelessWidget {
  const _SubjectResultRow({required this.item});

  final ElangResultItem item;

  @override
  Widget build(BuildContext context) {
    final color = item.ok
        ? CupertinoColors.systemGreen.resolveFrom(context)
        : CupertinoColors.systemRed.resolveFrom(context);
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
                  item.ok
                      ? '${item.rightCount}/${item.totalCount} 正确'
                          '${item.createTime.isNotEmpty ? ' · ${item.createTime}' : ''}'
                      : (item.error ?? '失败'),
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

class _SubjectDivider extends StatelessWidget {
  const _SubjectDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 0.5,
      color: CupertinoColors.separator.resolveFrom(context),
    );
  }
}

class _SubjectProgressBar extends StatelessWidget {
  const _SubjectProgressBar({required this.value});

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
          child: Container(color: CupertinoTheme.of(context).primaryColor),
        ),
      ),
    );
  }
}
