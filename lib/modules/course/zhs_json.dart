Map<String, dynamic> asMap(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

List<dynamic> asList(dynamic v) => v is List ? v : const [];

bool truthy(dynamic v) {
  if (v == null || v == false) return false;
  if (v is num) return v != 0;
  if (v is String) return v.isNotEmpty;
  if (v is List) return v.isNotEmpty;
  if (v is Map) return v.isNotEmpty;
  return true;
}

double numOf(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? 0;
  return 0;
}

/// 按 keys 逐层取值，支持 Map 的字符串键与 List 的整数下标。
dynamic dig(dynamic o, List<dynamic> keys, [dynamic def]) {
  dynamic cur = o;
  for (final k in keys) {
    if (cur is Map && cur.containsKey(k)) {
      cur = cur[k];
    } else if (cur is List && k is int && k >= 0 && k < cur.length) {
      cur = cur[k];
    } else {
      return def;
    }
  }
  return cur;
}
