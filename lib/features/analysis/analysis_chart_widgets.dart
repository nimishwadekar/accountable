import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../app/theme/design_tokens.dart';
import '../../data/models/models.dart';

class AnalysisChartSection extends StatelessWidget {
  const AnalysisChartSection({
    super.key,
    required this.title,
    required this.subtitle,
    required this.child,
    this.warning,
    this.header,
    this.footer,
    this.cardBottomPadding = AppSpacing.md,
  });

  final String title;
  final String? subtitle;
  final String? warning;
  final Widget? header;
  final Widget? footer;
  final double cardBottomPadding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < AppBreakpoints.compact;
    final compactSpacing = usesCompactVerticalSpacing(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        if (subtitle != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            subtitle!,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: AppColors.mutedText),
          ),
        ],
        if (header != null) ...[
          SizedBox(
            height: compactSpacing
                ? AppSpacing.sm + AppSpacing.xs
                : AppSpacing.md,
          ),
          header!,
        ],
        if (warning != null) ...[
          SizedBox(
            height: compactSpacing
                ? AppSpacing.sm + AppSpacing.xs
                : AppSpacing.md,
          ),
          _MissingDataNotice(message: warning!),
        ],
        SizedBox(height: compactSpacing ? AppSpacing.xs : AppSpacing.sm),
        Card(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? AppSpacing.xs : AppSpacing.sm,
              compactSpacing
                  ? AppSpacing.xs
                  : compact
                  ? AppSpacing.sm
                  : AppSpacing.md,
              compact ? AppSpacing.sm : AppSpacing.md,
              compact ? 0 : cardBottomPadding,
            ),
            child: child,
          ),
        ),
        if (footer != null) ...[
          SizedBox(height: compactSpacing ? AppSpacing.xs : AppSpacing.sm),
          footer!,
        ],
      ],
    );
  }
}

class _MissingDataNotice extends StatelessWidget {
  const _MissingDataNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      child: Row(
        children: [
          Icon(
            Icons.warning_amber_rounded,
            color: Theme.of(context).colorScheme.onErrorContainer,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(message)),
        ],
      ),
    );
  }
}

class ChartPoint {
  const ChartPoint({required this.date, required this.value});

  final DateTime date;
  final double value;
}

/// Steps a daily [ChartPoint] series down for rendering when it is longer
/// than [maxPoints]: the range is divided into windows of `step` days
/// (`step = ceil(spanDays / maxPoints)`) and each window keeps its LAST
/// point, so every rendered value is the real value as of that date —
/// level series (balances, net worth) are never averaged or resampled.
/// The first and last points are always kept, so the chart spans the true
/// range and ends on the current value, and a window with no points emits
/// nothing, preserving gaps. The result holds at most `maxPoints + 2`
/// points (the pinned first point plus window rounding).
///
/// The input must be sorted by ascending, distinct, UTC-normalized dates.
List<ChartPoint> stepChartPointsForRendering(
  List<ChartPoint> points, {
  int maxPoints = 365,
}) {
  if (maxPoints < 2 || points.length <= maxPoints) return points;
  final firstDate = points.first.date;
  final spanDays = points.last.date.difference(firstDate).inDays;
  if (spanDays < maxPoints) return points;
  return _stepChartPointsWithStride(points, (spanDays / maxPoints).ceil());
}

/// Applies the stride walk with an explicit step, so companion series
/// (average, band) reuse the main series' exact windows and stay aligned.
List<ChartPoint> _stepChartPointsWithStride(List<ChartPoint> points, int step) {
  if (step <= 1 || points.length <= 1) return points;
  final firstDate = points.first.date;
  final result = <ChartPoint>[points.first];
  var windowEnd = firstDate.add(Duration(days: step - 1));
  ChartPoint? candidate;
  for (final point in points.skip(1)) {
    if (!point.date.isAfter(windowEnd)) {
      candidate = point;
      continue;
    }
    if (candidate != null && candidate.date != result.last.date) {
      result.add(candidate);
    }
    candidate = point;
    while (point.date.isAfter(windowEnd)) {
      windowEnd = windowEnd.add(Duration(days: step));
    }
  }
  if (candidate != null && candidate.date != result.last.date) {
    result.add(candidate);
  }
  return result;
}

/// The "Average over" window: calendar-aligned periods, or no average.
enum AnalysisAverageWindow {
  /// No average line or band.
  none('None', 0, 0),

  /// Monday–Sunday weeks.
  oneWeek('1W', 7, 7),

  /// Consecutive pairs of ISO weeks (Monday-anchored fortnights; the grid
  /// restarts with week 1 of each ISO year).
  twoWeeks('2W', 14, 14),

  /// Calendar months.
  oneMonth('1M', 28, 31),

  /// Calendar quarters (Jan–Mar, Apr–Jun, Jul–Sep, Oct–Dec).
  threeMonths('3M', 89, 92),

  /// Calendar years.
  oneYear('1Y', 365, 366);

  const AnalysisAverageWindow(this.label, this.minSpanDays, this.maxSpanDays);

  /// Chip label shared by the selector and tests.
  final String label;

  /// The smallest span the period can have; a window is offered for a range
  /// only when this fits inside it.
  final int minSpanDays;

  /// The largest span the period can have; lookback extends by this much.
  final int maxSpanDays;
}

/// One calendar tile of averaged values: the average, minimum, and maximum
/// of every daily value inside the tile's inclusive [start]–[end] range.
/// Partial tiles at the edges of history are included as-is.
class ChartPeriodStat {
  const ChartPeriodStat({
    required this.start,
    required this.end,
    required this.average,
    required this.minimum,
    required this.maximum,
  });

  final DateTime start;
  final DateTime end;
  final double average;
  final double minimum;
  final double maximum;

  bool contains(DateTime date) => !date.isBefore(start) && !date.isAfter(end);
}

DateTime _dateOnly(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day);

DateTime _mondayOf(DateTime value) =>
    _dateOnly(value).subtract(Duration(days: value.weekday - 1));

/// The Monday starting ISO week 1 of [isoYear]: the week containing Jan 4.
DateTime _isoWeek1Monday(int isoYear) => _mondayOf(DateTime.utc(isoYear, 1, 4));

/// The start of the ISO fortnight containing [value]: consecutive ISO-week
/// pairs within the ISO year (weeks 1–2, 3–4, …).
DateTime _isoFortnightStart(DateTime value) {
  final date = _dateOnly(value);
  var isoYear = date.year;
  if (date.isBefore(_isoWeek1Monday(isoYear))) {
    isoYear -= 1;
  } else if (!date.isBefore(_isoWeek1Monday(isoYear + 1))) {
    isoYear += 1;
  }
  final week1 = _isoWeek1Monday(isoYear);
  final weeks = date.difference(week1).inDays ~/ 7;
  return week1.add(Duration(days: (weeks ~/ 2) * 14));
}

