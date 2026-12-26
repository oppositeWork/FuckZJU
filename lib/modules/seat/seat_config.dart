class SeatConfig {
  bool useUnifiedAccount;
  String username;
  String password;
  String cookie;
  String token;
  int area;
  List<int> areas;
  String date;
  String start;
  String end;
  List<String> seatNames;
  Map<String, List<String>> seatsByArea;
  bool fallbackAny;
  List<String> labels;
  List<String> excludeSeats;
  double interval;
  int maxSeconds;
  String openAt;
  bool watchOnly;

  SeatConfig({
    this.useUnifiedAccount = true,
    this.username = '',
    this.password = '',
    this.cookie = '',
    this.token = '',
    this.area = 58,
    List<int>? areas,
    this.date = '',
    this.start = '',
    this.end = '',
    List<String>? seatNames,
    Map<String, List<String>>? seatsByArea,
    this.fallbackAny = false,
    List<String>? labels,
    List<String>? excludeSeats,
    this.interval = 1.5,
    this.maxSeconds = 300,
    this.openAt = '',
    this.watchOnly = false,
  })  : areas = areas ?? [],
        seatNames = seatNames ?? [],
        seatsByArea = seatsByArea ?? {},
        labels = labels ?? [],
        excludeSeats = excludeSeats ?? [];

  List<int> get targetAreas {
    final raw = areas.isEmpty ? [area] : areas;
    final out = <int>[];
    for (final a in raw) {
      if (a > 0 && !out.contains(a)) out.add(a);
    }
    return out.isEmpty ? [58] : out;
  }

  /// 该馆区要盯的座位号：seats_by_area 优先，其次全局 seat_names。
  List<String> wantedSeats(int area) {
    final by = seatsByArea['$area'];
    final raw = (by != null && by.isNotEmpty) ? by : seatNames;
    return raw
        .map((e) => e.trim().toUpperCase())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  static List<String> parseSeatList(dynamic raw) {
    if (raw == null) return [];
    if (raw is String) {
      return raw
          .split(RegExp(r'[,，\s]+'))
          .map((e) => e.trim().toUpperCase())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (raw is Iterable) {
      return raw
          .map((e) => '$e'.trim().toUpperCase())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return [];
  }

  Map<String, dynamic> toJson() => {
        'useUnifiedAccount': useUnifiedAccount,
        'username': username,
        'password': password,
        'cookie': cookie,
        'token': token,
        'area': area,
        'areas': areas,
        'date': date,
        'start': start,
        'end': end,
        'seat_names': seatNames,
        'seats_by_area': seatsByArea,
        'fallback_any': fallbackAny,
        'labels': labels,
        'exclude_seats': excludeSeats,
        'interval': interval,
        'max_seconds': maxSeconds,
        'open_at': openAt,
        'watch_only': watchOnly,
      };

  factory SeatConfig.fromJson(Map<String, dynamic> json) {
    final cfg = SeatConfig();
    cfg.useUnifiedAccount = json['useUnifiedAccount'] as bool? ?? true;
    cfg.username = '${json['username'] ?? ''}';
    cfg.password = '${json['password'] ?? ''}';
    cfg.cookie = '${json['cookie'] ?? ''}';
    cfg.token = '${json['token'] ?? ''}';
    cfg.area = int.tryParse('${json['area'] ?? 58}') ?? 58;
    cfg.areas = (json['areas'] as Iterable?)
            ?.map((e) => int.tryParse('$e') ?? 0)
            .where((e) => e > 0)
            .toList() ??
        [];
    cfg.date = '${json['date'] ?? ''}';
    cfg.start = '${json['start'] ?? ''}';
    cfg.end = '${json['end'] ?? ''}';
    cfg.seatNames = parseSeatList(json['seat_names']);
    final sba = json['seats_by_area'];
    if (sba is Map) {
      for (final e in sba.entries) {
        cfg.seatsByArea['${e.key}'] = parseSeatList(e.value);
      }
    }
    cfg.fallbackAny = json['fallback_any'] == true || json['fallback_any'] == 'true';
    cfg.labels = parseSeatList(json['labels']);
    cfg.excludeSeats = parseSeatList(json['exclude_seats']);
    cfg.interval = (double.tryParse('${json['interval'] ?? 1.5}') ?? 1.5);
    if (cfg.interval < 0.3) cfg.interval = 1.5;
    cfg.maxSeconds = int.tryParse('${json['max_seconds'] ?? 300}') ?? 300;
    if (cfg.maxSeconds < 5) cfg.maxSeconds = 300;
    cfg.openAt = '${json['open_at'] ?? ''}';
    cfg.watchOnly = json['watch_only'] == true || json['watch_only'] == 'true';
    return cfg;
  }
}
