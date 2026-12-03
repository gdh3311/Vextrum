import 'package:champions_meta_lab/pages/tier_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('tier board shows each tier with its pokemon, rank, change and estimate mark', (tester) async {
    Map<String, dynamic> mon(String id, String ko, int rank, {int? delta, num? ranker, bool est = false}) => {
          'id': id, 'name': id, 'ko': ko, 'types': ['Fire'], 'sprite': 'x', 'mega': null, 'rank': rank,
          'delta': delta, 'ranker': ranker, 'rankerTeams': 3, 'style': '물리 어태커', 'score': .9,
          if (est) 'estimated': true,
        };
    await tester.pumpWidget(ProviderScope(
      overrides: [
        tierListProvider.overrideWith((ref) async => {
              'basis': 'rank+ranker', 'rankerSeason': 'M8', 'rankerTeams': 44,
              'tiers': [
                {'tier': 'S', 'mons': [mon('heatran', '히드런', 2, est: true), mon('sneasler', '포푸니크', 5, delta: 3, ranker: 38.6)]},
                {'tier': 'A', 'mons': [mon('rillaboom', '고릴타', 1, delta: -2, ranker: 27.3)]},
              ],
            }),
      ],
      child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: TierBoard()))),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('S'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);
    expect(find.text('히드런'), findsOneWidget);
    expect(find.text('▲3'), findsOneWidget);
    expect(find.text('▼2'), findsOneWidget);
    expect(find.text(' *'), findsOneWidget);
    expect(find.textContaining('M8'), findsOneWidget);
  });
}
