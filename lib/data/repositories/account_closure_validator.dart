import '../app_data_snapshot.dart';
import '../models/models.dart';
import 'data_validation_failure.dart';

/// Validates the source data, independent of the daily-history checkpoint.
List<DataValidationIssue> validateAccountClosures(
  AppDataSnapshot data, {
  Iterable<Transaction> additionalTransactions = const [],
  Iterable<DailyManualValuation> additionalValuations = const [],
  Set<String>? accountIds,
}) {
  final closingDates = <String, DateTime>{
    for (final account in data.accounts)
      if (account.closingDate != null &&
          (accountIds == null || accountIds.contains(account.id)))
        account.id: _dateOnly(account.closingDate!),
  };
  if (closingDates.isEmpty) return const [];

  final ledgerBalances = <String, Money>{
    for (final id in closingDates.keys)
      if (data.accountsById[id]!.isLedgerAccount)
        id: data.accountsById[id]!.openingBalance,
  };
  void addLeg(String? id, Money? amount, DateTime date, {required bool debit}) {
    if (id == null || amount == null) return;
    final balance = ledgerBalances[id];
    if (balance == null || date.isAfter(closingDates[id]!)) return;
    ledgerBalances[id] = debit ? balance - amount : balance + amount;
  }

  if (ledgerBalances.isNotEmpty) {
    for (final transaction in data.transactions.followedBy(
      additionalTransactions,
    )) {
      final date = _dateOnly(transaction.date);
      addLeg(
        transaction.sourceAccountId,
        transaction.sourceAmount,
        date,
        debit: true,
      );
      addLeg(
        transaction.destinationAccountId,
        transaction.destinationAmount,
        date,
        debit: false,
      );
    }
  }

  final proposedValuations = <String, List<DailyManualValuation>>{};
  for (final valuation in additionalValuations) {
    (proposedValuations[valuation.accountId] ??= []).add(valuation);
  }
  final issues = <DataValidationIssue>[];
  for (final MapEntry(key: id, value: date) in closingDates.entries) {
    final account = data.accountsById[id]!;
    var balance = ledgerBalances[id] ?? account.openingBalance;
    if (account.isValuationAccount) {
      final openingDate = _dateOnly(account.openingDate);
      DateTime? latestDate;
      final valuations = data.manualValuationsByAccountId[id] ?? const [];
      for (final valuation in valuations.followedBy(
        proposedValuations[id] ?? const [],
      )) {
        final valuationDate = _dateOnly(valuation.date);
        if (valuationDate.isBefore(openingDate) ||
            valuationDate.isAfter(date) ||
            (latestDate != null && !valuationDate.isAfter(latestDate))) {
          continue;
        }
        latestDate = valuationDate;
        balance = valuation.value;
      }
    }
    if (balance.minorUnits != 0) {
      final amount = balance.toMajorUnitsString(
        data.currenciesById[account.currencyId]!,
      );
      issues.add(
        DataValidationIssue(
          table: 'Accounts',
          field: 'closing_date',
          message:
              '${account.name} ($id) closes on ${date.toIso8601String().substring(0, 10)} '
              'with a non-zero end-of-day balance: $amount ${account.currencyId}.',
        ),
      );
    }
  }
  return issues;
}

DateTime _dateOnly(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day);
