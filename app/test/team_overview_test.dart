import 'package:champions_meta_lab/pages/team_guide.dart';
import 'package:champions_meta_lab/pages/team_summary.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _tile(String key, String label, int count, String status, {List<String> kinds = const []}) => {
      'key': key, 'label': label, 'count': count, 'kinds': kinds, 'status': status, 'note': '',
      'who': [for (var i = 0; i < count; i++) '포켓몬$i'],
    };

void main() {
  testWidgets('team overview shows role counts, serious issues and a link to the rest', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final analysis = {
      'summary': [
        _tile('physical', '물리 공격수', 3, 'ok'),
        _tile('speedcontrol', '스피드 컨트롤', 0, 'missing'),
        _tile('intimidate', '위협', 2, 'many'),
        _tile('fakeout', '속이다', 1, 'ok', kinds: ['속이기']),
      ],
      'warnings': [
        {'kind': 'type', 'type': 'Ground', 'severity': 'high', 'text': '3마리가 Ground 타입에 약점', 'detail': 'A, B, C'},
        {'kind': 'role', 'severity': 'mid', 'text': '스피드 컨트롤이 없습니다', 'detail': '설명'},
        {'kind': 'role', 'severity': 'low', 'text': '빠진 역할: 유도', 'detail': '설명'},
      ],
    };
    late WidgetRef captured;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(builder: (context, ref, _) {
            captured = ref;
            return SingleChildScrollView(child: TeamOverview(analysis));
          }),
        ),
      ),
    ));
    await tester.pump();

    expect(find.text('팀 요약'), findsOneWidget);
    expect(find.text('3마리'), findsOneWidget);
    expect(find.text('0마리'), findsOneWidget);
    expect(find.text('중복'), findsOneWidget);
    expect(find.text('충분'), findsNWidgets(2));
    expect(find.text('꼭 확인할 문제'), findsOneWidget);
    // 등급이 낮은 참고 사항은 요약에 올리지 않고 분석 탭으로 보낸다.
    expect(find.textContaining('빠진 역할'), findsNothing);
    expect(find.textContaining('땅 타입에 약점'), findsOneWidget);
    await tester.tap(find.text('그 밖의 문제 1건 더 보기 (약점 · 상성 분석)'));
    await tester.pump();
    expect(captured.read(teamTabProvider), 'analysis');
  });
}
