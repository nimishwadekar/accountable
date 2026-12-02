// Verifies the stepped X axis: series longer than the chart's point budget
// are downsampled to the last value of each window, keeping the first and
// last points, so long histories render at most ~365 real values.
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/app/theme/design_tokens.dart';
import 'package:accountable/features/analysis/analysis_chart_widgets.dart';

ChartPoint _point(int dayOffset, [double value = 100]) => ChartPoint(
  date: DateTime.utc(2026, 1, 1).add(Duration(days: dayOffset)),
  value: value,
);

void main() {
  test('series within the budget are returned unchanged', () {
    final points = [_point(0), _point(1), _point(2)];
    expect(stepChartPointsForRendering(points, maxPoints: 4), same(points));
  });

  test('each window keeps its last point; first and last are pinned', () {
    // Ten daily points (days 0-9), budget 4: step = ceil(9 / 4) = 3, so the
    // windows are [0-2], [3-5], [6-8], [9-11]. The pinned first point, each
    // window's last point, and the final point render.
    final points = [for (var day = 0; day <= 9; day++) _point(day)];

    final stepped = stepChartPointsForRendering(points, maxPoints: 4);

    expect(stepped.map((point) => point.date.day - 1), [0, 2, 5, 8, 9]);
  });

  test('a window with no points emits nothing', () {
    // Days 3-5 have no points, so the [3-5] window contributes nothing and
    // the line keeps its gap instead of inventing a value.
    final points = [_point(0), _point(1), _point(6), _point(7), _point(9)];

    final stepped = stepChartPointsForRendering(points, maxPoints: 4);

    expect(stepped.map((point) => point.date.day - 1), [0, 1, 7, 9]);
  });

  test('window values are the real value as of that date', () {
    // Distinct values per day prove the emitted value is the window's last
    // point, not an average or an interpolation.
    final points = [
      for (var day = 0; day <= 9; day++) _point(day, day.toDouble()),
    ];

    final stepped = stepChartPointsForRendering(points, maxPoints: 4);

    expect(stepped.map((point) => point.value), [0, 2, 5, 8, 9]);
  });

  test('three years of daily points step down to at most the budget', () {
    final points = [
      for (var day = 0; day <= 1095; day++) _point(day, day.toDouble()),
    ];

    final stepped = stepChartPointsForRendering(points, maxPoints: 365);

    // step = ceil(1095 / 365) = 3; the budget plus the pinned first point
    // and window rounding.
    expect(stepped.length, lessThanOrEqualTo(367));
    expect(stepped.length, greaterThan(300));
    expect(stepped.first.date, points.first.date);
    expect(stepped.last.date, points.last.date);
    expect(stepped.last.value, points.last.value);
    // Every emitted value comes from a real point on its date.
    final valuesByDay = {for (final point in points) point.date: point.value};
    for (final point in stepped) {
      expect(point.value, valuesByDay[point.date]);
    }
  });

  testWidgets('a long series renders a stepped chart with real dates', (
    tester,
  ) async {
    const size = Size(390, 844);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    // ~26 months of daily points; far beyond the 365-point budget.
    final points = [
      for (var day = 0; day <= 799; day++)
        ChartPoint(
          date: DateTime.utc(2024, 1, 1).add(Duration(days: day)),
          value: (1000 + day).toDouble(),
        ),
    ];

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
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final chart = tester.widget<LineChart>(find.byType(LineChart));
    final spots = chart.data.lineBarsData.first.spots;
    expect(spots.length, lessThanOrEqualTo(367));
    expect(spots.length, greaterThan(200));
    // The X span still covers the full range: the last spot sits on the
    // true final day offset and the axis keeps its margin beyond it.
    expect(spots.last.x, 799);
    expect(chart.data.maxX, greaterThan(799));
    expect(chart.data.minX, lessThan(0));

    // Scrubbing past the last spot snaps to the final point and shows the
    // true last date, 2024-01-01 plus 799 days.
    final chartRect = tester.getRect(find.byType(LineChart));
    final gesture = await tester.startGesture(
      Offset(chartRect.right - 2, chartRect.center.dy),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump();
    expect(find.text('10 Mar 2026'), findsOneWidget);
    await gesture.up();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
