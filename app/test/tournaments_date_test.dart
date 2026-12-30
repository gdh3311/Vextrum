import 'package:champions_meta_lab/pages/tournaments_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tournament dates keep the listed day and tolerate missing data', () {
    expect(tournamentDateLabel('2026-12-13'), '2026.12.13');
    expect(tournamentDateLabel('2026-12-13T00:10:00+09:00'), '2026.12.13');
    for (final value in [null, '', 'bad', 'not-a-date', 42]) {
      expect(tournamentDateLabel(value), '—');
    }
  });
}
