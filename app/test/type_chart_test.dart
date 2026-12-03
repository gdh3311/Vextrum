import 'dart:convert';
import 'dart:io';

import 'package:champions_meta_lab/api.dart';
import 'package:champions_meta_lab/pages/type_chart_page.dart';
import 'package:champions_meta_lab/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _mons = [
  {'id': 'garchomp', 'name': 'Garchomp', 'ko': '한카리아스', 'sprite': 'Garchomp', 'types': ['Dragon', 'Ground'],
    'eligible': true, 'ranks': {'Doubles': 3}},
];

void main() {
  test('app type chart matches the backend chart', () {
    // test/fixtures/type_chart.json 은 backend/app/typechart.py 의 _CHART 를 그대로 내보낸 것.
    final backend = (jsonDecode(File('test/fixtures/type_chart.json').readAsStringSync()) as Map)
        .map((k, v) => MapEntry(k as String, (v as Map).map((d, m) => MapEntry(d as String, (m as num).toDouble()))));
    expect(typeChart.keys.toSet(), typeKo.keys.toSet());
    for (final a in typeKo.keys) {
      expect(typeChart[a], backend[a] ?? const {}, reason: a);
    }
  });

  test('dual types multiply', () {
    expect(typeMultiplier('Ice', ['Dragon', 'Ground']), 4);
    expect(typeMultiplier('Fire', ['Water', 'Rock']), .25);
    expect(typeMultiplier('Electric', ['Water', 'Ground']), 0);
    expect(multLabel(.25), '¼');
  });

  testWidgets('type chart page renders, reads cells and runs the quiz', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1500, 2200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        eligiblePokemonProvider.overrideWith((ref) async => _mons),
        speedPoolProvider.overrideWith((ref) async => _speeds),
      ],
      child: const MaterialApp(home: Scaffold(body: TypeChartPage())),
    ));
    await tester.pump();
    await tester.pump();

    expect(find.text('타입 상성표'), findsWidgets);
    // 기본 선택: 불꽃 → 풀/강철 = 4배
    expect(find.text('×4'), findsWidgets);
    expect(find.text('효과가 엄청나다!!'), findsWidgets);

    // 퀴즈: 아무 답이나 고르면 결과와 '다음 문제'가 나온다.
    await tester.ensureVisible(find.text('상성 퀴즈'));
    await tester.tap(find.text('×1').first);
    await tester.pumpAndSettle();
    expect(find.text('다음 문제'), findsOneWidget);
    await tester.tap(find.text('다음 문제'));
    await tester.pumpAndSettle();
    expect(find.text('다음 문제'), findsNothing);
  });

  testWidgets('pokemon type quiz: pick types, check, and the streak counts', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1500, 2400);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        eligiblePokemonProvider.overrideWith((ref) async => _mons),
        speedPoolProvider.overrideWith((ref) async => _speeds),
      ],
      child: const MaterialApp(home: Scaffold(body: TypeChartPage())),
    ));
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.text('포켓몬 타입 맞히기'), findsOneWidget);
    expect(find.text('한카리아스'), findsOneWidget);
    final quiz = find.ancestor(of: find.text('포켓몬 타입 맞히기'), matching: find.byType(Card)).first;
    Finder inQuiz(String text) => find.descendant(of: quiz, matching: find.text(text));

    await tester.ensureVisible(inQuiz('힌트'));
    await tester.tap(inQuiz('힌트'));
    await tester.pump();
    expect(inQuiz('타입 2개'), findsOneWidget);

    await tester.tap(inQuiz('드래곤'));
    await tester.tap(inQuiz('땅'));
    await tester.pump();
    await tester.tap(inQuiz('확인'));
    await tester.pumpAndSettle();
    expect(find.textContaining('정답! 한카리아스의 타입은'), findsOneWidget);
    expect(inQuiz('연속 1'), findsOneWidget);

    // 다음 문제에서 틀리면 연속이 0으로
    await tester.tap(inQuiz('다음 포켓몬'));
    await tester.pumpAndSettle();
    await tester.tap(inQuiz('불꽃'));
    await tester.pump();
    await tester.tap(inQuiz('확인'));
    await tester.pumpAndSettle();
    expect(find.textContaining('아쉬워요'), findsOneWidget);
    expect(inQuiz('연속 0'), findsOneWidget);
  });

  testWidgets('speed quiz: tapping the faster pokemon reveals speeds and counts the streak', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1500, 2600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        eligiblePokemonProvider.overrideWith((ref) async => _mons),
        speedPoolProvider.overrideWith((ref) async => _speeds),
      ],
      child: const MaterialApp(home: Scaffold(body: TypeChartPage())),
    ));
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    final quiz = find.ancestor(of: find.text('누가 더 빠를까'), matching: find.byType(Card)).first;
    Finder inQuiz(String text) => find.descendant(of: quiz, matching: find.text(text));
    expect(inQuiz('빠름'), findsOneWidget);
    expect(inQuiz('스피드 200'), findsNothing);
    await tester.ensureVisible(inQuiz('빠름'));
    await tester.tap(inQuiz('빠름'));
    await tester.pumpAndSettle();
    expect(inQuiz('정답!'), findsOneWidget);
    expect(inQuiz('스피드 200'), findsOneWidget);
    expect(inQuiz('연속 1'), findsOneWidget);
  });

}

final _speeds = <Map<String, dynamic>>[
  {'id': 'a', 'name': 'Fast', 'ko': '빠름', 'sprite': 'x', 'types': ['Electric'], 'rank': 1, 'base': 130,
   'stat': 200, 'speed': 200, 'points': 32, 'nature': 'Timid', 'natureKo': '겁쟁이', 'item': null, 'scarf': false, 'mega': false},
  {'id': 'b', 'name': 'Slow', 'ko': '느림', 'sprite': 'y', 'types': ['Water'], 'rank': 2, 'base': 30,
   'stat': 50, 'speed': 50, 'points': 0, 'nature': 'Brave', 'natureKo': '용감', 'item': null, 'scarf': false, 'mega': false},
];
