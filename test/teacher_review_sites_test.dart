import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuckzju/modules/selection/selection_models.dart';
import 'package:fuckzju/modules/selection/selection_plans_api.dart';

void main() {
  group('TeacherReviewSiteConfig', () {
    test('内置站点配置包含 4 个站点与对应拉取脚本', () {
      final raw = File('assets/teacher_review_sites.json').readAsStringSync();
      final config = TeacherReviewSiteConfig.parseText(raw);
      expect(config.sites.length, 4);
      expect(config.scripts.length, 4);
      expect(
        config.sites.map((s) => s.id),
        [
          'chalaoshi_main',
          'chalaoshi_mirror',
          'chalaoshi_arpa1',
          'chalaoshi_arpa2',
        ],
      );

      final main = config.sites[0];
      expect(main.name, '查老师主站');
      expect(main.baseUrl, 'https://chalaoshi.de/');
      expect(main.searchPath, '/search');
      expect(main.teacherPath, 't/{id}/');
      expect(
        main.uri(query: '张永平').toString(),
        'https://chalaoshi.de/search?q=%E5%BC%A0%E6%B0%B8%E5%B9%B3',
      );
      expect(
        main.uri(teacherId: '9375').toString(),
        'https://chalaoshi.de/t/9375/',
      );

      final mirror = config.sites[1];
      expect(mirror.baseUrl, 'https://chalaoshi.yangshu233.space/');
      expect(mirror.searchPath, isNull);
      expect(mirror.teacherPath, 't/{id}');
      expect(mirror.actionLabel(query: '左红'), '进入后搜索“左红”');
      expect(
        mirror.uri(teacherId: '2619').toString(),
        'https://chalaoshi.yangshu233.space/t/2619',
      );

      for (final site in config.sites) {
        final script = config.scriptForSite(site);
        expect(script, isNotNull, reason: '${site.id} 缺少绑定脚本');
        expect(script!.source.trim(), isNotEmpty);
        expect(script.usage, isNotEmpty);
        expect(script.filename, endsWith('.py'));
      }
      expect(
        config.scriptForSite(main)!.source,
        contains('api.chalaoshi.de/comments'),
      );
      expect(
        config.scriptForSite(mirror)!.source,
        contains('api/search?q='),
      );

      final again = TeacherReviewSiteConfig.parseText(
        jsonEncode(config.toJson()),
      );
      expect(again.sites.length, 4);
      expect(again.scripts.length, 4);
      expect(again.scripts.first.source, config.scripts.first.source);
      expect(
          again.scriptForSite(again.sites[1])!.filename, 'chalaoshi_mirror.py');
    });

    test('内置资产与 server 数据及脚本文件保持一致', () {
      final asset = TeacherReviewSiteConfig.parseText(
        File('assets/teacher_review_sites.json').readAsStringSync(),
      );
      final serverRaw = jsonDecode(
        File('server/data/teacher_review_sites.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final serverSites = (serverRaw['sites'] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final serverScripts = (serverRaw['scripts'] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      expect(
        serverSites.map((e) => e['id']).toList(),
        asset.sites.map((e) => e.id).toList(),
      );
      expect(serverScripts.length, asset.scripts.length);
      for (final s in serverScripts) {
        final filename = '${s['sourceFile'] ?? s['filename']}';
        final file = File('server/scripts/$filename');
        expect(file.existsSync(), isTrue, reason: '缺少脚本 $filename');
        final assetScript = asset.scripts.firstWhere(
          (e) => e.filename == '${s['filename']}',
        );
        expect(assetScript.source, file.readAsStringSync());
      }
    });

    test('支持 BOM、拒绝空站点或非法 JSON', () {
      final raw = jsonEncode({
        'version': 'v1',
        'sites': [
          {
            'id': 's1',
            'name': '站点',
            'baseUrl': 'https://example.com/',
            'note': '',
          },
        ],
        'scripts': [],
      });
      final parsed = TeacherReviewSiteConfig.parseText('\uFEFF$raw');
      expect(parsed.sites.single.id, 's1');
      expect(parsed.scripts, isEmpty);
      expect(
        () => TeacherReviewSiteConfig.parseText('{"sites": []}'),
        throwsFormatException,
      );
      expect(
        () => TeacherReviewSiteConfig.parseText('[1,2]'),
        throwsFormatException,
      );
      expect(
        () => TeacherReviewSiteConfig.parseText('{bad'),
        throwsFormatException,
      );
    });

    test('代码内置站点作为配置加载失败时的兜底', () {
      expect(teacherReviewSites.length, 4);
      expect(teacherReviewSites.first.id, 'chalaoshi_main');
      expect(teacherReviewSites.first.scriptId, 'chalaoshi_main');
    });
  });

  group('TeacherReviewBook', () {
    test('拆分多教师姓名并优先精确匹配', () {
      final book = TeacherReviewBook.fromJson(
        jsonDecode(File('assets/teacher_reviews.json').readAsStringSync())
            as Map<String, dynamic>,
      );
      expect(book.teachers.length, 8);
      expect(
        TeacherReviewBook.splitTeacherNames('张永平, 左红（助教）、赵晖'),
        ['张永平', '左红', '赵晖'],
      );
      expect(TeacherReviewBook.splitTeacherNames(''), isEmpty);
      expect(book.findByName('左红')?.name, '左红');
      expect(book.findByName('张永平、左红')?.name, '张永平');
      expect(book.findByName('不存在'), isNull);
    });
  });

  group('SelectionPlansApi.reviewConfigUri', () {
    test('按服务地址拼接查老师站点接口', () {
      expect(
        SelectionPlansApi.reviewConfigUri('http://127.0.0.1:8765').toString(),
        'http://127.0.0.1:8765/api/teacher-review-sites',
      );
      expect(
        SelectionPlansApi.reviewConfigUri('http://192.168.1.2:8765/base/')
            .toString(),
        'http://192.168.1.2:8765/base/api/teacher-review-sites',
      );
      expect(
        SelectionPlansApi.reviewConfigUri(
          'http://127.0.0.1:8765/api/selection-plans',
        ).toString(),
        'http://127.0.0.1:8765/api/teacher-review-sites',
      );
      expect(
        SelectionPlansApi.reviewConfigUri(
          'http://127.0.0.1:8765/api/teacher-review-sites',
        ).toString(),
        'http://127.0.0.1:8765/api/teacher-review-sites',
      );
      expect(
        SelectionPlansApi.reviewConfigUri(
          'http://127.0.0.1:8765/data/plans.json',
        ).toString(),
        'http://127.0.0.1:8765/data/teacher_review_sites.json',
      );
    });
  });
}
