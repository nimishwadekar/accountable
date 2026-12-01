import '../models/models.dart';

/// The final state of the derived daily tables after a maintenance pass.
///
/// Maintenance methods return this instead of re-reading the spreadsheet, so
/// callers can adopt the outcome into their snapshot with
/// `AppDataSnapshot.withDailyHistory` — see
/// `GoogleSheetsAppDataRepository.adoptDailyTables`. The lists are the full
/// table contents the pass left behind, matching what a reload would parse.
class DailyMaintenanceResult {
  const DailyMaintenanceResult({
    required this.exchangeRates,
    required this.dailyAccountBalances,
    required this.dailyNetWorth,
    required this.metadata,
    required this.dailyProcessedThrough,
    required this.changed,
    this.adoptable = true,
  });

  /// Full DailyExchangeRates contents after the pass.
  final List<ExchangeRate> exchangeRates;

  /// Full DailyAccountBalances contents after the pass.
  final List<DailyAccountBalance> dailyAccountBalances;

  /// Full DailyNetWorth contents after the pass.
  final List<DailyNetWorth> dailyNetWorth;

  /// Full Metadata contents after the pass.
  final Map<String, String> metadata;

  /// The daily-processed-through checkpoint after the pass.
  final DateTime? dailyProcessedThrough;

  /// Whether the pass wrote anything to Sheets, including the checkpoint.
  final bool changed;

  /// Whether the lists exactly describe the spreadsheet after the pass.
  /// Append-only passes cannot see rows the spreadsheet holds outside the
  /// loaded snapshot (a partial earlier append, say), so callers should
  /// re-read the spreadsheet instead of adopting when this is false.
  final bool adoptable;
}
