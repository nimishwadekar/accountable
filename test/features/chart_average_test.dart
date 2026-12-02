// Verifies the "Average over" rendering: the tiles become the chart's data
// — one point per tile on a tile-indexed X axis with tile labels — the
// average is the main line with a faint min–max band behind it, the Y scale
// covers the band (which may reach past the cropped domain via lookback),
// and scrubbing shows the hovered tile's average, max, and min with its
// date range.
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/app/theme/design_tokens.dart';
import 'package:accountable/features/analysis/analysis_chart_widgets.dart';

void main() {
  // Daily points Oct 10–31: the visible, cropped series.
  final points = [
    for (var day = 10; day <= 31; day++)
      ChartPoint(
        date: DateTime.utc(2026, 10, day),
        value: (100 + day).toDouble(),
      ),
  ];
  // Tiles over the full October, including the Oct 1–9 lookback the main
  // line does not show: the first week spikes to 5000.
  final fullOctober = [
    for (var day = 1; day <= 9; day++)
      ChartPoint(
        date: DateTime.utc(2026, 10, day),
        value: day == 5 ? 5000.0 : 90.0,
      ),
    ...points,
  ];
  final stats = chartPeriodStats(fullOctober, AnalysisAverageWindow.oneWeek);

  Future<void> pumpChart(WidgetTester tester) async {
    const size = Size(800, 844);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: Scaffold(
          body: SizedBox(
            width: size.width,
            child: LineChartWidget(
              points: points,
              color: AppColors.success,
              currency: null,
              axisLabel: 'Balance',
              averageStats: stats,
              averageWindow: AnalysisAverageWindow.oneWeek,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('tiles become tile-indexed data with a min–max band', (
    tester,
  ) async {
    await pumpChart(tester);

    final chart = tester.widget<LineChart>(find.byType(LineChart));
    // One point per tile, not per day: four weekly tiles intersect the
    // Oct 10–31 domain (Oct 5–11, 12–18, 19–25, 26–Nov 1).
    final spots = chart.data.lineBarsData.first.spots;
    expect(spots, hasLength(4));
    expect(spots.map((spot) => spot.x), [0, 1, 2, 3]);
    // The main line's first spot is the Oct 5–11 tile average — the tile
    // contains the pre-range spike (5000 on Oct 5), not the raw Oct 10
    // value of 110 — proving the daily line is replaced, not overlaid.
    expect(spots.first.y, closeTo(5581 / 7, 0.001));
    // Only the band edges accompany the average line.
    expect(chart.data.lineBarsData, hasLength(3));
    expect(chart.data.betweenBarsData, hasLength(1));
    expect(chart.data.betweenBarsData.single.fromIndex, 1);
    expect(chart.data.betweenBarsData.single.toIndex, 2);
    // The X axis spans the tile indices, and the Y scale covers the band,
    // whose first tile reaches the pre-range spike of 5000...
    expect(chart.data.maxX, greaterThan(3));
    expect(chart.data.minX, lessThan(0));
    expect(chart.data.maxY, greaterThan(5000));
    // ...and beyond mere band coverage (5000 + 10% padding ≈ 5491): the
    // label-clearance rule must also lift the scale above the band's MAX
    // line where it passes under the top-left overlay.
    expect(chart.data.maxY, greaterThan(5500));
    // The axis labels name the tiles, not calendar days.
    expect(find.text('5-11 Oct'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without tiles the chart renders a single daily line', (
    tester,
  ) async {
    await pumpChart(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: Scaffold(
          body: SizedBox(
            width: 800,
            child: LineChartWidget(
              points: points,
              color: AppColors.success,
              currency: null,
              axisLabel: 'Balance',
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final chart = tester.widget<LineChart>(find.byType(LineChart));
    expect(chart.data.lineBarsData, hasLength(1));
    expect(chart.data.lineBarsData.first.spots, hasLength(22));
    expect(chart.data.betweenBarsData, isEmpty);
    expect(chart.data.maxY, lessThan(1000));
    expect(tester.takeException(), isNull);
  });

  testWidgets('scrubbing shows the hovered tile range, average, max, min', (
    tester,
  ) async {
    await pumpChart(tester);

    final chartRect = tester.getRect(find.byType(LineChart));
    final gesture = await tester.startGesture(
      Offset(chartRect.right - 2, chartRect.center.dy),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump();

    // The final (partial) week tile: Oct 26–Nov 1, values 126..131.
    expect(find.text('26 Oct-1 Nov 2026'), findsOneWidget);
    expect(find.textContaining('Balance Avg:'), findsOneWidget);
    expect(find.textContaining('128.50'), findsOneWidget);
    expect(find.textContaining('131.00'), findsOneWidget);
    expect(find.textContaining('126.00'), findsOneWidget);
    // The raw day value no longer leads the overlay.
    expect(find.textContaining('Balance:'), findsNothing);
    // The chip slides left at the right edge so it never overflows the
    // graph, even though the selection sits on the last tile.
    expect(
      tester.getRect(find.text('26 Oct-1 Nov 2026')).right,
      lessThanOrEqualTo(chartRect.right + 0.5),
    );

    // Scrub to the left edge: the first tile selects and its chip slides
    // right instead of overflowing the left side.
    await gesture.moveTo(Offset(chartRect.left + 2, chartRect.center.dy));
    await tester.pump();
    expect(find.text('5-11 Oct 2026'), findsOneWidget);
    expect(
      tester.getRect(find.text('5-11 Oct 2026')).left,
      greaterThanOrEqualTo(chartRect.left - 0.5),
    );

    await gesture.up();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
