import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuckzju/modules/selection/selection_models.dart';
import 'package:fuckzju/modules/selection/teacher_review_online.dart';

void main() {
  group('TeacherReviewOnlineService 解析', () {
    test('解析离线版搜索 JSON 并优先镜像站', () {
      final hits = TeacherReviewOnlineService.parseMirrorSearch(
        jsonEncode([
          {
            'id': 6945,
            '姓名': '霍宇驰',
            '学院': '计算机科学与技术学院',
            '评分_display': '9.2',
          },
          {'id': 0, '姓名': '', '学院': ''},
        ]),
      );
      expect(hits.length, 1);
      expect(hits.single.tid, '6945');
      expect(hits.single.name, '霍宇驰');
      expect(hits.single.dept, '计算机科学与技术学院');
      expect(hits.single.ratingText, '9.2');

      const main = TeacherReviewSite(
        id: 'chalaoshi_main',
        name: '主站',
        baseUrl: 'https://chalaoshi.de/',
        note: '',
      );
      const mirror = TeacherReviewSite(
        id: 'chalaoshi_mirror',
        name: '离线版',
        baseUrl: 'https://chalaoshi.yangshu233.space/',
        note: '',
      );
      const backup = TeacherReviewSite(
        id: 'chalaoshi_arpa1',
        name: '备用',
        baseUrl: 'https://example.com/',
        note: '',
      );
      final ordered = TeacherReviewOnlineService.orderedSites([
        main,
        backup,
        mirror,
      ]);
      expect(ordered.map((s) => s.id).toList(), [
        'chalaoshi_mirror',
        'chalaoshi_main',
        'chalaoshi_arpa1',
      ]);
    });

    test('解析离线版教师页信息、课程与评论', () {
      const html = '''
      <h1>张永平</h1>
      <span class="info-label">学院</span>
      <span class="info-value">公共管理学院</span>
      <span class="info-label">综合评分</span>
      <span class="info-value score">9.32</span>
      <span class="info-label">评分人数</span>
      <span class="info-value">21</span>
      <table>
        <tr class="course-row" data-course-name="大学写作——写作·社会">
        <tr class="course-row" data-course-name="大学写作——写作·社会">
        <tr class="course-row" data-course-name="' + courseName + '">
        <tr class="course-row" data-course-name="高等数学 &amp; 应用">
      </table>
      <div class="comment-item">
        <p class="comment-content">好老师！！！&lt;3</p>
        <div class="comment-meta">
          <span class="likes">热度: 7</span>
          <span>发布时间: 2024-10-17 13:30</span>
        </div>
      </div>
      <div class="comment-item">
        <p class="comment-content">第二条<br>评论</p>
        <div class="comment-meta">
          <span class="likes">热度: 2</span>
          <span>发布时间: 2025-01-19 05:57</span>
        </div>
      </div>
      ''';
      final review = TeacherReviewOnlineService.parseMirrorTeacher(
        html,
        tid: '9375',
        source: '查老师离线版（在线）',
      );
      expect(review.name, '张永平');
      expect(review.dept, '公共管理学院');
      expect(review.rating, 9.32);
      expect(review.rateCount, 21);
      expect(review.commentCount, 2);
      expect(review.courses, '大学写作——写作·社会 / 高等数学 & 应用');
      expect(review.comments.first.likes, 7);
      expect(review.comments.first.date, '2024.10.17');
      expect(review.comments.first.text, '好老师！！！<3');
      expect(review.comments.last.text, '第二条 评论');
      expect(review.source, '查老师离线版（在线）');
    });

    test('解析主站搜索、教师页与评论', () {
      const searchHtml = '''
      <div class="item" onclick="window.location='/t/9375/'"><h3>张永平</h3><p>公共管理学院</p><h2>9.32</h2></div>
      <hr>
      <div class="item" onclick="window.location='/t/1/'"><h3>其他</h3><p>某学院</p><h2>8.0</h2></div>
      <hr>
      ''';
      final hits = TeacherReviewOnlineService.parseMainSearch(searchHtml);
      expect(hits.length, 2);
      expect(hits.first.tid, '9375');
      expect(hits.first.name, '张永平');
      expect(hits.first.dept, '公共管理学院');
      expect(hits.first.ratingText, '9.32');

      const teacherHtml = '''
      <h3>张永平</h3>
      <p>浙江大学</p>
      <p>公共管理学院</p>
      <div class="right"><h2>9.32</h2></div>
      <span>21 人参与评分</span>
      <span>61.9% 的人认为该老师会点名</span>
      <div class="rate-windows"></div>
      ''';
      const commentsHtml = '''
      <div class="hidden" id="comment-page">
        <div class="left"><p>准备充分</p></div>
        <p class="3-count">3</p>
        <span>发布于&nbsp;2024-10-17</span>
      </div>
      <div class="hidden" id="comment-page">
        <div class="left"><p>第二条 &amp; 评论</p></div>
        <p class="8-count">8</p>
        <span>发布于 2025/01/19</span>
      </div>
      ''';
      final review = TeacherReviewOnlineService.parseMainTeacher(
        teacherHtml,
        commentsHtml: commentsHtml,
        tid: '9375',
        source: '查老师主站（在线）',
      );
      expect(review.name, '张永平');
      expect(review.dept, '公共管理学院');
      expect(review.rating, 9.32);
      expect(review.rateCount, 21);
      expect(review.rollCall, 61.9);
      expect(review.commentCount, 2);
      expect(review.comments.first.likes, 8);
      expect(review.comments.first.date, '2025.01.19');
      expect(review.comments.first.text, '第二条 & 评论');
      expect(review.comments.last.text, '准备充分');
    });

    test('外部字段清洗与截断', () {
      final longComment = List.filled(1300, '长').join();
      final html = '''
      <h1> 测试&nbsp;教师 </h1>
      <span class="info-label">综合评分</span>
      <span class="info-value">not-a-number</span>
      <div class="comment-item">
        <p class="comment-content">$longComment</p>
        <div class="comment-meta">发布时间: 2024-1-2</div>
      </div>
      ''';
      final review = TeacherReviewOnlineService.parseMirrorTeacher(
        html,
        tid: '1',
      );
      expect(review.name, '测试 教师');
      expect(review.rating, 0);
      expect(review.comments.single.text.length, 1201);
      expect(review.comments.single.text.endsWith('…'), isTrue);
      expect(review.comments.single.date, '2024.1.2');
    });
  });
}