/// The inclusive [start, end] of the calendar tile containing [value].
(DateTime, DateTime) _periodBounds(
  DateTime value,
  AnalysisAverageWindow window,
) {
  final date = _dateOnly(value);
  switch (window) {
    case AnalysisAverageWindow.none:
      throw ArgumentError.value(window, 'window', 'Has no periods.');
    case AnalysisAverageWindow.oneWeek:
      final start = _mondayOf(date);
      return (start, start.add(const Duration(days: 6)));
    case AnalysisAverageWindow.twoWeeks:
      final start = _isoFortnightStart(date);
      return (start, start.add(const Duration(days: 13)));
    case AnalysisAverageWindow.oneMonth:
      final start = DateTime.utc(date.year, date.month);
      final nextMonth = date.month == 12
          ? DateTime.utc(date.year + 1)
          : DateTime.utc(date.year, date.month + 1);
      return (start, nextMonth.subtract(const Duration(days: 1)));
    case AnalysisAverageWindow.threeMonths:
      final quarterStartMonth = (date.month - 1) ~/ 3 * 3 + 1;
      final start = DateTime.utc(date.year, quarterStartMonth);
      final nextQuarter = quarterStartMonth == 10
          ? DateTime.utc(date.year + 1)
          : DateTime.utc(date.year, quarterStartMonth + 3);
      return (start, nextQuarter.subtract(const Duration(days: 1)));
    case AnalysisAverageWindow.oneYear:
      return (
        DateTime.utc(date.year),
        DateTime.utc(date.year + 1).subtract(const Duration(days: 1)),
      );
  }
}

/// Divides [points] into calendar tiles for [window] and computes each
/// tile's average, minimum, and maximum over the daily values it contains.
/// Tiles with no points are skipped; the first and last tiles are partial
/// when history starts or ends mid-period, and average whatever they hold.
/// The input must be sorted by ascending, distinct, UTC-normalized dates.
List<ChartPeriodStat> chartPeriodStats(
  List<ChartPoint> points,
  AnalysisAverageWindow window,
) {
  if (window == AnalysisAverageWindow.none || points.isEmpty) {
    return const [];
  }
  final stats = <ChartPeriodStat>[];
  var index = 0;
  while (index < points.length) {
    final (start, end) = _periodBounds(points[index].date, window);
    var sum = 0.0;
    var count = 0;
    var minimum = points[index].value;
    var maximum = minimum;
    while (index < points.length && !points[index].date.isAfter(end)) {
      final value = points[index].value;
      sum += value;
      count++;
      if (value < minimum) minimum = value;
      if (value > maximum) maximum = value;
      index++;
    }
    stats.add(
      ChartPeriodStat(
        start: start,
        end: end,
        average: sum / count,
        minimum: minimum,
        maximum: maximum,
      ),
    );
  }
  return stats;
}

class ChartMarker {
  const ChartMarker({required this.date, required this.label});

  final DateTime date;
  final String label;
}

class LineChartWidget extends StatefulWidget {
  const LineChartWidget({
    super.key,
    required this.points,
    required this.color,
    required this.currency,
    required this.axisLabel,
    this.isLiability = false,
    this.markers = const [],
    this.maxPoints = 365,
    this.averageStats,
    this.averageWindow = AnalysisAverageWindow.none,
  });

  final List<ChartPoint> points;
  final Color color;
  final CurrencyDefinition? currency;
  final String axisLabel;
  final bool isLiability;
  final List<ChartMarker> markers;

  /// Upper bound on rendered points. Series longer than this are stepped
  /// down to the last value of each window (see [stepChartPointsForRendering])
  /// so long histories cost at most ~[maxPoints] line vertices while every
  /// shown value stays a real value as of its date.
  final int maxPoints;

  /// Calendar tiles of averaged values. When provided, the chart becomes the
  /// average graph: one point per tile on a tile-indexed X axis — the daily
  /// line is replaced — with a faint min–max band behind it, tile labels on
  /// the axis, and the value overlay summarizing the hovered tile. Tiles
  /// outside the points' date span are ignored, so callers can pass stats
  /// computed with lookback before the range.
  final List<ChartPeriodStat>? averageStats;

  /// The window the [averageStats] tiles belong to; drives their axis and
  /// hover labels. Only meaningful together with [averageStats].
  final AnalysisAverageWindow averageWindow;

  @override
  State<LineChartWidget> createState() => _LineChartWidgetState();
}

class _LineChartWidgetState extends State<LineChartWidget> {
  final ValueNotifier<double?> _selectedX = ValueNotifier(null);
  List<ChartPoint>? _cachedSourcePoints;
  List<ChartPoint>? _cachedRenderedPoints;

  /// The X position of each rendered point in chart units: day offsets from
  /// the first date, or tile indices when an average is displayed.
  List<double>? _cachedPointXs;
  List<FlSpot>? _cachedSpots;
  List<FlSpot>? _cachedBandLowerSpots;
  List<FlSpot>? _cachedBandUpperSpots;

  /// The tiles actually rendered, parallel to [_cachedRenderedPoints] in
  /// average mode; null when the daily line is shown.
  List<ChartPeriodStat>? _cachedDisplayedStats;
  List<ChartPeriodStat>? _cachedAverageStats;
  (double minimum, double maximum)? _cachedExtrema;
  List<ChartPoint>? _cachedOverlayScalePoints;
  String? _cachedOverlayScaleLabel;
  String? _cachedOverlayScaleCurrencySymbol;
  TextStyle? _cachedOverlayScaleStyle;
  TextScaler? _cachedOverlayScaleTextScaler;
  TextDirection? _cachedOverlayScaleTextDirection;
  (double, double, double, double, double, double, double)?
  _cachedOverlayScaleGeometry;
  double? _cachedOverlaySafeMaxY;

