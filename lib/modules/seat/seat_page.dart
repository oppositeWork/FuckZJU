import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show SelectableText;

import 'package:fuckzju/modules/common/native_bridge.dart';
import 'package:fuckzju/modules/common/ui.dart';
import 'package:fuckzju/modules/seat/seat_area_picker_page.dart';
import 'package:fuckzju/modules/seat/seat_areas.dart';
import 'package:fuckzju/modules/seat/seat_client.dart';
import 'package:fuckzju/modules/seat/seat_config.dart';
import 'package:fuckzju/modules/seat/seat_controller.dart';

/// 图书馆抢座配置与运行页面。
class SeatPage extends StatefulWidget {
  const SeatPage({super.key});

  @override
  State<SeatPage> createState() => _SeatPageState();
}

class _SeatPageState extends State<SeatPage> {
  final SeatController _ctrl = SeatController.instance;
  final TextEditingController _date = TextEditingController();
  final TextEditingController _start = TextEditingController();
  final TextEditingController _end = TextEditingController();
  final TextEditingController _seatNames = TextEditingController();
  final TextEditingController _seatsByArea = TextEditingController();
  final TextEditingController _labels = TextEditingController();
  final TextEditingController _exclude = TextEditingController();
  final TextEditingController _interval = TextEditingController();
  final TextEditingController _maxSeconds = TextEditingController();
  final TextEditingController _openAt = TextEditingController();

  bool _fallbackAny = false;
  bool _watchOnly = false;
  List<int> _areas = [58];
  Map<int, String> _areaNames = {};
  String _output = '';
  List<Map<String, dynamic>> _mySeats = [];

  @override
  void initState() {
    super.initState();
    _loadAreas();
    _init();
  }

  Future<void> _loadAreas() async {
    try {
      final byId = await SeatAreaCatalog.loadById();
      final names = <int, String>{};
      for (final e in byId.entries) {
        names[e.key] = e.value.fullName;
      }
      if (!mounted) return;
      setState(() => _areaNames = names);
    } catch (_) {}
  }

  Future<void> _init() async {
    await _ctrl.init();
    final cfg = _ctrl.config;
    _date.text = cfg.date;
    _start.text = cfg.start;
    _end.text = cfg.end;
    _seatNames.text = cfg.seatNames.join(' ');
    _seatsByArea.text = cfg.seatsByArea.entries
        .map((e) => '${e.key}: ${e.value.join(' ')}')
        .join('\n');
    _labels.text = cfg.labels.join(' ');
    _exclude.text = cfg.excludeSeats.join(' ');
    _interval.text = '${cfg.interval}';
    _maxSeconds.text = '${cfg.maxSeconds}';
    _openAt.text = cfg.openAt;
    if (!mounted) return;
    setState(() {
      _fallbackAny = cfg.fallbackAny;
      _watchOnly = cfg.watchOnly;
      _areas = cfg.targetAreas;
    });
  }

  SeatConfig _collect() {
    final cfg = SeatConfig.fromJson(_ctrl.config.toJson());
    cfg.areas = List<int>.from(_areas);
    cfg.area = _areas.isNotEmpty ? _areas.first : 58;
    cfg.date = _date.text.trim();
    cfg.start = _start.text.trim();
    cfg.end = _end.text.trim();
    cfg.seatNames = SeatConfig.parseSeatList(_seatNames.text);
    final sba = <String, List<String>>{};
    for (final line in _seatsByArea.text.split('\n')) {
      final idx = line.indexOf(':');
      final idx2 = idx >= 0 ? idx : line.indexOf('：');
      if (idx2 <= 0) continue;
      final area = line.substring(0, idx2).trim();
      final seats = SeatConfig.parseSeatList(line.substring(idx2 + 1));
      if (area.isNotEmpty && seats.isNotEmpty) sba[area] = seats;
    }
    cfg.seatsByArea = sba;
    cfg.fallbackAny = _fallbackAny;
    cfg.labels = SeatConfig.parseSeatList(_labels.text);
    cfg.excludeSeats = SeatConfig.parseSeatList(_exclude.text);
    cfg.interval = double.tryParse(_interval.text.trim()) ?? 1.5;
    if (cfg.interval < 0.3) cfg.interval = 1.5;
    cfg.maxSeconds = int.tryParse(_maxSeconds.text.trim()) ?? 300;
    if (cfg.maxSeconds < 5) cfg.maxSeconds = 300;
    cfg.openAt = _openAt.text.trim();
    cfg.watchOnly = _watchOnly;
    return cfg;
  }

  Future<void> _save() async {
    await _ctrl.updateConfig(_collect());
  }

  Future<void> _startQueue() async {
    await _save();
    await _ctrl.startQueue();
  }

  Future<void> _testLogin() async {
    await _save();
    final r = await _ctrl.testLogin();
    if (mounted) setState(() => _output = r);
  }

