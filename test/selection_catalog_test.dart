import 'dart:convert';
import 'dart:io';

import 'package:fuckzju/modules/selection/selection_models.dart';
import 'package:fuckzju/modules/selection/selection_plans_api.dart';
import 'package:fuckzju/modules/selection/selection_solver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CourseCatalog', () {
    test('内置培养方案按五类分类并可往返序列化', () {
      final raw = File('assets/selection_courses.json').readAsStringSync();
      final catalog = CourseCatalog.parseText(raw);
      expect(catalog.plans.length, 363);
      expect(
        catalog.plansOf(PlanCategory.main).map((p) => p.id),
        containsAll([
          'xinji',
          'main_pe',
          'main_ideology',
          'main_liberal',
          'plan2026_001',
        ]),
      );
      expect(catalog.plansOf(PlanCategory.main).length, 113);
      expect(
        catalog.plansOf(PlanCategory.minorDegree).map((p) => p.id),
        containsAll([
          'cs_degree',
          'finance_degree',
          'plan2026_001_minor_degree',
          'plan2026_005_minor_degree',
        ]),
      );
      expect(catalog.plansOf(PlanCategory.minorDegree).length, 52);
      expect(
        catalog.plansOf(PlanCategory.minor).map((p) => p.id),
        containsAll(['cs_minor', 'plan2026_001_minor']),
      );
      expect(catalog.plansOf(PlanCategory.minor).length, 70);
      expect(
        catalog.plansOf(PlanCategory.microMinor).map((p) => p.id),
        containsAll(['cs_micro', 'plan2026_001_micro_minor']),
      );
      expect(catalog.plansOf(PlanCategory.microMinor).length, 87);
      expect(
        catalog.plansOf(PlanCategory.transfer).map((p) => p.id),
        containsAll([
          'transfer_cs',
          'transfer_isee',
          'transfer_econ',
          'transfer_college_01',
          'transfer_course_coverage',
        ]),
      );
      expect(catalog.plansOf(PlanCategory.transfer).length, 41);
      expect(catalog.byCode.length, 4140);
      expect(catalog.byCode['CS1001G']?.name, 'C程序设计基础及实验');
      expect(catalog.byCode.containsKey('CS1003G'), isFalse);

      final official = catalog.plans.firstWhere((p) => p.id == 'plan2026_001');
      expect(official.name, '汉语言文学');
      expect(official.courses.length, greaterThan(70));
      expect(official.courses.first.code, 'MARX1003G');
      expect(official.courses.first.name, '习近平新时代中国特色社会主义思想概论');
      expect(official.courses.first.credits, 3.0);
      expect(official.courses.first.term, '一(秋冬)');
      expect(official.courses.first.category, '思政');
      expect(official.courses.first.required, isTrue);
      expect(official.courses.first.selectable, isTrue);
      expect(official.courses.every((c) => c.selectable), isTrue);
      expect(official.hasSelectableCourses, isTrue);
      expect(
        official.courses.map((c) => c.category).toSet(),
        containsAll([
          '思政',
          '体育',
          '通识',
          '专业基础',
          '专业必修',
          '专业选修',
          '专业实践',
          '专业毕业论文',
          '个性修读',
        ]),
      );
      final worldLit =
          official.courses.firstWhere((c) => c.name == '世界文学史');
      expect(worldLit.code, 'LIT3019M');
      expect(worldLit.category, '专业必修');
      expect(worldLit.required, isTrue);
      expect(worldLit.term, '三(春夏)');
      final futureHealth =
          catalog.plans.firstWhere((p) => p.id == 'plan2026_109');
      expect(futureHealth.name, '医学试验班（未来健康创新班）');
      expect(futureHealth.courses.length, greaterThan(40));
      expect(futureHealth.courses.any((c) => c.code.isNotEmpty), isTrue);
      expect(futureHealth.courses.every((c) => c.selectable), isTrue);
      final minorMicro = catalog.plans
          .firstWhere((p) => p.id == 'plan2026_001_micro_minor');
      expect(minorMicro.name, '汉语言文学（微辅修）');
      expect(minorMicro.category, PlanCategory.microMinor);
      expect(minorMicro.courses.length, 15);
      expect(minorMicro.courses.every((c) => c.selectable), isTrue);
      expect(minorMicro.courses.every((c) => c.category == '微辅修'), isTrue);
      final minorPlan =
          catalog.plans.firstWhere((p) => p.id == 'plan2026_001_minor');
      expect(minorPlan.name, '汉语言文学（辅修）');
      expect(minorPlan.category, PlanCategory.minor);
      expect(minorPlan.courses.length, 20);
      expect(minorPlan.courses.every((c) => c.selectable), isTrue);
      final minorDegree = catalog.plans
          .firstWhere((p) => p.id == 'plan2026_001_minor_degree');
      expect(minorDegree.name, '汉语言文学（辅修学位）');
      expect(minorDegree.category, PlanCategory.minorDegree);
      expect(minorDegree.courses.length, greaterThan(50));
      expect(minorDegree.courses.every((c) => c.selectable), isTrue);
      final autoMinor = catalog.plans
          .firstWhere((p) => p.id == 'plan2026_042_minor');
      expect(autoMinor.badge, '辅修 30.5 学分');
      expect(autoMinor.courses.length, greaterThan(9));
      final aircraftDegree = catalog.plans
          .firstWhere((p) => p.id == 'plan2026_048_minor_degree');
      expect(aircraftDegree.courses.length, greaterThan(10));
      expect(aircraftDegree.courses.every((c) => c.selectable), isTrue);
      for (final plan in catalog.plans.where(
        (p) =>
            p.id.startsWith('plan2026_') &&
            (p.category == PlanCategory.minorDegree ||
                p.category == PlanCategory.minor ||
                p.category == PlanCategory.microMinor),
      )) {
        expect(plan.courses, isNotEmpty, reason: plan.id);
        expect(plan.courses.every((c) => c.selectable), isTrue,
            reason: plan.id);
      }

      final gis = catalog.plans.firstWhere((p) => p.name == '地理信息科学');
      expect(gis.courses.map((c) => c.name), contains('GIS空间分析'));
      expect(gis.courses.map((c) => c.name), isNot(contains('析')));

      final coverage =
          catalog.plans.firstWhere((p) => p.id == 'transfer_course_coverage');
      expect(coverage.courses.length, 47);
      expect(coverage.courses.every((c) => !c.selectable), isTrue);
      expect(coverage.courses.any((c) => c.code == 'CS1241G'), isTrue);
      expect(
        catalog.plans.firstWhere((p) => p.id == 'xinji').hasSelectableCourses,
        isTrue,
      );

      final pe = catalog.plans.firstWhere((p) => p.id == 'main_pe');
      expect(pe.mainGroup, MainPlanGroup.pe);
      expect(pe.courses.length, 71);
      expect(
        pe.courses.map((c) => c.code),
        containsAll([
          'PPAE0018G',
          'PPAE0041G',
          'PPAE0061G',
          'PPAE1100G',
          'PPAE2005GZ',
        ]),
      );
      expect(pe.courses.firstWhere((c) => c.code == 'PPAE0041G').notes,
          '查苏生 9.66');
      expect(
          pe.courses.firstWhere((c) => c.code == 'PPAE1100G').required, isTrue);
      final xinji = catalog.plans.firstWhere((p) => p.id == 'xinji');
      expect(xinji.mainGroup, MainPlanGroup.major);
      expect(xinji.courses.map((c) => c.code), isNot(contains('PPAE1100G')));
      expect(official.mainGroup, MainPlanGroup.major);

      expect(catalog.coverage.rules.length, greaterThan(50));
      expect(
        catalog.coverage.covers(
          coverCode: 'MATH1102G',
          coverName: '数学分析Ⅱ',
          targetCode: 'MATH1136G',
          targetName: '微积分（甲）Ⅱ',
        ),
        isTrue,
      );
      expect(
        catalog.coverage.covers(
          coverCode: 'MATH1136G',
          coverName: '微积分（甲）Ⅱ',
          targetCode: 'MATH1102G',
          targetName: '数学分析Ⅱ',
        ),
        isFalse,
      );
      expect(
        catalog.coverage.covers(
          coverCode: '',
          coverName: '普通物理学实验Ⅰ',
          targetCode: 'PHY2005G',
          targetName: '大学物理实验',
        ),
        isTrue,
      );
      expect(
        catalog.coverage.covers(
          coverCode: '',
          coverName: '大学物理实验',
          targetCode: '',
          targetName: '普通物理学实验Ⅰ',
        ),
        isTrue,
      );

      final again = CourseCatalog.parseText(jsonEncode(catalog.toJson()));
      expect(again.plans.length, 363);
      expect(again.plansOf(PlanCategory.minor).length, 70);
      expect(again.plansOf(PlanCategory.minor).first.id, 'plan2026_001_minor');
      expect(again.plansOf(PlanCategory.minorDegree).length, 52);
      expect(again.plansOf(PlanCategory.microMinor).length, 87);
      expect(again.byCode['CS1001G']?.credits, 4.0);
      expect(again.byCode.length, 4140);
      expect(again.plans.firstWhere((p) => p.id == 'xinji').courses.length, 15);
      expect(
        again.plans.firstWhere((p) => p.id == 'main_pe').mainGroup,
        MainPlanGroup.pe,
      );
      expect(
        again.plans
            .firstWhere((p) => p.id == 'main_ideology')
            .courses
            .single
            .code,
        'MARX1009G',
      );
      expect(
        again.plans
            .firstWhere((p) => p.id == 'main_liberal')
            .courses
            .single
            .code,
        'PHIL0703G',
      );
      expect(again.coverage.rules.length, catalog.coverage.rules.length);
      final officialAgain =
          again.plans.firstWhere((p) => p.id == 'plan2026_001');
      expect(officialAgain.courses.length, official.courses.length);
      expect(officialAgain.courses.first.code, 'MARX1003G');
      expect(officialAgain.courses.first.term, '一(秋冬)');
      expect(officialAgain.courses.first.category, '思政');
      expect(officialAgain.courses.first.required, isTrue);
      expect(officialAgain.courses.first.selectable, isTrue);
      expect(officialAgain.mainGroup, MainPlanGroup.major);
    });

    test('体育课程可通过教务列表覆盖且保留已有备注', () {
      final raw = File('assets/selection_courses.json').readAsStringSync();
      final catalog = CourseCatalog.parseText(raw);
      final updated = catalog.withPeCourses([
        const CourseInfo(
          code: 'PPAE0041G',
          name: '太极拳（初级）',
          credits: 1.0,
          term: '春夏',
          category: '体育专项',
          xkkhTemplate: '4(2026-2027-2)-PPAE0041G',
          enrollDl: 'xk_8',
        ),
        const CourseInfo(
          code: 'PPAE9999G',
          name: '测试体育课',
          credits: 1.0,
          term: '春夏',
          category: '体育专项',
          xkkhTemplate: '4(2026-2027-2)-PPAE9999G',
          enrollDl: 'xk_8',
        ),
      ]);
      final pe = updated.plans.firstWhere((p) => p.id == 'main_pe');
      expect(pe.courses.map((c) => c.code), ['PPAE0041G', 'PPAE9999G']);
      expect(pe.courses.first.notes, '查苏生 9.66');
      expect(pe.courses.first.xkkhTemplate, '4(2026-2027-2)-PPAE0041G');
      expect(pe.courses.last.enrollDl, 'xk_8');
      final again = CourseCatalog.parseText(jsonEncode(updated.toJson()));
      final peAgain = again.plans.firstWhere((p) => p.id == 'main_pe');
      expect(peAgain.courses.last.xkkhTemplate, '4(2026-2027-2)-PPAE9999G');
    });

    test('旧版 tracks 会拆分到微辅修 / 辅修 / 辅修学位', () {
      final legacy = jsonEncode({
        'version': 'old',
        'tracks': [
          {
            'id': 'cs',
            'name': '计算机科学与技术',
            'badge': '微辅修 / 辅修',
            'description': '',
            'courses': [
              {'code': 'A1', 'name': '微课', 'category': '微辅修'},
              {'code': 'B1', 'name': '辅课', 'category': '辅修专业'},
              {'code': 'C1', 'name': '学位课', 'category': '辅修学位'},
            ],
          },
          {
            'id': 'xinji',
            'name': '信计',
            'courses': [
              {'code': 'X1', 'name': '主修', 'category': '必修'},
            ],
          },
        ],
      });
      final c = CourseCatalog.parseText(legacy);
      expect(
        c.plans.map((p) => p.id),
        unorderedEquals(['xinji', 'cs_micro', 'cs_minor', 'cs_degree']),
      );
      expect(
        c.plans.firstWhere((p) => p.id == 'cs_micro').courses.length,
        1,
      );
      expect(
        c.plans
            .firstWhere((p) => p.id == 'cs_minor')
            .courses
            .map((e) => e.code),
        ['A1', 'B1'],
      );
      expect(
        c.plans.firstWhere((p) => p.id == 'cs_degree').category,
        PlanCategory.minorDegree,
      );
    });

    test('支持单个方案对象与 categories 包装', () {
      final single = CourseCatalog.parseText(jsonEncode({
        'name': '测试方案',
        'category': '微辅修',
        'requirements': '要求一\n要求二',
        'courses': [
          {'kch': 'abc1', 'kcmc': '测试课', 'xf': '2.5'},
        ],
      }));
      expect(single.plans.single.category, PlanCategory.microMinor);
      expect(single.plans.single.courses.single.code, 'ABC1');
      expect(single.plans.single.courses.single.credits, 2.5);
      expect(single.plans.single.requirements.length, 2);

      final grouped = CourseCatalog.parseText(jsonEncode({
        'categories': {
          '主修': [
            {'code': 'M1', 'name': '主修课'},
          ],
          '转专业要求': [
            {'code': 'T1', 'name': '转专业先修'},
          ],
        },
      }));
      expect(
        grouped.plansOf(PlanCategory.main).single.courses.single.code,
        'M1',
      );
      expect(
        grouped.plansOf(PlanCategory.transfer).single.courses.single.code,
        'T1',
      );
    });

    test('支持无代码的仅信息课程且不进入可查询课程表', () {
      final c = CourseCatalog.parseText(jsonEncode({
        'plans': [
          {
            'id': 'info_plan',
            'name': '信息方案',
            'category': 'main',
            'courses': [
              {'code': 'CS9999', 'name': '可查询课'},
              {'name': '仅信息核心课', 'category': '专业核心课程', 'selectable': false},
            ],
          },
        ],
      }));
      final plan = c.plans.single;
      expect(plan.courses.length, 2);
      expect(plan.courses.last.code, isEmpty);
      expect(plan.courses.last.selectable, isFalse);
      expect(plan.selectableCourses.map((e) => e.code), ['CS9999']);
      expect(c.byCode.keys, ['CS9999']);
      expect(c.codesForTracks({'info_plan'}), ['CS9999']);
    });

    test('兼容 BOM 与 data 包装', () {
      final inner = {
        'data': {
          'plans': [
            {
              'id': 'p1',
              'name': 'P1',
              'category': '辅修学位',
              'courses': [
                {'code': 'Z1', 'name': 'Z'},
              ],
            },
          ],
        },
      };
      final c = CourseCatalog.parseText('\uFEFF${jsonEncode(inner)}');
      expect(c.plans.single.category, PlanCategory.minorDegree);
    });

    test('非法 JSON 与空方案会被拒绝', () {
      expect(() => CourseCatalog.parseText('{bad'), throwsFormatException);
      expect(
        () => CourseCatalog.parseText('{"plans": []}'),
        throwsFormatException,
      );
    });
  });

  group('CourseCoverage fallback', () {
    test('缺少顶层 courseCoverage 时从覆盖方案备注推导', () {
      final c = CourseCatalog.parseText(jsonEncode({
        'version': 'old',
        'plans': [
          {
            'id': 'transfer_course_coverage',
            'name': '转专业课程覆盖关系',
            'category': 'transfer',
            'courses': [
              {
                'code': 'MATH1102G',
                'name': '数学分析Ⅱ',
                'selectable': false,
              },
              {
                'code': 'MATH1136G',
                'name': '微积分（甲）Ⅱ',
                'selectable': false,
                'notes': '可覆盖/替代：数学分析Ⅱ、微积分（甲）Ⅱ',
              },
            ],
          },
        ],
      }));
      expect(c.coverage.rules.length, 2);
      expect(
        c.coverage.covers(
          coverCode: 'MATH1102G',
          coverName: '数学分析Ⅱ',
          targetCode: 'MATH1136G',
          targetName: '微积分（甲）Ⅱ',
        ),
        isTrue,
      );
    });
  });

  group('SelectionSolver coverage', () {
    SelectedCourse sel(String code, String name, double xf) => SelectedCourse(
          kcdm: code,
          kcmc: name,
          jsxm: '',
          sksj: '周一第1,2节',
          skdd: '',
          xxq: '',
          xkkh: code,
          xf: xf,
          slots: CourseSlot.parse('周一第1,2节'),
        );
    TeachingClass cls(String code, String name) => TeachingClass(
          kcdm: code,
          kcmc: name,
          jsxm: '教师',
          sksj: '周一第1,2节',
          xxq: '',
          rs: '10/30',
          mxdx: '',
          jxfs: '',
          xkkh: 'jx-$code',
          zxs: '',
          slots: CourseSlot.parse('周一第1,2节'),
        );

    CourseCoverage coverage() => CourseCoverage.fromJson({
          'rules': [
            {
              'target': 'MATH1136G',
              'name': '微积分（甲）Ⅱ',
              'coverers': [
                {'code': 'MATH1102G', 'name': '数学分析Ⅱ'},
                {'code': 'MATH1136G', 'name': '微积分（甲）Ⅱ'},
              ],
            },
            {
              'target': 'MATH1102G',
              'name': '数学分析Ⅱ',
              'coverers': [
                {'code': 'MATH1102G', 'name': '数学分析Ⅱ'},
              ],
            },
          ],
        });

    test('已选上位课程覆盖候选低位课程时不再算冲突或退课解锁', () {
      final r = SelectionSolver.analyze(
        selected: [sel('MATH1102G', '数学分析Ⅱ', 5)],
        queried: {
          'MATH1136G': [cls('MATH1136G', '微积分（甲）Ⅱ')],
        },
        allCandidateCodes: ['MATH1136G'],
        droppable: {'MATH1102G'},
        catalogCredits: {'MATH1102G': 5, 'MATH1136G': 5},
        coverage: coverage(),
        candidateNames: {'MATH1136G': '微积分（甲）Ⅱ'},
      );
      expect(r.covered.length, 1);
      expect(r.covered.single.coveredBy, ['MATH1102G']);
      expect(r.free, isEmpty);
      expect(r.unlock, isEmpty);
      expect(r.hopeless, isEmpty);
      expect(r.notOpen, isEmpty);
      expect(r.queriedClassCount, 1);
    });

    test('候选上位课程覆盖已选低位课程时标记替代关系并进入退课解锁', () {
      final r = SelectionSolver.analyze(
        selected: [sel('MATH1136G', '微积分（甲）Ⅱ', 5)],
        queried: {
          'MATH1102G': [cls('MATH1102G', '数学分析Ⅱ')],
        },
        allCandidateCodes: ['MATH1102G'],
        droppable: {'MATH1136G'},
        catalogCredits: {'MATH1102G': 5, 'MATH1136G': 5},
        coverage: coverage(),
        candidateNames: {'MATH1102G': '数学分析Ⅱ'},
      );
      expect(r.covered, isEmpty);
      expect(r.unlock[1]?.length, 1);
      final a = r.unlock[1]!.single;
      expect(a.needDrop, ['MATH1136G']);
      expect(a.coveredSelected, ['MATH1136G']);
    });

    test('已覆盖的未开或未查询课程不再列入缺课清单', () {
      final notOpen = SelectionSolver.analyze(
        selected: [sel('MATH1102G', '数学分析Ⅱ', 5)],
        queried: {'MATH1136G': []},
        allCandidateCodes: ['MATH1136G'],
        droppable: {},
        catalogCredits: {},
        coverage: coverage(),
        candidateNames: {'MATH1136G': '微积分（甲）Ⅱ'},
      );
      expect(notOpen.notOpen, isEmpty);
      expect(notOpen.coveredCodes['MATH1136G'], ['MATH1102G']);

      final unqueried = SelectionSolver.analyze(
        selected: [sel('MATH1102G', '数学分析Ⅱ', 5)],
        queried: {},
        allCandidateCodes: ['MATH1136G'],
        droppable: {},
        catalogCredits: {},
        coverage: coverage(),
        candidateNames: {'MATH1136G': '微积分（甲）Ⅱ'},
      );
      expect(unqueried.notQueried, isEmpty);
      expect(unqueried.coveredCodes['MATH1136G'], ['MATH1102G']);
    });
  });

  group('SelectionPlansApi', () {
    test('服务地址归一化与接口路径拼接', () {
      expect(
        SelectionPlansApi.normalizeBaseUrl('127.0.0.1:8765/'),
        'http://127.0.0.1:8765',
      );
      expect(
        SelectionPlansApi.normalizeBaseUrl('https://example.com/plans/'),
        'https://example.com/plans',
      );
      expect(SelectionPlansApi.normalizeBaseUrl('ftp://example.com'), '');
      expect(SelectionPlansApi.normalizeBaseUrl('   '), '');
      expect(
        SelectionPlansApi.catalogUri('http://127.0.0.1:8765').toString(),
        'http://127.0.0.1:8765/api/selection-plans',
      );
      expect(
        SelectionPlansApi.catalogUri('http://192.168.1.2:8765/base/')
            .toString(),
        'http://192.168.1.2:8765/base/api/selection-plans',
      );
      expect(
        SelectionPlansApi.catalogUri('http://127.0.0.1:8765/plans.json')
            .toString(),
        'http://127.0.0.1:8765/plans.json',
      );
      expect(
        SelectionPlansApi.catalogUri(
                'http://127.0.0.1:8765/api/selection-plans')
            .toString(),
        'http://127.0.0.1:8765/api/selection-plans',
      );
    });
  });
}
