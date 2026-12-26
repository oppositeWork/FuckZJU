import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fuckzju/modules/common/crypto_utils.dart';
import 'package:fuckzju/modules/elang/elang_ai.dart';
import 'package:fuckzju/modules/elang/elang_captcha.dart';
import 'package:fuckzju/modules/elang/elang_client.dart';
import 'package:fuckzju/modules/elang/elang_crypto.dart';
import 'package:fuckzju/modules/elang/elang_models.dart';

ElangQuestion _q({
  required int id,
  required int typeId,
  required String answer,
  int resourceId = 0,
}) {
  return ElangQuestion(
    id: id,
    typeId: typeId,
    title: 'q$id',
    optionsAnswer: answer,
    resourceId: resourceId,
    options: [
      for (final label in ['A', 'B', 'C', 'D'])
        ElangOption(label, 'option $label'),
    ],
  );
}

void main() {
  test('elangSignHeaders sorts params and ignores nulls', () {
    final headers = elangSignHeaders({
      'sid': 291413,
      'resource_id': '1577',
      'keyword': null,
    });
    expect(headers['checkParams'], 'resource_id,sid');
    expect(headers['checkSign'], '0264ae432d92ebc74c4e73c5248c162d');

    final auth = elangSignHeaders({'code': 'abc123'});
    expect(auth['checkParams'], 'code');
    expect(auth['checkSign'], '7e6d2a76db4674493e703f35db539d8c');
  });

  test('elangDecryptJobs decrypts AES-CBC base64 JSON array', () {
    final plain = jsonEncode([
      {
        'id': 11,
        'type_id': 1,
        'title': 'question',
        'options_answer': 'B',
        'options': [
          {'label': 'A', 'title': 'a'},
          {'label': 'B', 'title': 'b'},
        ],
      },
    ]);
    final cipher = aesCbcEncryptBase64(elangJobAesKey, elangJobAesKey, plain);
    final jobs = elangDecryptJobs(cipher);
    expect(jobs, hasLength(1));
    final q = ElangQuestion.fromJson(jobs.first);
    expect(q.id, 11);
    expect(q.isSingle, isTrue);
    expect(q.options, hasLength(2));
    expect(q.options[1].title, 'b');
  });

  test('elangStripHtml keeps line structure and decodes entities', () {
    const html = '<p>Hello&nbsp;world</p><p>A &amp; B<br/>line2</p>';
    expect(elangStripHtml(html), 'Hello world\nA & B\nline2');
  });

  test('elangNormalizeAnswer normalizes single and multi choices', () {
    final opts = [
      const ElangOption('A', 'a'),
      const ElangOption('B', 'b'),
      const ElangOption('C', 'c'),
      const ElangOption('D', 'd'),
    ];
    expect(elangNormalizeAnswer(' b ', opts, multi: false), 'B');
    expect(elangNormalizeAnswer('c,a', opts, multi: true), 'A,C');
    expect(elangNormalizeAnswer('CA', opts, multi: true), 'A,C');
    expect(() => elangNormalizeAnswer('', opts, multi: false),
        throwsFormatException);
    expect(() => elangNormalizeAnswer('AB', opts, multi: false),
        throwsFormatException);
    expect(() => elangNormalizeAnswer('E', opts, multi: true),
        throwsFormatException);
  });

  test('elangBuildPayload marks right answers and keeps resource id', () {
    final questions = [
      _q(id: 1, typeId: 1, answer: 'B'),
      _q(id: 2, typeId: 4, answer: 'A,C', resourceId: 99),
    ];
    final payload = elangBuildPayload(
      questions,
      {1: 'B', 2: 'A,C'},
      sid: 291413,
      resourceId: 1577,
    );
    expect(payload, hasLength(2));
    expect(payload[0]['user_id'], '291413');
    expect(payload[0]['lable'], 'B');
    expect(payload[0]['answer'], 'B');
    expect(payload[0]['is_right'], 1);
    expect(payload[0]['resource_id'], 1577);
    expect(payload[1].containsKey('lable'), isFalse);
    expect(payload[1]['is_right'], 1);
    expect(payload[1]['resource_id'], 99);

    final wrong = elangBuildPayload(
      questions,
      {1: 'A', 2: 'A,C'},
      sid: 1,
      resourceId: 2,
    );
    expect(wrong[0]['is_right'], 0);

    expect(
      () => elangBuildPayload(
        [_q(id: 3, typeId: 9, answer: 'A')],
        {3: 'A'},
        sid: 1,
        resourceId: 2,
      ),
      throwsFormatException,
    );
  });

  test('elangFillBlankCount and elangIsFillRight follow protocol', () {
    final fill = ElangQuestion.fromJson({
      'id': 7673,
      'type_id': 2,
      'title':
          '<p>The greatest benefit brought about by the interstate system was __（1）__.</p>',
      'options':
          '[{"titleList":[{"title":"personal freedom of mobility"}],"label":1,"score":1,"title":"personal freedom of mobility"}]',
    });
    expect(elangFillBlankCount(fill), 1);
    expect(
      elangIsFillRight(
          'Personal freedom of mobility.', 'personal freedom of mobility'),
      1,
    );
    expect(elangIsFillRight('', 'anything'), 0);
    expect(elangIsFillRight('a b', 'B A'), 1);
    expect(elangIsFillRight('a c', 'A B'), 0);
    expect(elangIsFillRight('12 34', '12 34'), 1);
    expect(elangIsFillRight('34 12', '12 34'), 0);
    expect(elangIsFillRight('hello, world', 'Hello World'), 1);
    expect(elangIsFillRight('new york', 'New York & NYC'), 1);
    expect(elangIsFillRight('nyc', 'New York & NYC'), 1);
    expect(elangIsFillRight('boston', 'New York & NYC'), 0);

    final multiBlank = ElangQuestion.fromJson({
      'id': 1,
      'type_id': 2,
      'title': '<p>__（1）__ and _(2)__ and _(3)_</p>',
      'options': '[{"label":1,"title":"a"},{"label":2,"title":"b"}]',
    });
    expect(elangFillBlankCount(multiBlank), 3);
  });

  test('standard answers and payload cover every supported question type', () {
    final questions = [
      ElangQuestion.fromJson({
        'id': 1,
        'type_id': 1,
        'title': 'single',
        'options': '[{"label":"A","title":"a"},{"label":"B","title":"b"}]',
        'options_answer': 'B',
        'resource_id': 1577,
      }),
      ElangQuestion.fromJson({
        'id': 2,
        'type_id': 4,
        'title': 'multi',
        'options':
            '[{"label":"A","title":"a"},{"label":"B","title":"b"},{"label":"C","title":"c"}]',
        'options_answer': 'A,C',
      }),
      ElangQuestion.fromJson({
        'id': 3,
        'type_id': 2,
        'title': '<p>__（1）__ and _(2)__</p>',
        'options': '[{"label":1,"title":"foo"},{"label":2,"title":"bar"}]',
        'options_answer': null,
      }),
      ElangQuestion.fromJson({
        'id': 4,
        'type_id': 5,
        'title': '<p>__（1）__ and _(2)__</p>',
        'options':
            '[{"label":"A","title":"vigorous"},{"label":"I","title":"phenomenon"}]',
        'options_answer': [
          {'title': 'I', 'label': 1, 'score': 1},
          {'title': 'A', 'label': 2, 'score': 1},
        ],
      }),
      ElangQuestion.fromJson({
        'id': 5,
        'type_id': 7,
        'title': '<p>__（1）__ and _(2)__</p>',
        'options': '[]',
        'options_answer': [
          {
            'title': 'C',
            'label': 1,
            'options': [
              {'label': 'A', 'title': 'cases'},
              {'label': 'C', 'title': 'factors'},
            ],
          },
          {
            'title': 'A',
            'label': 2,
            'options': [
              {'label': 'A', 'title': 'But'},
              {'label': 'B', 'title': 'And'},
            ],
          },
        ],
      }),
      ElangQuestion.fromJson({
        'id': 6,
        'type_id': 8,
        'title': '<p>__（1）__</p>',
        'options': '[{"label":"A","title":"x"},{"label":"B","title":"y"}]',
        'options_answer': '[{"title":"B","label":1,"score":1}]',
      }),
      ElangQuestion.fromJson({
        'id': 7,
        'type_id': 3,
        'title': 'Why?',
        'options': '[]',
        'options_answer': 'Because it rained.',
      }),
      ElangQuestion.fromJson({
        'id': 8,
        'type_id': 6,
        'title': 'Explain.',
        'options': '[]',
        'options_answer': '  English answer  ',
      }),
    ];

    final answers = elangStandardAnswers(questions);
    expect(answers[1], 'B');
    expect(answers[2], 'A,C');
    expect(answers[3], 'foo|bar');
    expect(answers[4], 'I|A');
    expect(answers[5], 'C|A');
    expect(answers[6], 'B');
    expect(answers[7], 'Because it rained.');
    expect(answers[8], 'English answer');

    final payload = elangBuildPayload(
      questions,
      answers,
      sid: 291413,
      resourceId: 9999,
    );
    expect(payload, hasLength(11));

    expect(payload[0]['type_id'], 1);
    expect(payload[0]['lable'], 'B');
    expect(payload[0]['is_right'], 1);
    expect(payload[0]['resource_id'], 1577);

    expect(payload[1]['type_id'], 4);
    expect(payload[1].containsKey('lable'), isFalse);
    expect(payload[1]['answer'], 'A,C');
    expect(payload[1]['is_right'], 1);
    expect(payload[1]['resource_id'], 9999);

    expect(payload[2]['type_id'], 2);
    expect(payload[2]['lable'], 1);
    expect(payload[2]['answer'], 'foo');
    expect(payload[2]['is_right'], 1);
    expect(payload[3]['lable'], 2);
    expect(payload[3]['answer'], 'bar');
    expect(payload[3]['is_right'], 1);

    expect(payload[4]['type_id'], 5);
    expect(payload[4]['lable'], 1);
    expect(payload[4]['answer'], 'I-phenomenon');
    expect(payload[4]['is_right'], 1);
    expect(payload[5]['lable'], 2);
    expect(payload[5]['answer'], 'A-vigorous');
    expect(payload[5]['is_right'], 1);

    expect(payload[6]['type_id'], 7);
    expect(payload[6]['lable'], 1);
    expect(payload[6]['answer'], 'C-factors');
    expect(payload[6]['is_right'], 1);
    expect(payload[7]['lable'], 2);
    expect(payload[7]['answer'], 'A-But');
    expect(payload[7]['is_right'], 1);

    expect(payload[8]['type_id'], 8);
    expect(payload[8]['lable'], 1);
    expect(payload[8]['answer'], 'B-y');
    expect(payload[8]['is_right'], 1);

    expect(payload[9]['type_id'], 3);
    expect(payload[9].containsKey('lable'), isFalse);
    expect(payload[9]['answer'], 'Because it rained.');
    expect(payload[9]['is_right'], 0);

    expect(payload[10]['type_id'], 6);
    expect(payload[10]['answer'], 'English answer');
    expect(payload[10]['is_right'], 0);

    final wrong = elangBuildPayload(
      [questions[2], questions[3], questions[4]],
      {3: 'foo|baz', 4: 'A|I', 5: 'C|B'},
      sid: 1,
      resourceId: 2,
    );
    expect(wrong[0]['is_right'], 1);
    expect(wrong[1]['is_right'], 0);
    expect(wrong[2]['answer'], 'A-vigorous');
    expect(wrong[2]['is_right'], 0);
    expect(wrong[3]['answer'], 'I-phenomenon');
    expect(wrong[3]['is_right'], 0);
    expect(wrong[4]['is_right'], 1);
    expect(wrong[5]['answer'], 'B-And');
    expect(wrong[5]['is_right'], 0);
  });

  test('marker payload and unsupported question types', () {
    expect(elangMarkerPayload(sid: 291413, resourceId: 42), [
      {
        'user_id': '291413',
        'job_id': 0,
        'type_id': 999,
        'answer': '',
        'is_right': 1,
        'resource_id': 42,
      }
    ]);
    final unsupported = _q(id: 9, typeId: 9, answer: 'A');
    expect(unsupported.isSupported, isFalse);
    expect(
      () => elangBuildPayload([unsupported], {9: 'A'}, sid: 1, resourceId: 2),
      throwsFormatException,
    );
    expect(() => elangStandardAnswers([unsupported]), throwsFormatException);
  });

  test('ElangAiSolver.normalizeAnswerForQuestion covers all question types',
      () {
    final single = _q(id: 1, typeId: 1, answer: 'B');
    expect(ElangAiSolver.normalizeAnswerForQuestion(single, ' b '), 'B');
    final multi = _q(id: 2, typeId: 4, answer: 'A,C');
    expect(ElangAiSolver.normalizeAnswerForQuestion(multi, 'c, a'), 'A,C');

    final fill = ElangQuestion.fromJson({
      'id': 3,
      'type_id': 2,
      'title': '<p>__（1）__ and _(2)__</p>',
      'options': '[{"label":1,"title":"foo"},{"label":2,"title":"bar"}]',
    });
    expect(ElangAiSolver.normalizeAnswerForQuestion(fill, ' foo | bar '),
        'foo|bar');
    expect(() => ElangAiSolver.normalizeAnswerForQuestion(fill, 'foo'),
        throwsFormatException);
    expect(() => ElangAiSolver.normalizeAnswerForQuestion(fill, 'foo|'),
        throwsFormatException);

    final bank = ElangQuestion.fromJson({
      'id': 4,
      'type_id': 5,
      'title': '<p>__（1）__ and _(2)__</p>',
      'options':
          '[{"label":"A","title":"vigorous"},{"label":"I","title":"phenomenon"}]',
      'options_answer': '[{"title":"I","label":1},{"title":"A","label":2}]',
    });
    expect(ElangAiSolver.normalizeAnswerForQuestion(bank, 'phenomenon | A'),
        'I|A');
    expect(() => ElangAiSolver.normalizeAnswerForQuestion(bank, 'foo|A'),
        throwsFormatException);

    final grouped = ElangQuestion.fromJson({
      'id': 5,
      'type_id': 7,
      'title': '<p>__（1）__ and _(2)__</p>',
      'options': '[]',
      'options_answer': [
        {
          'title': 'C',
          'label': 1,
          'options': [
            {'label': 'A', 'title': 'cases'},
            {'label': 'C', 'title': 'factors'},
          ],
        },
        {
          'title': 'A',
          'label': 2,
          'options': [
            {'label': 'A', 'title': 'But'},
            {'label': 'B', 'title': 'And'},
          ],
        },
      ],
    });
    expect(ElangAiSolver.normalizeAnswerForQuestion(grouped, 'factors | b'),
        'C|B');
    expect(() => ElangAiSolver.normalizeAnswerForQuestion(grouped, 'C|Z'),
        throwsFormatException);

    final subjective = ElangQuestion.fromJson({
      'id': 6,
      'type_id': 3,
      'title': 'Why?',
      'options': '[]',
      'options_answer': '',
    });
    expect(
        ElangAiSolver.normalizeAnswerForQuestion(
            subjective, '  Because it rained.  '),
        'Because it rained.');
  });

  test('ElangAiSolver.completionUrl handles OpenAI-compatible bases', () {
    expect(ElangAiSolver.completionUrl(''),
        'https://api.openai.com/v1/chat/completions');
    expect(ElangAiSolver.completionUrl('https://api.openai.com'),
        'https://api.openai.com/v1/chat/completions');
    expect(ElangAiSolver.completionUrl('https://api.example.com/v1/'),
        'https://api.example.com/v1/chat/completions');
    expect(
        ElangAiSolver.completionUrl(
            'https://dashscope.aliyuncs.com/compatible-mode/v1'),
        'https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions');
    expect(ElangAiSolver.completionUrl('https://x.test/chat/completions'),
        'https://x.test/chat/completions');
    expect(ElangAiSolver.completionUrl('https://x.test/v2'),
        'https://x.test/v2/chat/completions');
  });

  test('ElangClient.extractOAuthCode supports query and hash redirects', () {
    expect(
      ElangClient.extractOAuthCode(
          Uri.parse('https://elang.zju.edu.cn/?code=abc123')),
      'abc123',
    );
    expect(
      ElangClient.extractOAuthCode(Uri.parse(
          'https://elang.zju.edu.cn/#/authLogin?code=xyz789&state=1')),
      'xyz789',
    );
    expect(
      ElangClient.extractOAuthCode(
          Uri.parse('https://elang.zju.edu.cn/#/authLogin?foo=1&code=qwe')),
      'qwe',
    );
    expect(
      ElangClient.extractOAuthCode(
          Uri.parse('https://elang.zju.edu.cn/#/authLogin')),
      isNull,
    );
  });

  test('elangTokenExpiry reads JWT exp', () {
    String b64(Map<String, dynamic> map) =>
        base64Url.encode(utf8.encode(jsonEncode(map))).replaceAll('=', '');
    final token = '${b64({'alg': 'HS256'})}.${b64({'exp': 1700000000})}.sig';
    final expiry = elangTokenExpiry(token);
    expect(expiry, isNotNull);
    expect(
      expiry!.millisecondsSinceEpoch,
      DateTime.utc(2023, 11, 14, 22, 13, 20).millisecondsSinceEpoch,
    );
    expect(elangTokenExpiry('not-a-jwt'), isNull);
  });

  test('ElangCaptchaOcr recognizes holdout captcha samples', () {
    const cases = {
      'cap-1798264493318-1.png': '0041',
      'cap-1798264494869-4.png': '1942',
      'cap-1798264500941-17.png': '3292',
      'cap-1798264501357-18.png': '9732',
    };
    for (final entry in cases.entries) {
      final bytes = File('test/fixtures/elang/${entry.key}').readAsBytesSync();
      final result = ElangCaptchaOcr.recognize(bytes);
      expect(result.code, entry.value, reason: entry.key);
      expect(result.confidence, greaterThanOrEqualTo(0.55), reason: entry.key);
      expect(result.margin, greaterThanOrEqualTo(0.05), reason: entry.key);
    }
  });
}
