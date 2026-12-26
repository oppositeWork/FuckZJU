import 'selection_models.dart';

/// xk_conflict.py 的 Dart 移植：冲突分层 / 退课解锁 / 学分账。
class SelectionSolver {
  static AnalysisResult analyze({
    required List<SelectedCourse> selected,
    required Map<String, List<TeachingClass>> queried,
    required List<String> allCandidateCodes,
    required Set<String> droppable,
    required Map<String, double> catalogCredits,
    double? baseCredits,
    DateTime? now,
    CourseCoverage coverage = const CourseCoverage(),
    Map<String, String> candidateNames = const {},
  }) {
    // 与 xk_conflict.py 的 load_kb 一致：按课程号聚合已选课，合并同课程号的多个时段。
    final selSlots = <String, List<CourseSlot>>{};
    final selXf = <String, double>{};
    final selName = <String, String>{};
    for (final c in selected) {
      if (c.kcdm.isEmpty) continue;
      selSlots.putIfAbsent(c.kcdm, () => []).addAll(c.slots);
      selName.putIfAbsent(c.kcdm, () => c.kcmc);
      if (c.xf > 0) selXf[c.kcdm] = c.xf;
    }
    final selectedCodes = selSlots.keys.toList();
    final droppableList =
        selectedCodes.where((c) => droppable.contains(c)).toList()..sort();
    final droppableSet = droppableList.toSet();
    final fixedList =
        selectedCodes.where((c) => !droppableSet.contains(c)).toList()..sort();

    double sumXf() {
      var s = 0.0;
      for (final c in selectedCodes) {
        final xf = selXf[c] ?? 0;
        s += xf;
      }
      return s;
    }

    final base = baseCredits ?? sumXf();

    List<String> selectedCoverersOf(String targetCode, String targetName) {
      final out = <String>[];
      for (final sc in selectedCodes) {
        if (sc == targetCode) continue;
        if (coverage.covers(
          coverCode: sc,
          coverName: selName[sc] ?? '',
          targetCode: targetCode,
          targetName: targetName,
        )) {
          out.add(sc);
        }
      }
      out.sort();
      return out;
    }

    final all = <AnalyzedClass>[];
    final covered = <AnalyzedClass>[];
    final coveredCodes = <String, List<String>>{};
    final notOpen = <String>[];
    final codes = queried.keys.toList()..sort();
    for (final code in codes) {
      final classes = queried[code] ?? const <TeachingClass>[];
      if (classes.isEmpty) {
        final coverers = selectedCoverersOf(code, candidateNames[code] ?? '');
        if (coverers.isNotEmpty) {
          coveredCodes[code] = coverers;
        } else {
          notOpen.add(code);
        }
        continue;
      }
      for (final cls in classes) {
        final coveredBy = selectedCoverersOf(cls.kcdm, cls.kcmc);
        if (coveredBy.isNotEmpty) {
          covered.add(AnalyzedClass(
            cls: cls,
            blockers: const [],
            needDrop: const [],
            blockedByFixed: const [],
            coveredBy: coveredBy,
          ));
          continue;
        }
        final coveredSelected = <String>[];
        for (final sc in selectedCodes) {
          if (sc == cls.kcdm) continue;
          if (coverage.covers(
            coverCode: cls.kcdm,
            coverName: cls.kcmc,
            targetCode: sc,
            targetName: selName[sc] ?? '',
          )) {
            coveredSelected.add(sc);
          }
        }
        coveredSelected.sort();
        final blockers = <String>[];
        for (final sc in selectedCodes) {
          final slots = selSlots[sc] ?? const <CourseSlot>[];
          var hit = false;
          for (final x in cls.slots) {
            for (final y in slots) {
              if (x.conflictsWith(y)) {
                hit = true;
                break;
              }
            }
            if (hit) break;
          }
          if (hit) blockers.add(sc);
        }
        blockers.sort();
        final needDrop = blockers.where(droppableSet.contains).toList()..sort();
        final byFixed =
            blockers.where((b) => !droppableSet.contains(b)).toList()..sort();
        all.add(AnalyzedClass(
          cls: cls,
          blockers: blockers,
          needDrop: needDrop,
          blockedByFixed: byFixed,
          coveredSelected: coveredSelected,
        ));
      }
    }
    covered.sort((a, b) {
      final c = a.kcdm.compareTo(b.kcdm);
      return c != 0 ? c : a.cls.jsxm.compareTo(b.cls.jsxm);
    });

    final free = <AnalyzedClass>[];
    final hopeless = <AnalyzedClass>[];
    final unlockMap = <int, List<AnalyzedClass>>{};
    for (final a in all) {
      if (a.blockers.isEmpty) {
        free.add(a);
      } else if (a.blockedByFixed.isNotEmpty) {
        hopeless.add(a);
      } else {
        unlockMap.putIfAbsent(a.needDrop.length, () => []).add(a);
      }
    }

    // 每个可退课的“解锁贡献”：只算退这一门就能解锁的课。
    final contribution = <String, List<String>>{};
    for (final d in droppableList) {
      final codes = <String>{};
      for (final a in all) {
        if (a.blockers.isNotEmpty &&
            a.blockedByFixed.isEmpty &&
            a.needDrop.length == 1 &&
            a.needDrop.first == d) {
          codes.add(a.kcdm);
        }
      }
      contribution[d] = codes.toList()..sort();
    }

    // 枚举可退子集：退 N 门能解锁哪些课，以及相对少退一门的新增。
    final subsets = <SubsetUnlock>[];
    if (droppableList.length <= 12) {
      final unlockedByCombo = <String, Set<String>>{};
      // 用 join 的 key 避免可变 list 作为 map key 的歧义。
      String k(List<String> combo) => combo.join(',');
      for (var n = 0; n <= droppableList.length; n++) {
        for (final combo in _combinations(droppableList, n)) {
          final set = combo.toSet();
          final codes = <String>{};
          for (final a in all) {
            if (a.blockers.isNotEmpty && a.blockers.every(set.contains)) {
              codes.add(a.kcdm);
            }
          }
          unlockedByCombo[k(combo)] = codes;
          subsets.add(SubsetUnlock(
            drop: combo,
            unlockedCodes: codes.toList()..sort(),
            newlyCodes: const [],
          ));
        }
      }
      // 回填 newlyCodes（size >= 2 相对每个 size-1 子集的并集）。
      for (var i = 0; i < subsets.length; i++) {
        final s = subsets[i];
        if (s.drop.length < 2) continue;
        final prev = <String>{};
        for (var j = 0; j < s.drop.length; j++) {
          final sub = List<String>.from(s.drop)..removeAt(j);
          prev.addAll(unlockedByCombo[k(sub)] ?? const <String>{});
        }
        final newly = s.unlockedCodes.where((c) => !prev.contains(c)).toList();
        subsets[i] = SubsetUnlock(
          drop: s.drop,
          unlockedCodes: s.unlockedCodes,
          newlyCodes: newly,
        );
      }
    }

    // 学分账：退 needDrop + 加这门。
    final plans = <CreditPlan>[];
    final ordered = <AnalyzedClass>[
      ...free,
      for (final k in unlockMap.keys.toList()..sort()) ...unlockMap[k]!,
    ];
    for (final a in ordered) {
      final add = catalogCredits[a.kcdm];
      if (add == null) continue;
      var lost = 0.0;
      for (final d in a.needDrop) {
        lost += catalogCredits[d] ?? selXf[d] ?? 0;
      }
      final total = base - lost + add;
      plans.add(CreditPlan(
        kcdm: a.kcdm,
        jsxm: a.cls.jsxm,
        drop: a.needDrop,
        total: double.parse(total.toStringAsFixed(2)),
      ));
    }
    plans.sort((a, b) => b.total.compareTo(a.total));

    final notQueried = <String>[];
    for (final c in allCandidateCodes) {
      if (queried.containsKey(c)) continue;
      final coverers = selectedCoverersOf(c, candidateNames[c] ?? '');
      if (coverers.isNotEmpty) {
        coveredCodes[c] = coverers;
      } else {
        notQueried.add(c);
      }
    }
    notQueried.sort();

    return AnalysisResult(
      at: now ?? DateTime.now(),
      baseCredits: double.parse(base.toStringAsFixed(2)),
      droppable: droppableList,
      fixed: fixedList,
      free: free,
      unlock: unlockMap,
      hopeless: hopeless,
      notOpen: notOpen..sort(),
      notQueried: notQueried,
      covered: covered,
      coveredCodes: coveredCodes,
      contribution: contribution,
      subsets: subsets,
      plans: plans,
      queriedClassCount: all.length + covered.length,
    );
  }

  static Iterable<List<T>> _combinations<T>(List<T> items, int n) sync* {
    if (n == 0) {
      yield <T>[];
      return;
    }
    if (n > items.length) return;
    for (var i = 0; i <= items.length - n; i++) {
      for (final rest in _combinations(items.sublist(i + 1), n - 1)) {
        yield <T>[items[i], ...rest];
      }
    }
  }
}