  Future<void> _list() async {
    await _save();
    final r = await _ctrl.listAvailability();
    if (mounted) setState(() => _output = r);
  }

  Future<void> _loadMySeats() async {
    await _save();
    try {
      final seats = await _ctrl.mySeats();
      if (mounted) setState(() => _mySeats = seats);
    } catch (e) {
      if (mounted) setState(() => _output = '查询我的预约失败: $e');
    }
  }

  Future<void> _openAreaPicker() async {
    final result = await Navigator.of(context).push<List<int>>(
      CupertinoPageRoute<List<int>>(
        builder: (_) =>
            SeatAreaPickerPage(initialAreas: List<int>.from(_areas)),
      ),
    );
    if (result == null) return;
    setState(() => _areas = result);
    await _save();
  }

  Future<void> _setDateQuick(int daysFromNow) async {
    final d = DateTime.now().add(Duration(days: daysFromNow));
    _date.text = formatDateYmd(d);
    await _save();
  }

  @override
  void dispose() {
    for (final c in [
      _date, _start, _end, _seatNames, _seatsByArea, _labels, _exclude,
      _interval, _maxSeconds, _openAt,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('图书馆抢座'),
      ),
      child: ListenableBuilder(
        listenable: _ctrl,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.only(top: 8, bottom: 40),
            children: [
              _buildAccountHint(),
              _buildAreaSection(),
              _buildSeatSection(),
              _buildTimeSection(),
              _buildActions(),
              _buildLogs(),
              _buildMySeats(),
            ],
          );
        },
      ),
    );
  }

  Widget _buildAccountHint() {
    final cfg = _ctrl.config;
    final unified = cfg.useUnifiedAccount && cfg.cookie.trim().isEmpty;
    final mode = unified
        ? '统一身份认证（账号中心）'
        : (cfg.cookie.trim().isNotEmpty
            ? 'Cookie'
            : (cfg.useUnifiedAccount ? '统一身份认证（未绑定则回退自定义账号）' : '自定义账号'));
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 4),
      child: Text(
        '登录账号：$mode · 可在 设置 → 图书馆抢座 中修改账号/Cookie/Token',
        style: const TextStyle(
          fontSize: 12,
          color: CupertinoColors.secondaryLabel,
        ),
      ),
    );
  }

  Widget _buildAreaSection() {
    return FzSection(
      title: '馆区（按选择顺序轮询）',
      children: [
        if (_areas.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Text(
              '尚未选择馆区，点击下方按钮从列表中选择。',
              style: TextStyle(
                fontSize: 13,
                color: CupertinoColors.secondaryLabel,
              ),
            ),
          )
        else
          for (var i = 0; i < _areas.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: CupertinoTheme.of(context)
                          .primaryColor
                          .withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${i + 1}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: CupertinoTheme.of(context).primaryColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _areaNames[_areas[i]] ?? '馆区 ${_areas[i]}',
                      style: const TextStyle(fontSize: 14),
                    ),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 0),
                    minimumSize: const Size(0, 28),
                    onPressed: () {
                      setState(() => _areas.removeAt(i));
                      _save();
                    },
                    child: const Icon(
                      CupertinoIcons.xmark_circle_fill,
                      size: 18,
                      color: CupertinoColors.tertiaryLabel,
                    ),
                  ),
                ],
              ),
            ),
        const SizedBox(height: 4),
        FzButton(
          text: '选择馆区',
          icon: CupertinoIcons.map,
          onTap: _openAreaPicker,
        ),
      ],
    );
  }

  Widget _buildSeatSection() {
    return FzSection(
      title: '座位偏好',
      children: [
        FzTextField(
            label: '优先座位号（所有馆区通用，空格或逗号分隔）',
            controller: _seatNames,
            placeholder: '如 A1 A2 B3',
            onChanged: (_) => _save()),
        FzTextField(
            label: '按馆区指定座位（每行「馆区ID: 座位1 座位2」）',
            controller: _seatsByArea,
            placeholder: '58: A1 A2',
            maxLines: 3,
            onChanged: (_) => _save()),
        FzTextField(
            label: '优先标签（名称或 ID，空格或逗号分隔）',
            controller: _labels,
            placeholder: '如 靠窗 插座',
            onChanged: (_) => _save()),
        FzTextField(
            label: '排除座位（绝不选择）',
            controller: _exclude,
            placeholder: '如 A10 B2',
            onChanged: (_) => _save()),
        FzSwitchRow(
          label: '指定座位不可用时随机选空闲座',
          value: _fallbackAny,
          onChanged: (v) {
            setState(() => _fallbackAny = v);
            _save();
          },
        ),
        FzSwitchRow(
          label: '仅监控空闲（不预约，只需登录账号）',
          value: _watchOnly,
          onChanged: (v) {
            setState(() => _watchOnly = v);
            _save();
          },
        ),
      ],
    );
  }

  Widget _buildTimeSection() {
    return FzSection(
      title: '日期与时段',
      children: [
        Row(
          children: [
            Expanded(
              child: FzTextField(
                  label: '日期（留空=今天，可填 明天）',
                  controller: _date,
                  placeholder: 'yyyy-MM-dd',
                  onChanged: (_) => _save()),
            ),
          ],
        ),
        Row(
          children: [
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              onPressed: () => _setDateQuick(0),
              child: const Text('今天', style: TextStyle(fontSize: 13)),
            ),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              onPressed: () => _setDateQuick(1),
              child: const Text('明天', style: TextStyle(fontSize: 13)),
            ),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              onPressed: () {
                _date.clear();
                _save();
              },
              child: const Text('清空', style: TextStyle(fontSize: 13)),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: FzTextField(
                  label: '开始时间（留空=自动）',
                  controller: _start,
                  placeholder: '08:00',
                  onChanged: (_) => _save()),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FzTextField(
                  label: '结束时间（留空=自动）',
                  controller: _end,
                  placeholder: '22:00',
                  onChanged: (_) => _save()),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: FzTextField(
                  label: '轮询间隔（秒）',
                  controller: _interval,
                  placeholder: '1.5',
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => _save()),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FzTextField(
                  label: '最长运行（秒，0 不限）',
                  controller: _maxSeconds,
                  placeholder: '300',
                  keyboardType: TextInputType.number,
                  onChanged: (_) => _save()),
            ),
          ],
        ),
        FzTextField(
            label: '定时开始（如 07:40:00 或 07:40，留空立即开始）',
            controller: _openAt,
            placeholder: 'HH:mm:ss',
            onChanged: (_) => _save()),
      ],
    );
  }

  Widget _buildActions() {
    return FzSection(
      title: '操作',
      children: [
        Row(
          children: [
            Expanded(
              child: FzButton(
                text: '测试登录',
                color: CupertinoColors.systemGrey.resolveFrom(context),
                enabled: !_ctrl.listBusy && !_ctrl.running,
                onTap: _testLogin,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FzButton(
                text: '查询空闲',
                color: CupertinoColors.systemTeal.resolveFrom(context),
                enabled: !_ctrl.listBusy && !_ctrl.running,
                onTap: _list,
              ),
            ),
          ],
        ),
        if (_ctrl.running)
          FzButton(
            text: '停止',
            color: CupertinoColors.systemRed.resolveFrom(context),
            onTap: () => _ctrl.stop(),
          )
        else
          FzButton(
            text: '开始抢座 / 监控',
            color: CupertinoColors.systemGreen.resolveFrom(context),
            enabled: !_ctrl.listBusy,
            onTap: _startQueue,
          ),
        if (_ctrl.lastResult != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Text(
              _ctrl.lastResult!,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: (_ctrl.lastOk ?? false)
                    ? CupertinoColors.systemGreen.resolveFrom(context)
                    : CupertinoColors.systemOrange.resolveFrom(context),
              ),
            ),
          ),
        if (_output.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.all(8),
            constraints: const BoxConstraints(maxHeight: 200),
            decoration: BoxDecoration(
              color: CupertinoColors.systemBackground.resolveFrom(context),
              borderRadius: BorderRadius.circular(8),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                _output,
                style: const TextStyle(fontSize: 12, height: 1.4),
              ),
            ),
          ),
        const SizedBox(height: 4),
        FzButton(
          text: '允许后台运行（忽略电池优化）',
          color: CupertinoColors.systemGrey.resolveFrom(context),
          onTap: () async {
            await NativeBridge.requestIgnoreBatteryOptimization();
          },
        ),
      ],
    );
  }

  Widget _buildLogs() {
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
        FzLogView(logs: List<String>.of(_ctrl.logs), height: 240, emptyText: '暂无日志'),
      ],
    );
  }

  Widget _buildMySeats() {
    return FzSection(
      title: '我的预约',
      children: [
        FzButton(
          text: '查询我的预约',
          color: CupertinoColors.systemIndigo.resolveFrom(context),
          enabled: !_ctrl.running,
          onTap: _loadMySeats,
        ),
        for (final s in _mySeats)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${s['day'] ?? ''} ${s['start'] ?? ''}-${s['end'] ?? ''} '
                    '${s['nameMerge'] ?? ''} ${s['no'] ?? ''} ${s['statusName'] ?? ''}',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                if (s['id'] != null)
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 2),
                    onPressed: () async {
                      final msg = await _ctrl.cancel('${s['id']}');
                      if (mounted) setState(() => _output = msg);
                      _loadMySeats();
                    },
                    child: const Text('取消', style: TextStyle(fontSize: 12)),
                  ),
              ],
            ),
          ),
        if (_mySeats.isEmpty)
          Text(
            '点击上方按钮查询当前预约',
            style: TextStyle(
              fontSize: 12,
              color: CupertinoColors.tertiaryLabel.resolveFrom(context),
            ),
          ),
      ],
    );
  }
}