  @override
  void dispose() {
    _selectedX.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sourcePoints = widget.points;
    // The cache must recompute when either input changes: switching the
    // average window keeps the same points list but new stats.
    if (!identical(_cachedSourcePoints, sourcePoints) ||
        !identical(_cachedAverageStats, widget.averageStats)) {
      // Crop the tiles to the points' date span (the page computes them
      // with lookback before the range), then respect the point budget by
      // subsampling tiles on decade-scale ranges.
      final stats = widget.averageStats;
      List<ChartPeriodStat>? displayed;
      if (stats != null && stats.isNotEmpty) {
        final domainStart = sourcePoints.first.date;
        final domainEnd = sourcePoints.last.date;
        final overlapping = [
          for (final stat in stats)
            if (!stat.end.isBefore(domainStart) &&
                !stat.start.isAfter(domainEnd))
              stat,
        ];
        if (overlapping.length > widget.maxPoints) {
          final stride = (overlapping.length / widget.maxPoints).ceil();
          displayed = [
            for (var index = 0; index < overlapping.length; index += stride)
              overlapping[index],
            if ((overlapping.length - 1) % stride != 0)
              overlapping[overlapping.length - 1],
          ];
        } else {
          displayed = overlapping;
        }
        if (displayed.isEmpty) displayed = null;
      }

      var minimum = double.infinity;
      var maximum = double.negativeInfinity;
      void track(Iterable<ChartPoint> series) {
        for (final point in series) {
          if (point.value < minimum) minimum = point.value;
          if (point.value > maximum) maximum = point.value;
        }
      }

      if (displayed == null) {
        // No average: the daily line is the chart, stepped down to the last
        // value of each window so it holds at most maxPoints + 2 vertices;
        // every value shown (hover included) stays a real value as of its
        // date. X positions are day offsets from the first date.
        final stride = _strideFor(sourcePoints, widget.maxPoints);
        final rendered = _stepChartPointsWithStride(sourcePoints, stride);
        final firstDate = sourcePoints.first.date;
        _cachedRenderedPoints = rendered;
        _cachedPointXs = [
          for (final point in rendered)
            point.date.difference(firstDate).inDays.toDouble(),
        ];
        _cachedSpots = [
          for (var index = 0; index < rendered.length; index++)
            FlSpot(_cachedPointXs![index], rendered[index].value),
        ];
        _cachedDisplayedStats = null;
        _cachedBandLowerSpots = null;
        _cachedBandUpperSpots = null;
        track(rendered);
      } else {
        // With an average selected the chart treats the tiles as its data:
        // one point per tile on a tile-indexed X axis. The daily values
        // survive only through the min–max band behind the average line.
        _cachedRenderedPoints = [
          for (final stat in displayed)
            ChartPoint(date: stat.end, value: stat.average),
        ];
        _cachedPointXs = [
          for (var index = 0; index < displayed.length; index++)
            index.toDouble(),
        ];
        _cachedSpots = [
          for (var index = 0; index < displayed.length; index++)
            FlSpot(index.toDouble(), displayed[index].average),
        ];
        _cachedBandLowerSpots = [
          for (var index = 0; index < displayed.length; index++)
            FlSpot(index.toDouble(), displayed[index].minimum),
        ];
        _cachedBandUpperSpots = [
          for (var index = 0; index < displayed.length; index++)
            FlSpot(index.toDouble(), displayed[index].maximum),
        ];
        _cachedDisplayedStats = displayed;
        track(_cachedRenderedPoints!);
        for (final stat in displayed) {
          if (stat.minimum < minimum) minimum = stat.minimum;
          if (stat.maximum > maximum) maximum = stat.maximum;
        }
      }
      _cachedExtrema = (minimum, maximum);
      _cachedSourcePoints = sourcePoints;
      _cachedAverageStats = widget.averageStats;
    }
    final points = _cachedRenderedPoints!;
    final pointXs = _cachedPointXs!;
    final color = widget.color;
    final currency = widget.currency;
    final extrema = _cachedExtrema!;
    final minimum = extrema.$1;
    final maximum = extrema.$2;
    final difference = maximum - minimum;
    final padding = difference == 0
        ? (maximum.abs() * 0.1).clamp(1, double.infinity)
        : difference * 0.1;
    final firstDate = points.first.date;
    // X span in chart units: day offsets for the daily line, tile indices
    // for an average graph.
    final xSpan = pointXs.last;
    final displayedStats = _cachedDisplayedStats;
    final averageActive = displayedStats != null && displayedStats.isNotEmpty;
    final visibleMarkers = widget.markers.where(
      (marker) => _xForDate(marker.date, pointXs, firstDate) != null,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxLabels = (constraints.maxWidth / 88).floor().clamp(3, 8);
        final compactAxisLabels = constraints.maxWidth < AppBreakpoints.compact;
        final xInterval = _niceDayInterval(xSpan.round(), maxLabels);
        final xMargin = xSpan == 0 ? 0.5 : xSpan * 0.01;
        final chartMinX = -xMargin;
        final chartMaxX = xSpan == 0 ? 0.5 : xSpan + xMargin;
        const outerChartHeight = 304.0;
        const chartBottomInset = 8.0;
        const narrowChartAspectRatio = 1.975;
        final outerHeight = constraints.maxWidth < AppBreakpoints.compact
            ? (constraints.maxWidth / narrowChartAspectRatio).clamp(
                180.0,
                outerChartHeight,
              )
            : outerChartHeight;
        final chartHeight = outerHeight - chartBottomInset;
        const bottomAxisHeight = 32.0;
        const labelClearance = 52.0;
        final chartMinY = minimum - padding;
        final baseMaxY = maximum + padding;
        final axisStyle =
            Theme.of(context).textTheme.labelSmall ?? const TextStyle();
        final selectedX = _selectedX.value;
        final selectedIndex = selectedX == null
            ? points.length - 1
            : _pointIndexForX(pointXs, selectedX);
        final displayPoint = points[selectedIndex];
        final previousValue = selectedIndex == 0
            ? null
            : points[selectedIndex - 1].value;
        // With an average displayed, the chart's data is the tiles, so the
        // selection indexes them directly; the overlay summarizes the
        // hovered tile — average, min, max — instead of a raw day value.
        final displayStat = averageActive
            ? displayedStats[selectedIndex.clamp(0, displayedStats.length - 1)]
            : null;
        final previousStat = averageActive && selectedIndex > 0
            ? displayedStats[selectedIndex - 1]
            : null;
        final baseYAxisValues = _yAxisValues(
          minimum: chartMinY,
          maximum: baseMaxY,
          plotHeight: chartHeight - bottomAxisHeight,
        );
        final baseAxisReservedSize = _measureYAxisLabels(
          baseYAxisValues,
          compact: compactAxisLabels,
          style: axisStyle,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        );
        final hasOverlaySpace =
            constraints.maxWidth > baseAxisReservedSize + 24;
        final canShowOverlay = selectedX != null && hasOverlaySpace;
        final maxY = _maxYForAllOverlayPoints(
          context,
          points: points,
          pointXs: pointXs,
          stats: averageActive ? displayedStats : null,
          label: widget.axisLabel,
          currency: currency,
          chartMinX: chartMinX,
          chartMaxX: chartMaxX,
          chartWidth: constraints.maxWidth,
          axisReservedSize: baseAxisReservedSize,
          chartMinY: chartMinY,
          baseMaxY: baseMaxY,
          plotHeight: chartHeight - bottomAxisHeight,
          labelClearance: labelClearance,
        );
        final yAxisValues = _yAxisValues(
          minimum: chartMinY,
          maximum: maxY,
          plotHeight: chartHeight - bottomAxisHeight,
        );
        final axisLabelWidth = _measureYAxisLabels(
          yAxisValues,
          compact: compactAxisLabels,
          style: axisStyle,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        );
        const axisReservedSize = 0.0;
        final plotWidth = math.max(1.0, constraints.maxWidth - axisLabelWidth);
        double plotX(double value) =>
            axisLabelWidth +
            _xPosition(
              value,
              chartMinX,
              chartMaxX,
              plotWidth,
              axisReservedSize,
            );
        void selectPointAt(double localX) {
          final plotWidth = math.max(
            1.0,
            constraints.maxWidth - axisLabelWidth,
          );
          final fraction = ((localX - axisLabelWidth) / plotWidth).clamp(
            0.0,
            1.0,
          );
          final chartX = chartMinX + fraction * (chartMaxX - chartMinX);
          final index = _previousPointIndexForX(pointXs, chartX);
          final pointX = pointXs[index];
          if (_selectedX.value != pointX) {
            _selectedX.value = pointX;
            setState(() {});
          }
        }

        void clearPointSelection() {
          if (_selectedX.value != null) {
            _selectedX.value = null;
            setState(() {});
          }
        }

        return SizedBox(
          width: double.infinity,
          height: outerHeight,
          child: MouseRegion(
            opaque: false,
            onHover: (event) => selectPointAt(event.localPosition.dx),
            onExit: (_) => clearPointSelection(),
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (event) => selectPointAt(event.localPosition.dx),
              onPointerMove: (event) {
                if (event.kind != PointerDeviceKind.mouse) {
                  selectPointAt(event.localPosition.dx);
                }
              },
              onPointerUp: (_) {
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => clearPointSelection(),
                );
              },
              onPointerCancel: (_) => clearPointSelection(),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: axisLabelWidth,
                    right: 0,
                    top: 0,
                    bottom: chartBottomInset,
                    child: CustomPaint(
                      painter: _ChartAreaGradientPainter(
                        spots: _cachedSpots!,
                        minX: chartMinX,
                        maxX: chartMaxX,
                        minY: chartMinY,
                        maxY: maxY,
                        axisReservedSize: axisReservedSize,
                        bottomAxisHeight: bottomAxisHeight,
                        color: color,
                      ),
                    ),
                  ),
                  Positioned(
                    left: axisLabelWidth,
                    right: 0,
                    top: 0,
                    bottom: chartBottomInset,
                    child: LineChart(
                      LineChartData(
                        minX: chartMinX,
                        maxX: chartMaxX,
                        minY: chartMinY,
                        maxY: maxY,
                        borderData: FlBorderData(show: false),
                        gridData: FlGridData(
                          show: true,
                          drawHorizontalLine: false,
                          getDrawingVerticalLine: (value) => FlLine(
                            color: AppColors.border.withValues(alpha: 0.65),
                            strokeWidth: 1,
                          ),
                          verticalInterval: xInterval.toDouble(),
                          checkToShowVerticalLine: (value) {
                            final unit = value.round();
                            return value >= 0 &&
                                unit <= xSpan &&
                                (value - unit).abs() < 0.001 &&
                                unit % xInterval == 0;
                          },
                        ),
                        lineTouchData: LineTouchData(
                          touchSpotThreshold: 100000,
                          distanceCalculator: (touch, spot) {
                            // Scrubbing snaps to the nearest previous
                            // point: spots at or before the pointer count,
                            // spots ahead of it do not.
                            final distance = touch.dx - spot.dx;
                            return distance >= 0 ? distance : double.infinity;
                          },
                          handleBuiltInTouches: false,
                          touchCallback: (event, response) {
                            if (event is FlPointerExitEvent ||
                                event is FlPanCancelEvent ||
                                event is FlTapUpEvent ||
                                event is FlPanEndEvent) {
                              WidgetsBinding.instance.addPostFrameCallback(
                                (_) => clearPointSelection(),
                              );
                              return;
                            }
                            final spots = response?.lineBarSpots;
                            // Only the main line drives selection; the band
                            // bars must not hijack it. A pointer before the
                            // first spot yields no candidates — the drag
                            // handler's clamping owns that case (and the
                            // one past the last point, which keeps the last
                            // point selected).
                            final mainSpots = spots
                                ?.where((spot) => spot.barIndex == 0)
                                .toList();
                            if (mainSpots == null || mainSpots.isEmpty) {
                              return;
                            }
                            final nextX = mainSpots.first.x;
                            if (_selectedX.value != nextX) {
                              _selectedX.value = nextX;
                              setState(() {});
                            }
                          },
                        ),
                        titlesData: FlTitlesData(
                          rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          leftTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          bottomTitles: AxisTitles(
                            axisNameWidget: null,
                            axisNameSize: 0,
                            sideTitles: SideTitles(
                              showTitles: true,
                              interval: xInterval.toDouble(),
                              reservedSize: 32,
                              getTitlesWidget: (value, meta) {
                                final unit = value.round();
                                if ((value - unit).abs() > 0.001 ||
                                    unit < 0 ||
                                    unit > xSpan) {
                                  return const SizedBox.shrink();
                                }
                                // Tile-indexed axis for average graphs,
                                // day-offset dates otherwise.
                                final label = averageActive
                                    ? _formatTileAxisLabel(
                                        displayedStats[unit],
                                        widget.averageWindow,
                                      )
                                    : _formatShortDate(
                                        firstDate.add(Duration(days: unit)),
                                      );
                                return Text(
                                  label,
                                  maxLines: 1,
                                  softWrap: false,
                                  style: Theme.of(context).textTheme.labelSmall,
                                );
                              },
                            ),
                          ),
                        ),
                        lineBarsData: _lineBars(selectedX: selectedX),
                        betweenBarsData: _betweenBars(),
                      ),
                    ),
                  ),
                  for (final marker in visibleMarkers)
                    ...() {
                      final markerX = _xForDate(
                        marker.date,
                        pointXs,
                        firstDate,
                      )!;
                      return [
                        Positioned(
                          left: plotX(markerX),
                          top: 0,
                          bottom: chartBottomInset + bottomAxisHeight,
                          width: 1,
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: const _DashedVerticalLinePainter(),
                            ),
                          ),
                        ),
                        Positioned(
                          left: plotX(markerX),
                          bottom: 8,
                          child: FractionalTranslation(
                            translation: const Offset(-0.5, 0),
                            child: Text(
                              marker.label,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: const Color(0xFF667085)),
                            ),
                          ),
                        ),
                      ];
                    }(),
                  Positioned(
                    left: 0,
                    top: 0,
                    width: axisLabelWidth,
                    bottom: bottomAxisHeight,
                    child: IgnorePointer(
                      child: Stack(
                        children: [
                          for (final value in yAxisValues)
                            Positioned(
                              left: 0,
                              right: 0,
                              top:
                                  _yPixel(
                                    value,
                                    chartMinY,
                                    maxY,
                                    chartHeight - bottomAxisHeight,
                                  ) -
                                  10,
                              height: 20,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  _formatAxisValue(
                                    value,
                                    compact: compactAxisLabels,
                                  ),
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.clip,
                                  style: axisStyle,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  ValueListenableBuilder<double?>(
                    valueListenable: _selectedX,
                    builder: (context, selectedX, child) {
                      if (selectedX == null) return const SizedBox.shrink();
                      return Positioned(
                        left: plotX(selectedX),
                        top: 0,
                        bottom: 18,
                        width: 1,
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: const _DashedVerticalLinePainter(),
                          ),
                        ),
                      );
                    },
                  ),
                  if (canShowOverlay)
                    Positioned(
                      top: AppSpacing.sm,
                      left: axisLabelWidth + AppSpacing.sm,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: math.max(
                            0,
                            constraints.maxWidth - axisLabelWidth - 24,
                          ),
                        ),
                        child: _ValueOverlay(
                          label: widget.axisLabel,
                          point: displayPoint,
                          baseline: previousValue,
                          stat: displayStat,
                          previousStat: previousStat,
                          currency: currency,
                          isLiability: widget.isLiability,
                        ),
                      ),
                    ),
                  if (selectedX != null)
                    ...() {
                      final label = averageActive
                          ? _formatTileRangeLabel(
                              displayStat!,
                              widget.averageWindow,
                            )
                          : _formatTooltipDate(displayPoint.date);
                      final style =
                          Theme.of(context).textTheme.labelMedium ??
                          const TextStyle();
                      // Measure the chip so it can be kept inside the plot:
                      // centered on the selection, then slid left at the
                      // right edge (and right at the left edge) so it never
                      // overflows the graph.
                      final painter = TextPainter(
                        text: TextSpan(text: label, style: style),
                        textDirection: Directionality.of(context),
                        textScaler: MediaQuery.textScalerOf(context),
                        maxLines: 1,
                      )..layout();
                      final chipWidth = painter.width + 2 * AppSpacing.sm + 2;
                      var chipLeft = plotX(selectedX) - chipWidth / 2;
                      final rightmostLeft = constraints.maxWidth - chipWidth;
                      if (chipLeft > rightmostLeft) chipLeft = rightmostLeft;
                      if (chipLeft < axisLabelWidth) chipLeft = axisLabelWidth;
                      return [
                        Positioned(
                          left: chipLeft,
                          bottom: 14,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.surface,
                              border: Border.all(color: AppColors.border),
                              borderRadius: BorderRadius.circular(
                                AppRadii.control,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm,
                                vertical: AppSpacing.xs,
                              ),
                              child: Text(label, style: style),
                            ),
                          ),
                        ),
                      ];
                    }(),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  double _valueOverlayWidth(
    BuildContext context, {
    required String label,
    required ChartPoint point,
    required double? baseline,
    required CurrencyDefinition? currency,
    ChartPeriodStat? stat,
    ChartPeriodStat? previousStat,
  }) {
    final value = stat?.average ?? point.value;
    final baselineValue = stat == null ? baseline : previousStat?.average;
    final percentage = baselineValue == null || baselineValue == 0
        ? null
        : ((value - baselineValue) / baselineValue.abs()) * 100;
    final primaryStyle =
        Theme.of(context).textTheme.labelLarge ?? const TextStyle();
    final secondaryStyle =
        Theme.of(context).textTheme.labelMedium ?? const TextStyle();
    double measure(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      return painter.width;
    }

    // A single line: the average, then Max and Min separated by vertical
    // bars. Its full length bounds the overlay width.
    final primaryRow =
        '$label${stat == null ? '' : ' Avg'}: ${currency?.symbol ?? ''} '
        '${_formatChartValue(value)} '
        '(${_formatPercentage(percentage)})';
    var width = measure(primaryRow, primaryStyle);
    if (stat != null) {
      final maxRow =
          'Max ${currency?.symbol ?? ''} ${_formatChartValue(stat.maximum)} '
          '(${_formatPercentage(_delta(stat.maximum, previousStat?.maximum))})';
      final minRow =
          'Min ${currency?.symbol ?? ''} ${_formatChartValue(stat.minimum)} '
          '(${_formatPercentage(_delta(stat.minimum, previousStat?.minimum))})';
      width +=
          measure(maxRow, secondaryStyle) +
          measure(minRow, secondaryStyle) +
          // Two vertical separators with their horizontal margins, plus the
          // caption gaps.
          2 * (1 + 2 * AppSpacing.xs) +
          2 * AppSpacing.xs;
    }
    return width + AppSpacing.md;
  }

  static double? _delta(double value, double? baseline) =>
      baseline == null || baseline == 0
      ? null
      : ((value - baseline) / baseline.abs()) * 100;

  static String _formatPercentage(double? percentage) =>
      percentage == null || percentage == 0
      ? '0.00%'
      : '${percentage >= 0 ? '+' : ''}${percentage.toStringAsFixed(2)}%';

  double _maxYForAllOverlayPoints(
    BuildContext context, {
    required List<ChartPoint> points,
    required List<double> pointXs,
    required String label,
    required CurrencyDefinition? currency,
    required double chartMinX,
    required double chartMaxX,
    required double chartWidth,
    required double axisReservedSize,
    required double chartMinY,
    required double baseMaxY,
    required double plotHeight,
    required double labelClearance,
    List<ChartPeriodStat>? stats,
  }) {
    final style = Theme.of(context).textTheme.labelLarge ?? const TextStyle();
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    final currencySymbol = currency?.symbol;
    final geometry = (
      chartMinX,
      chartMaxX,
      chartWidth,
      axisReservedSize,
      chartMinY,
      baseMaxY,
      plotHeight,
    );
    if (identical(_cachedOverlayScalePoints, points) &&
        _cachedOverlayScaleLabel == label &&
        _cachedOverlayScaleCurrencySymbol == currencySymbol &&
        _cachedOverlayScaleStyle == style &&
        _cachedOverlayScaleTextScaler == textScaler &&
        _cachedOverlayScaleTextDirection == textDirection &&
        _cachedOverlayScaleGeometry == geometry) {
      return _cachedOverlaySafeMaxY!;
    }

    var safeMaxY = baseMaxY;
    final baseYRange = baseMaxY - chartMinY;
    if (chartWidth > axisReservedSize + 24) {
      final pointPositions = [
        for (var index = 0; index < points.length; index++)
          (
            x: _xPosition(
              pointXs[index],
              chartMinX,
              chartMaxX,
              chartWidth,
              axisReservedSize,
            ),
            // The label must clear the tallest thing drawn at that X: in
            // average mode the band's upper edge, which sits above the
            // average line.
            value: stats != null && index < stats.length
                ? math.max(points[index].value, stats[index].maximum)
                : points[index].value,
          ),
      ]..sort((a, b) => a.x.compareTo(b.x));
      final overlayRightEdges = <double>[];
      for (var index = 0; index < points.length; index++) {
        // In average mode the stats are parallel to the rendered tiles, so
        // the hovered tile and its predecessor index directly.
        final stat = stats == null || index >= stats.length
            ? null
            : stats[index];
        final previousStat = stat == null || index == 0
            ? null
            : stats![index - 1];
        final overlayWidth = _valueOverlayWidth(
          context,
          label: label,
          point: points[index],
          baseline: index == 0 ? null : points[index - 1].value,
          currency: currency,
          stat: stat,
          previousStat: previousStat,
        );
        overlayRightEdges.add(
          axisReservedSize + AppSpacing.sm + overlayWidth + AppSpacing.sm,
        );
      }
      overlayRightEdges.sort();

      var pointIndex = 0;
      while (pointIndex < pointPositions.length &&
          pointPositions[pointIndex].x < axisReservedSize) {
        pointIndex++;
      }
      var maximumClashingValue = double.negativeInfinity;
      for (final rightEdge in overlayRightEdges) {
        while (pointIndex < pointPositions.length &&
            pointPositions[pointIndex].x <= rightEdge) {
          maximumClashingValue = math
              .max(maximumClashingValue, pointPositions[pointIndex].value)
              .toDouble();
          pointIndex++;
        }
        if (maximumClashingValue == double.negativeInfinity) continue;

        final basePixel =
            (baseMaxY - maximumClashingValue) / baseYRange * plotHeight;
        if (basePixel < labelClearance) {
          final extraRange =
              (labelClearance * baseYRange -
                  plotHeight * (baseMaxY - maximumClashingValue)) /
              (plotHeight - labelClearance);
          safeMaxY = math
              .max(safeMaxY, baseMaxY + extraRange.clamp(0, double.infinity))
              .toDouble();
        }
      }
    }

    _cachedOverlayScalePoints = points;
    _cachedOverlayScaleLabel = label;
    _cachedOverlayScaleCurrencySymbol = currencySymbol;
    _cachedOverlayScaleStyle = style;
    _cachedOverlayScaleTextScaler = textScaler;
    _cachedOverlayScaleTextDirection = textDirection;
    _cachedOverlayScaleGeometry = geometry;
    _cachedOverlaySafeMaxY = safeMaxY;
    return safeMaxY;
  }

  /// The index of the last point at or before [x] — scrubbing snaps to the
  /// nearest previous point. Clamps to the first point before the chart
  /// start, and to the last point when the pointer is beyond it.
  int _previousPointIndexForX(List<double> pointXs, double x) {
    var low = 0;
    var high = pointXs.length;
    while (low < high) {
      final middle = low + (high - low) ~/ 2;
      if (pointXs[middle] <= x) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low == 0 ? 0 : low - 1;
  }

  int _pointIndexForX(List<double> pointXs, double x) {
    var low = 0;
    var high = pointXs.length;
    while (low < high) {
      final middle = low + (high - low) ~/ 2;
      if (pointXs[middle] < x) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    if (low == 0) return 0;
    if (low == pointXs.length) return pointXs.length - 1;
    final beforeDistance = (pointXs[low - 1] - x).abs();
    final afterDistance = (pointXs[low] - x).abs();
    return beforeDistance <= afterDistance ? low - 1 : low;
  }

  /// The chart-unit X for [date]: a day offset for the daily line, the tile
  /// index containing the date for an average graph. Null when the date
  /// falls outside the rendered span, in which case the marker is skipped.
  double? _xForDate(DateTime date, List<double> pointXs, DateTime firstDate) {
    final stats = _cachedDisplayedStats;
    if (stats != null) {
      for (var index = 0; index < stats.length; index++) {
        if (stats[index].contains(date)) return index.toDouble();
      }
      return null;
    }
    final x = date.difference(firstDate).inDays.toDouble();
    return x < pointXs.first || x > pointXs.last ? null : x;
  }

  double _xPosition(
    double x,
    double chartMinX,
    double chartMaxX,
    double chartWidth,
    double axisReservedSize,
  ) {
    final plotWidth = math.max(1.0, chartWidth - axisReservedSize);
    final fraction = (x - chartMinX) / (chartMaxX - chartMinX);
    return axisReservedSize + fraction.clamp(0.0, 1.0) * plotWidth;
  }

  static const _shortMonths = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static const _longMonths = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  /// Day-month-year, e.g. "3 Oct 2026".
  String _formatTooltipDate(DateTime date) =>
      '${date.day} ${_shortMonths[date.month - 1]} ${date.year}';

  /// Compact axis label for a tile: "2-8 May", "March 2026",
  /// "Jan-Mar 2026", or "2026".
  String _formatTileAxisLabel(
    ChartPeriodStat stat,
    AnalysisAverageWindow window,
  ) {
    switch (window) {
      case AnalysisAverageWindow.oneWeek:
      case AnalysisAverageWindow.twoWeeks:
        return _formatDayRange(stat);
      case AnalysisAverageWindow.oneMonth:
        return '${_longMonths[stat.start.month - 1]} ${stat.start.year}';
      case AnalysisAverageWindow.threeMonths:
        return '${_shortMonths[stat.start.month - 1]}-'
            '${_shortMonths[stat.end.month - 1]} ${stat.start.year}';
      case AnalysisAverageWindow.oneYear:
        return '${stat.start.year}';
      case AnalysisAverageWindow.none:
        return '';
    }
  }

  /// Full hover label for a tile's date range: "2-8 May 2026",
  /// "1-31 March 2026", "1 Jan-31 Mar 2026", or "2026".
  String _formatTileRangeLabel(
    ChartPeriodStat stat,
    AnalysisAverageWindow window,
  ) {
    switch (window) {
      case AnalysisAverageWindow.oneWeek:
      case AnalysisAverageWindow.twoWeeks:
        return '${_formatDayRange(stat)} ${stat.start.year}';
      case AnalysisAverageWindow.oneMonth:
        return '${stat.start.day}-${stat.end.day} '
            '${_longMonths[stat.start.month - 1]} ${stat.start.year}';
      case AnalysisAverageWindow.threeMonths:
        return '${stat.start.day} ${_shortMonths[stat.start.month - 1]}-'
            '${stat.end.day} ${_shortMonths[stat.end.month - 1]} '
            '${stat.start.year}';
      case AnalysisAverageWindow.oneYear:
        return '${stat.start.year}';
      case AnalysisAverageWindow.none:
        return '';
    }
  }

  /// "2-8 May" within one month, "28 Oct-3 Nov" across months.
  String _formatDayRange(ChartPeriodStat stat) {
    if (stat.start.month == stat.end.month &&
        stat.start.year == stat.end.year) {
      return '${stat.start.day}-${stat.end.day} '
          '${_shortMonths[stat.start.month - 1]}';
    }
    return '${stat.start.day} ${_shortMonths[stat.start.month - 1]}-'
        '${stat.end.day} ${_shortMonths[stat.end.month - 1]}';
  }

  double _niceYAxisStep(double minimum, double maximum, double plotHeight) {
    final range = maximum - minimum;
    if (range <= 0) return 1;
    final targetCount = math.max(3, (plotHeight / 34).floor());
    final roughStep = range / targetCount;
    final magnitude = math
        .pow(10, (math.log(roughStep) / math.ln10).floor())
        .toDouble();
    final normalized = roughStep / magnitude;
    return (normalized <= 1
            ? 1
            : normalized <= 2
            ? 2
            : normalized <= 5
            ? 5
            : 10) *
        magnitude.toDouble();
  }

  List<double> _yAxisValues({
    required double minimum,
    required double maximum,
    required double plotHeight,
  }) {
    final range = maximum - minimum;
    if (range <= 0) return [minimum];
    final step = _niceYAxisStep(minimum, maximum, plotHeight);
    final first = (minimum / step).ceil() * step;
    final values = <double>[];
    for (var value = first; value < maximum; value += step) {
      if (value > minimum) values.add(value);
    }
    return values;
  }

  double _yPixel(
    double value,
    double minimum,
    double maximum,
    double plotHeight,
  ) {
    return (maximum - value) / (maximum - minimum) * plotHeight;
  }

  double _measureYAxisLabels(
    Iterable<double> values, {
    required bool compact,
    required TextStyle style,
    required TextDirection textDirection,
    required TextScaler textScaler,
  }) {
    var width = 0.0;
    for (final value in values) {
      final painter = TextPainter(
        text: TextSpan(
          text: _formatAxisValue(value, compact: compact),
          style: style,
        ),
        textDirection: textDirection,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      if (painter.width > width) width = painter.width;
    }
    return width + 2;
  }

  static String _formatAxisValue(double value, {required bool compact}) {
    if (!compact) {
      final rounded = value.roundToDouble();
      return (value - rounded).abs() < 0.000001
          ? _formatChartValue(rounded).split('.').first
          : _formatChartValue(value);
    }
    final absolute = value.abs();
    if (absolute >= 1000000000) {
      return _formatCompactAxisValue(value / 1000000000, 'B');
    }
    if (absolute >= 1000000) {
      return _formatCompactAxisValue(value / 1000000, 'M');
    }
    if (absolute >= 1000) {
      return _formatCompactAxisValue(value / 1000, 'K');
    }
    final rounded = value.roundToDouble();
    return (value - rounded).abs() < 0.000001
        ? _formatChartValue(rounded).split('.').first
        : _formatChartValue(value);
  }

  static String _formatCompactAxisValue(double value, String suffix) {
    final decimals = value.abs() >= 100 ? 0 : 1;
    final fixed = value.toStringAsFixed(decimals);
    final trimmed = fixed.contains('.')
        ? fixed
              .replaceFirst(RegExp(r'0+$'), '')
              .replaceFirst(RegExp(r'\.$'), '')
        : fixed;
    return '$trimmed$suffix';
  }

  List<LineChartBarData> _lineBars({double? selectedX}) {
    final mainBar = LineChartBarData(
      spots: _cachedSpots!,
      color: widget.color,
      barWidth: 3,
      isCurved: false,
      dotData: _selectedDotData(selectedX),
      belowBarData: BarAreaData(show: false),
    );
    final lowerSpots = _cachedBandLowerSpots;
    final upperSpots = _cachedBandUpperSpots;
    if (lowerSpots == null ||
        upperSpots == null ||
        lowerSpots.isEmpty ||
        upperSpots.isEmpty) {
      return [mainBar];
    }
    // With an average selected the main line already IS the tile average,
    // so the chart adds only the band edges.
    final bandEdgeColor = widget.color.withValues(alpha: 0.4);
    return [
      mainBar,
      LineChartBarData(
        spots: lowerSpots,
        color: bandEdgeColor,
        barWidth: 1,
        isCurved: false,
        dotData: const FlDotData(show: false),
        belowBarData: BarAreaData(show: false),
      ),
      LineChartBarData(
        spots: upperSpots,
        color: bandEdgeColor,
        barWidth: 1,
        isCurved: false,
        dotData: const FlDotData(show: false),
        belowBarData: BarAreaData(show: false),
      ),
    ];
  }

  /// The faint min–max band fill between the band-edge bars (indices 1 and
  /// 2 of the line bars built by [_lineBars]).
  List<BetweenBarsData> _betweenBars() {
    final lowerSpots = _cachedBandLowerSpots;
    final upperSpots = _cachedBandUpperSpots;
    if (lowerSpots == null ||
        upperSpots == null ||
        lowerSpots.isEmpty ||
        upperSpots.isEmpty) {
      return const [];
    }
    return [
      BetweenBarsData(
        fromIndex: 1,
        toIndex: 2,
        color: widget.color.withValues(alpha: 0.12),
      ),
    ];
  }

  /// The stride the main series renders at: 1 when it fits the budget.
  int _strideFor(List<ChartPoint> points, int maxPoints) {
    if (maxPoints < 2 || points.length <= maxPoints) return 1;
    final spanDays = points.last.date.difference(points.first.date).inDays;
    if (spanDays < maxPoints) return 1;
    return (spanDays / maxPoints).ceil();
  }

  FlDotData _selectedDotData(double? selectedX) {
    return FlDotData(
      show: selectedX != null,
      checkToShowDot: (spot, _) => selectedX != null && spot.x == selectedX,
      getDotPainter: (spot, _, _, _) => FlDotCirclePainter(
        radius: 6,
        color: _pointColor(spot.y),
        strokeColor: Colors.white,
        strokeWidth: 2,
      ),
    );
  }

  Color _pointColor(double value) => widget.color;

  static String _formatChartValue(double value) {
    final fixed = value.toStringAsFixed(2);
    final parts = fixed.split('.');
    final sign = parts.first.startsWith('-') ? '-' : '';
    final integer = sign.isEmpty ? parts.first : parts.first.substring(1);
    final grouped = integer.replaceAllMapped(
      RegExp(r'(?<=\d)(?=(\d{3})+(?!\d))'),
      (_) => ',',
    );
    return '$sign$grouped.${parts[1]}';
  }

  static int _niceDayInterval(int spanDays, int maxLabels) {
    if (spanDays <= 0) return 1;
    final rawInterval = (spanDays / (maxLabels - 1)).ceil();
    const sensibleIntervals = [
      1,
      2,
      3,
      5,
      7,
      14,
      21,
      30,
      60,
      90,
      120,
      180,
      365,
      730,
      1095,
    ];
    return sensibleIntervals.firstWhere(
      (interval) => interval >= rawInterval,
      orElse: () => rawInterval,
    );
  }

  static String _formatShortDate(DateTime date) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${date.day.toString().padLeft(2, '0')}-${months[date.month - 1]}';
  }
}

class _ChartAreaGradientPainter extends CustomPainter {
  const _ChartAreaGradientPainter({
    required this.spots,
    required this.minX,
    required this.maxX,
    required this.minY,
    required this.maxY,
    required this.axisReservedSize,
    required this.bottomAxisHeight,
    required this.color,
  });

  /// The main line's spots in chart units: day offsets for the daily line,
  /// tile indices for an average graph.
  final List<FlSpot> spots;
  final double minX;
  final double maxX;
  final double minY;
  final double maxY;
  final double axisReservedSize;
  final double bottomAxisHeight;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (spots.length < 2 || maxX == minX || maxY == minY) return;

    final plotWidth = math.max(1.0, size.width - axisReservedSize);
    final plotHeight = math.max(1.0, size.height - bottomAxisHeight);

    double xFor(FlSpot spot) {
      return axisReservedSize + (spot.x - minX) / (maxX - minX) * plotWidth;
    }

    double yFor(FlSpot spot) {
      return (maxY - spot.y) / (maxY - minY) * plotHeight;
    }

    final areaPath = Path()..moveTo(xFor(spots.first), yFor(spots.first));
    for (final spot in spots.skip(1)) {
      areaPath.lineTo(xFor(spot), yFor(spot));
    }
    areaPath
      ..lineTo(xFor(spots.last), plotHeight)
      ..lineTo(xFor(spots.first), plotHeight)
      ..close();

    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [color.withValues(alpha: 0.20), color.withValues(alpha: 0)],
    );
    final paint = Paint()
      ..shader = gradient.createShader(
        Rect.fromLTWH(0, 0, size.width, plotHeight),
      );
    canvas
      ..save()
      ..clipPath(areaPath)
      ..drawRect(Offset.zero & size, paint)
      ..restore();
  }

  @override
  bool shouldRepaint(covariant _ChartAreaGradientPainter oldDelegate) =>
      oldDelegate.spots != spots ||
      oldDelegate.minX != minX ||
      oldDelegate.maxX != maxX ||
      oldDelegate.minY != minY ||
      oldDelegate.maxY != maxY ||
      oldDelegate.color != color;
}

