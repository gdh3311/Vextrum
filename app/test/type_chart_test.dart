import 'dart:convert';
import 'dart:io';

import 'package:champions_meta_lab/pages/type_chart_page.dart';
import 'package:champions_meta_lab/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: Scaffold(body: TypeChartPage()))));
    await tester.pump();

    expect(find.text('타입 상성표'), findsWidgets);
    // 기본 선택: 불꽃 → 풀/강철 = 4배
    expect(find.text('×4'), findsWidgets);
    expect(find.text('효과가 엄청나다!!'), findsWidgets);

    // 퀴즈: 아무 답이나 고르면 결과와 '다음 문제'가 나온다.
    await tester.ensureVisible(find.text('상성 퀴즈'));
    await tester.tap(find.text('×1').last);
    await tester.pumpAndSettle();
    expect(find.text('다음 문제'), findsOneWidget);
    await tester.tap(find.text('다음 문제'));
    await tester.pumpAndSettle();
    expect(find.text('다음 문제'), findsNothing);
  });
}
