// Verifies calendar-tile statistics for the "Average over" selector: tiles
// align to Mon–Sun weeks, ISO fortnights, months, quarters, and years; the
// first and last tiles are partial; tiles with no points are skipped.
import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/features/analysis/analysis_chart_widgets.dart';

ChartPoint _point(DateTime date, double value) =>
    ChartPoint(date: date, value: value);

void main() {
  test('weekly tiles run Monday through Sunday with partial edges', () {
    // 2026-10-01 is a Thursday, so the first tile is the partial week
    // starting Monday Sep 28.
    final points = [
      for (var day = 1; day <= 12; day++)
        _point(DateTime.utc(2026, 10, day), day.toDouble()),
    ];

    final stats = chartPeriodStats(points, AnalysisAverageWindow.oneWeek);

    expect(stats, hasLength(3));
    expect(stats[0].start, DateTime.utc(2026, 9, 28));
    expect(stats[0].end, DateTime.utc(2026, 10, 4));
    expect(stats[1].start, DateTime.utc(2026, 10, 5));
    expect(stats[1].end, DateTime.utc(2026, 10, 11));
    expect(stats[2].start, DateTime.utc(2026, 10, 12));
    expect(stats[2].end, DateTime.utc(2026, 10, 18));
    // Partial tiles average whatever they hold.
    expect(stats[0].average, (1 + 2 + 3 + 4) / 4);
    expect(stats[0].minimum, 1);
    expect(stats[0].maximum, 4);
    expect(stats[1].average, (5 + 6 + 7 + 8 + 9 + 10 + 11) / 7);
    expect(stats[2].average, 12);
  });

  test(
    'fortnight tiles pair ISO weeks and continue across year boundaries',
    () {
      // ISO week 1 of 2026 starts Monday Dec 29, 2025, so the 2026 fortnight
      // grid is [Dec 29–Jan 11], [Jan 12–25], [Jan 26–Feb 8], …
      final points = [
        _point(DateTime.utc(2026, 1, 2), 1),
        _point(DateTime.utc(2026, 1, 12), 2),
        _point(DateTime.utc(2026, 1, 20), 3),
        _point(DateTime.utc(2026, 1, 26), 4),
      ];

      final stats = chartPeriodStats(points, AnalysisAverageWindow.twoWeeks);

      expect(stats, hasLength(3));
      expect(stats[0].start, DateTime.utc(2025, 12, 29));
      expect(stats[0].end, DateTime.utc(2026, 1, 11));
      expect(stats[1].start, DateTime.utc(2026, 1, 12));
      expect(stats[1].end, DateTime.utc(2026, 1, 25));
      expect(stats[2].start, DateTime.utc(2026, 1, 26));
      expect(stats[2].end, DateTime.utc(2026, 2, 8));

      // Late-December dates belong to the next ISO year's week 1, and the
      // grid stays continuous: Dec 28, 2025 ends one fortnight, Dec 30
      // starts the next.
      final boundary = chartPeriodStats([
        _point(DateTime.utc(2025, 12, 28), 1),
        _point(DateTime.utc(2025, 12, 30), 2),
      ], AnalysisAverageWindow.twoWeeks);
      expect(boundary, hasLength(2));
      expect(boundary[0].start, DateTime.utc(2025, 12, 15));
      expect(boundary[0].end, DateTime.utc(2025, 12, 28));
      expect(boundary[1].start, DateTime.utc(2025, 12, 29));
    },
  );

  test('monthly, quarterly, and yearly tiles use calendar boundaries', () {
    final months = chartPeriodStats([
      _point(DateTime.utc(2026, 3, 5), 1),
      _point(DateTime.utc(2026, 3, 20), 2),
      _point(DateTime.utc(2026, 4, 1), 3),
    ], AnalysisAverageWindow.oneMonth);
    expect(months, hasLength(2));
    expect(months[0].start, DateTime.utc(2026, 3, 1));
    expect(months[0].end, DateTime.utc(2026, 3, 31));
    expect(months[1].start, DateTime.utc(2026, 4, 1));
    expect(months[1].end, DateTime.utc(2026, 4, 30));

    final quarters = chartPeriodStats([
      _point(DateTime.utc(2026, 2, 1), 1),
      _point(DateTime.utc(2026, 4, 10), 2),
    ], AnalysisAverageWindow.threeMonths);
    expect(quarters, hasLength(2));
    expect(quarters[0].start, DateTime.utc(2026, 1, 1));
    expect(quarters[0].end, DateTime.utc(2026, 3, 31));
    expect(quarters[1].start, DateTime.utc(2026, 4, 1));
    expect(quarters[1].end, DateTime.utc(2026, 6, 30));

    final years = chartPeriodStats([
      _point(DateTime.utc(2025, 6, 1), 1),
      _point(DateTime.utc(2026, 2, 1), 2),
    ], AnalysisAverageWindow.oneYear);
    expect(years, hasLength(2));
    expect(years[0].start, DateTime.utc(2025, 1, 1));
    expect(years[0].end, DateTime.utc(2025, 12, 31));
    expect(years[1].start, DateTime.utc(2026, 1, 1));
    expect(years[1].end, DateTime.utc(2026, 12, 31));
  });

  test('periods with no points are skipped; gaps average available days', () {
    // February has no points, so no February tile exists.
    final skipped = chartPeriodStats([
      _point(DateTime.utc(2026, 1, 5), 10),
      _point(DateTime.utc(2026, 3, 5), 30),
    ], AnalysisAverageWindow.oneMonth);
    expect(skipped, hasLength(2));
    expect(skipped.map((stat) => stat.start.month), [1, 3]);

    // Missing days inside a tile average the days that have values.
    final gappy = chartPeriodStats([
      _point(DateTime.utc(2026, 3, 1), 1),
      _point(DateTime.utc(2026, 3, 3), 3),
      _point(DateTime.utc(2026, 3, 10), 10),
    ], AnalysisAverageWindow.oneMonth);
    expect(gappy, hasLength(1));
    expect(gappy.single.average, (1 + 3 + 10) / 3);
    expect(gappy.single.minimum, 1);
    expect(gappy.single.maximum, 10);
  });

  test('none and empty inputs produce no stats', () {
    final points = [_point(DateTime.utc(2026, 1, 1), 1)];
    expect(chartPeriodStats(points, AnalysisAverageWindow.none), isEmpty);
    expect(chartPeriodStats(const [], AnalysisAverageWindow.oneWeek), isEmpty);
  });

  test('window spans drive range validity', () {
    // A 30-day range admits up to 1M (min span 28) but not 3M (min 89);
    // a 5-day YTD-in-January range admits nothing beyond None.
    expect(
      AnalysisAverageWindow.values
          .where((window) => window.minSpanDays <= 30)
          .map((window) => window.label),
      ['None', '1W', '2W', '1M'],
    );
    expect(
      AnalysisAverageWindow.values
          .where((window) => window.minSpanDays <= 5)
          .map((window) => window.label),
      ['None'],
    );
  });
}