class _DashedVerticalLinePainter extends CustomPainter {
  const _DashedVerticalLinePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF667085).withValues(alpha: 0.7)
      ..strokeWidth = 1.5;
    const dashLength = 5.0;
    const gapLength = 5.0;
    var y = 0.0;
    while (y < size.height) {
      canvas.drawLine(
        Offset(0.5, y),
        Offset(0.5, (y + dashLength).clamp(0.0, size.height)),
        paint,
      );
      y += dashLength + gapLength;
    }
  }

  @override
  bool shouldRepaint(covariant _DashedVerticalLinePainter oldDelegate) => false;
}

class _ValueOverlay extends StatelessWidget {
  const _ValueOverlay({
    required this.label,
    required this.point,
    required this.baseline,
    required this.currency,
    required this.isLiability,
    this.stat,
    this.previousStat,
  });

  final String label;
  final ChartPoint point;
  final double? baseline;
  final CurrencyDefinition? currency;
  final bool isLiability;

  /// When set, the overlay summarizes this tile — average, min, max —
  /// instead of [point]'s raw day value.
  final ChartPeriodStat? stat;
  final ChartPeriodStat? previousStat;

  static String _formatValue(double value) {
    final fixed = value.toStringAsFixed(2);
    final parts = fixed.split('.');
    final sign = parts.first.startsWith('-') ? '-' : '';
    final integer = sign.isEmpty ? parts.first : parts.first.substring(1);
    final grouped = integer.replaceAllMapped(
      RegExp(r'(?<=\d)(?=(\d{3})+(?!\d))'),
      (_) => ',',
    );
    return '$sign$grouped.${parts[1]}';
  }

