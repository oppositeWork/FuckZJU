import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

class SeatAreaInfo {
  final int id;
  final String name;
  final String building;

  const SeatAreaInfo({
    required this.id,
    required this.name,
    required this.building,
  });

  String get floor => SeatAreaCatalog.floorOf(name);

  String get fullName => building.isEmpty ? name : '$building · $name';
}

class SeatBuildingInfo {
  final String name;
  final List<SeatAreaInfo> areas;

  const SeatBuildingInfo({required this.name, required this.areas});
}

/// 从 assets/seat_areas.json 加载图书馆馆舍与馆区目录。
class SeatAreaCatalog {
  static List<SeatBuildingInfo>? _cache;
  static Map<int, SeatAreaInfo>? _byId;

  static Future<List<SeatBuildingInfo>> load() async {
    if (_cache != null) return _cache!;
    final buildings = <SeatBuildingInfo>[];
    final byId = <int, SeatAreaInfo>{};
    try {
      final text = await rootBundle.loadString('assets/seat_areas.json');
      final j = jsonDecode(text);
      final raw = (j is Map && j['buildings'] is List)
          ? j['buildings'] as List
          : const [];
      for (final b in raw) {
        if (b is! Map) continue;
        final bName = '${b['name'] ?? ''}';
        final areas = <SeatAreaInfo>[];
        for (final a
            in (b['areas'] is List ? b['areas'] as List : const [])) {
          if (a is! Map) continue;
          final id = int.tryParse('${a['id']}') ?? 0;
          final name = '${a['name'] ?? ''}';
          if (id <= 0 || name.isEmpty) continue;
          final info = SeatAreaInfo(id: id, name: name, building: bName);
          areas.add(info);
          byId[id] = info;
        }
        if (areas.isNotEmpty) {
          buildings.add(SeatBuildingInfo(name: bName, areas: areas));
        }
      }
    } catch (_) {}
    _cache = buildings;
    _byId = byId;
    return buildings;
  }

  static Future<Map<int, SeatAreaInfo>> loadById() async {
    await load();
    return _byId ?? {};
  }

  /// 从馆区名称推断楼层：优先「X层」，否则取三位房间号首位（如 301 → 三层）。
  static String floorOf(String name) {
    final m = RegExp(r'(负一层|[一二三四五六七八九十]+层)').firstMatch(name);
    if (m != null) return m.group(1)!;
    final d = RegExp(r'^(\d)').firstMatch(name.trim());
    if (d != null) {
      const labels = {
        '1': '一层',
        '2': '二层',
        '3': '三层',
        '4': '四层',
        '5': '五层',
        '6': '六层',
        '7': '七层',
        '8': '八层',
        '9': '九层',
      };
      return labels[d.group(1)] ?? '';
    }
    return '';
  }

  static int floorRank(String floor) {
    if (floor.isEmpty) return 99;
    if (floor.startsWith('负')) return -1;
    final map = {
      '一': 1,
      '二': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
      '十': 10,
    };
    final ch = floor[0];
    return map[ch] ?? 99;
  }
}
