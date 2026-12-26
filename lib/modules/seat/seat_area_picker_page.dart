import 'package:flutter/cupertino.dart';

import 'package:fuckzju/modules/seat/seat_areas.dart';
import 'package:fuckzju/modules/seat/seat_controller.dart';

/// 可视化馆区选择页：搜索、馆舍/楼层筛选、按选择顺序轮询、查询空闲数。
class SeatAreaPickerPage extends StatefulWidget {
  const SeatAreaPickerPage({super.key, required this.initialAreas});

  final List<int> initialAreas;

  @override
  State<SeatAreaPickerPage> createState() => _SeatAreaPickerPageState();
}

class _SeatAreaPickerPageState extends State<SeatAreaPickerPage> {
  final SeatController _ctrl = SeatController.instance;
  final TextEditingController _search = TextEditingController();
  List<SeatBuildingInfo> _buildings = [];
  final List<int> _selected = [];
  String _query = '';
  String _buildingFilter = '全部';
  String _floorFilter = '全部';

  @override
  void initState() {
    super.initState();
    _selected.addAll(widget.initialAreas);
    _load();
  }

  Future<void> _load() async {
    final b = await SeatAreaCatalog.load();
    if (!mounted) return;
    setState(() => _buildings = b);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<SeatAreaInfo> get _allAreas =>
      [for (final b in _buildings) ...b.areas];

  List<String> get _floors {
    final names = <String>{};
    for (final a in _allAreas) {
      if (_buildingFilter != '全部' && a.building != _buildingFilter) continue;
      final f = a.floor;
      if (f.isNotEmpty) names.add(f);
    }
    final list = names.toList()
      ..sort((x, y) => SeatAreaCatalog.floorRank(x)
          .compareTo(SeatAreaCatalog.floorRank(y)));
    return list;
  }

  List<SeatAreaInfo> get _visibleAreas {
    final q = _query.trim().toLowerCase();
    return _allAreas.where((a) {
      if (_buildingFilter != '全部' && a.building != _buildingFilter) {
        return false;
      }
      if (_floorFilter != '全部' && a.floor != _floorFilter) return false;
      if (q.isNotEmpty &&
          !a.name.toLowerCase().contains(q) &&
          !a.building.toLowerCase().contains(q) &&
          !'${a.id}'.contains(q)) {
        return false;
      }
      return true;
    }).toList();
  }

  String _areaName(int id) {
    for (final b in _buildings) {
      for (final a in b.areas) {
        if (a.id == id) return a.fullName;
      }
    }
    return '馆区 $id';
  }

  void _toggle(int id) {
    setState(() {
      if (_selected.contains(id)) {
        _selected.remove(id);
      } else {
        _selected.add(id);
      }
    });
  }

  Future<void> _fetchStats(List<SeatAreaInfo> visible) async {
    await _ctrl.fetchAreaStats([for (final a in visible) a.id]);
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: const Text('选择馆区'),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size(40, 32),
          onPressed: () => Navigator.of(context).pop(List<int>.from(_selected)),
          child: const Text('完成'),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: _ctrl,
          builder: (context, _) {
            final visible = _visibleAreas;
            return ListView(
              padding: const EdgeInsets.only(top: 8, bottom: 40),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: CupertinoSearchTextField(
                    controller: _search,
                    placeholder: '请输入区域名称',
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                const SizedBox(height: 10),
                _filterRow(
                  context,
                  '馆舍',
                  ['全部', ..._buildings.map((b) => b.name)],
                  _buildingFilter,
                  (v) {
                    setState(() {
                      _buildingFilter = v;
                      if (_floorFilter != '全部' &&
                          !_floors.contains(_floorFilter)) {
                        _floorFilter = '全部';
                      }
                    });
                  },
                ),
                _filterRow(
                  context,
                  '楼层',
                  ['全部', ..._floors],
                  _floorFilter,
                  (v) => setState(() => _floorFilter = v),
                ),
                const SizedBox(height: 8),
                _buildSelectedSection(context),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '显示 ${visible.length} 个馆区',
                          style: TextStyle(
                            fontSize: 13,
                            color: CupertinoColors.secondaryLabel
                                .resolveFrom(context),
                          ),
                        ),
                      ),
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        minimumSize: const Size(0, 32),
                        color: CupertinoColors.systemBlue
                            .resolveFrom(context)
                            .withValues(alpha: 0.12),
                        onPressed: _ctrl.areaStatsBusy || visible.isEmpty
                            ? null
                            : () => _fetchStats(visible),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_ctrl.areaStatsBusy) ...[
                              const CupertinoActivityIndicator(radius: 6),
                              const SizedBox(width: 6),
                            ],
                            Text(
                              _ctrl.areaStatsBusy
                                  ? '查询中 ${_ctrl.areaStatsDone}/${_ctrl.areaStatsTotal}'
                                  : '查询空闲',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: CupertinoColors.activeBlue,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (_ctrl.areaStatsMessage != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      _ctrl.areaStatsMessage!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: CupertinoColors.systemOrange,
                      ),
                    ),
                  ),
                if (visible.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 24),
                    child: Center(
                      child: Text(
                        '没有符合条件的馆区',
                        style: TextStyle(
                          fontSize: 13,
                          color: CupertinoColors.secondaryLabel
                              .resolveFrom(context),
                        ),
                      ),
                    ),
                  )
                else
                  for (final a in visible) _buildAreaCard(context, a),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _filterRow(
    BuildContext context,
    String label,
    List<String> options,
    String selected,
    ValueChanged<String> onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          SizedBox(
            width: 54,
            child: Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(right: 16),
              child: Row(
                children: [
                  for (final o in options)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onChanged(o),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: o == selected
                                ? CupertinoColors.activeBlue
                                    .resolveFrom(context)
                                : CupertinoColors.secondarySystemBackground
                                    .resolveFrom(context),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            o,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: o == selected
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: o == selected
                                  ? CupertinoColors.white
                                  : CupertinoColors.label.resolveFrom(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedSection(BuildContext context) {
    final areas = _selected;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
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
              children: [
                Expanded(
                  child: Text(
                    '已选 ${areas.length} 个馆区（按顺序轮询）',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (areas.isNotEmpty)
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 24),
                    onPressed: () => setState(() => areas.clear()),
                    child: const Text(
                      '清空',
                      style: TextStyle(
                        fontSize: 13,
                        color: CupertinoColors.systemRed,
                      ),
                    ),
                  ),
              ],
            ),
            if (areas.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '点击下方馆区卡片加入轮询队列，编号即轮询顺序',
                  style: TextStyle(
                    fontSize: 12,
                    color: CupertinoColors.secondaryLabel.resolveFrom(context),
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < areas.length; i++)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 5),
                        decoration: BoxDecoration(
                          color: CupertinoColors.activeBlue
                              .resolveFrom(context)
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${i + 1}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: CupertinoColors.activeBlue,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _areaName(areas[i]),
                              style: const TextStyle(fontSize: 12),
                            ),
                            GestureDetector(
                              onTap: () =>
                                  setState(() => areas.removeAt(i)),
                              child: const Padding(
                                padding: EdgeInsets.only(left: 4),
                                child: Icon(
                                  CupertinoIcons.xmark,
                                  size: 11,
                                  color: CupertinoColors.secondaryLabel,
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
        ),
      ),
    );
  }

  Widget _buildAreaCard(BuildContext context, SeatAreaInfo a) {
    final idx = _selected.indexOf(a.id);
    final selected = idx >= 0;
    final stat = _ctrl.areaStats[a.id];
    final blue = CupertinoColors.activeBlue.resolveFrom(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _toggle(a.id),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: CupertinoColors.secondarySystemBackground.resolveFrom(context),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? blue
                  : CupertinoColors.separator.resolveFrom(context),
              width: selected ? 1.4 : 0.5,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: CupertinoColors.systemOrange
                      .resolveFrom(context)
                      .withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      CupertinoIcons.book_fill,
                      size: 22,
                      color: CupertinoColors.systemOrange,
                    ),
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        a.building,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: CupertinoColors.systemOrange,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            a.name,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (a.floor.isNotEmpty)
                          Text(
                            a.floor,
                            style: TextStyle(
                              fontSize: 13,
                              color: CupertinoColors.secondaryLabel
                                  .resolveFrom(context),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '馆区 ID: ${a.id}',
                      style: TextStyle(
                        fontSize: 12,
                        color: CupertinoColors.secondaryLabel
                            .resolveFrom(context),
                      ),
                    ),
                    const SizedBox(height: 6),
                    _statLine(context, stat),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              CupertinoButton(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: const Size(0, 32),
                color: selected
                    ? blue
                    : blue.withValues(alpha: 0.12),
                onPressed: () => _toggle(a.id),
                child: Text(
                  selected ? '已选 ${idx + 1}' : '选择',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: selected ? CupertinoColors.white : blue,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statLine(BuildContext context, SeatAreaStat? stat) {
    if (stat == null) {
      return Text(
        '空闲数未查询（点击右上「查询空闲」）',
        style: TextStyle(
          fontSize: 12,
          color: CupertinoColors.tertiaryLabel.resolveFrom(context),
        ),
      );
    }
    if (stat.error != null) {
      return Text(
        stat.error!,
        style: const TextStyle(
          fontSize: 12,
          color: CupertinoColors.systemOrange,
        ),
      );
    }
    final freeColor = stat.free > 0
        ? CupertinoColors.systemGreen.resolveFrom(context)
        : CupertinoColors.systemRed.resolveFrom(context);
    return Row(
      children: [
        Text(
          '座位 ${stat.total}  空闲 ',
          style: TextStyle(
            fontSize: 13,
            color: CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
        ),
        Text(
          '${stat.free}',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: freeColor,
          ),
        ),
        if (stat.slot.isNotEmpty)
          Flexible(
            child: Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Text(
                stat.slot,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: CupertinoColors.tertiaryLabel.resolveFrom(context),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