  @override
  Widget build(BuildContext context) {
    final stat = this.stat;
    final value = stat?.average ?? point.value;
    final baselineValue = stat == null ? baseline : previousStat?.average;
    final percentage = baselineValue == null || baselineValue == 0
        ? null
        : ((value - baselineValue) / baselineValue.abs()) * 100;
    String amount(double amount) => currency == null
        ? _formatValue(amount)
        : '${currency!.symbol} ${_formatValue(amount)}';

    Color deltaColor(double? delta) => delta == null || delta == 0
        ? const Color(0xFF475467)
        : (delta >= 0) != isLiability
        ? AppColors.success
        : AppColors.danger;
    String deltaLabel(double? delta) => delta == null || delta == 0
        ? '0.00%'
        : '${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(2)}%';

    // A compact stat section: a colored side bar, the caption, and the
    // value with its change — smaller than the primary average row.
    final percentageColor = deltaColor(percentage);
    Widget separator() => Container(
      width: 1,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      color: AppColors.border,
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.94),
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              stat == null ? '$label:' : '$label Avg:',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            Text(
              amount(value),
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: percentageColor,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              '(${deltaLabel(percentage)})',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: percentageColor,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (stat != null) ...[
              separator(),
              Text(
                'Max ${amount(stat.maximum)} '
                '(${deltaLabel(_change(stat.maximum, previousStat?.maximum))})',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: deltaColor(
                    _change(stat.maximum, previousStat?.maximum),
                  ),
                  fontWeight: FontWeight.w600,
                ),
              ),
              separator(),
              Text(
                'Min ${amount(stat.minimum)} '
                '(${deltaLabel(_change(stat.minimum, previousStat?.minimum))})',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: deltaColor(
                    _change(stat.minimum, previousStat?.minimum),
                  ),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static double? _change(double value, double? baseline) =>
      baseline == null || baseline == 0
      ? null
      : ((value - baseline) / baseline.abs()) * 100;
}
