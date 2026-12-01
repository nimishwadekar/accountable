import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';

import '../../data/app_data_snapshot.dart';
import '../../data/models/models.dart';

class DailyNetWorthPoint {
  const DailyNetWorthPoint({required this.date, required this.amount});

  final DateTime date;
  final Money amount;
}

class AccountBalancePoint {
  const AccountBalancePoint({
    required this.date,
    required this.nativeAmount,
    required this.usdAmount,
  });

  final DateTime date;
  final Money nativeAmount;
  final Money? usdAmount;
}

class DailySeries<T> {
  const DailySeries({
    required this.points,
    required this.missingDates,
    this.unavailableDates = const [],
  });

  final List<T> points;
  final List<DateTime> missingDates;
  final List<DateTime> unavailableDates;
}

class AnalysisCalculator {
  const AnalysisCalculator(this.data);

  final AppDataSnapshot data;

  DateTimeRange? get allHistoryRange {
    final firstTransactionDate = data.earliestTransactionDate;
    if (firstTransactionDate == null) return null;
    final today = DateTime.now();
    final yesterday = DateTime.utc(
      today.year,
      today.month,
      today.day,
    ).subtract(const Duration(days: 1));
    return DateTimeRange(start: firstTransactionDate, end: yesterday);
  }

  DailySeries<DailyNetWorthPoint> netWorthSeries(DateTimeRange range) {
    final values =
        data
            .materializedDailyNetWorth(through: range.end)
            .where((value) => _inRange(value.date, range))
            .map(
              (value) => DailyNetWorthPoint(
                date: _dateOnly(value.date),
                amount: value.amount,
              ),
            )
            .toList()
          ..sort((a, b) => a.date.compareTo(b.date));

    return DailySeries(
      points: List.unmodifiable(values),
      missingDates: List.unmodifiable(
        _missingDates(range, values.map((v) => v.date)),
      ),
    );
  }

  DateTimeRange? accountRange({
    required String accountId,
    required DateTimeRange requestedRange,
  }) {
    final account = data.accountsById[accountId];
    if (account == null) return null;

    final requestedStart = _dateOnly(requestedRange.start);
    final openingDate = _dateOnly(account.openingDate);
    final start = requestedStart.isBefore(openingDate)
        ? openingDate
        : requestedStart;
    final requestedEnd = _dateOnly(requestedRange.end);
    final closingDate = account.closingDate == null
        ? null
        : _dateOnly(account.closingDate!);
    final end = closingDate == null || !closingDate.isBefore(requestedEnd)
        ? requestedEnd
        : closingDate;
    if (end.isBefore(start)) return null;
    return DateTimeRange(start: start, end: end);
  }

  DailySeries<AccountBalancePoint> accountBalanceSeries({
    required String accountId,
    required DateTimeRange range,
  }) {
    final account = data.accountsById[accountId];
    if (account?.usesManualValuations == true) {
      return _manualAccountBalanceSeries(account!, range);
    }

    final balances = _LedgerBalanceCursor(
      data.dailyBalancesByAccountId[accountId] ?? const [],
    );
    final vaults = [
      for (final vault in data.vaultsFor(accountId))
        (
          opening: _dateOnly(vault.openingDate),
          closing: vault.closingDate == null
              ? null
              : _dateOnly(vault.closingDate!),
          balance: _LedgerBalanceCursor(
            data.dailyBalancesByAccountId[vault.id] ?? const [],
          ),
        ),
    ];
    final values = <AccountBalancePoint>[];
    final missingDates = <DateTime>[];
    final unavailableDates = <DateTime>[];
    final currency = data.currenciesById[account!.currencyId]!;
    final historyEnd = data.dailyHistoryThrough;
    var date = _dateOnly(range.start);
    final end = _dateOnly(range.end);
    while (!date.isAfter(end)) {
      if (historyEnd != null && date.isAfter(historyEnd)) {
        missingDates.add(date);
        date = date.add(const Duration(days: 1));
        continue;
      }
      var amount = balances.advanceTo(date)?.balance;
      if (amount != null) {
        for (final vault in vaults) {
          if (date.isBefore(vault.opening) ||
              (vault.closing != null && date.isAfter(vault.closing!))) {
            continue;
          }
          final row = vault.balance.advanceTo(date);
          if (row == null || _dateOnly(row.date).isBefore(vault.opening)) {
            amount = null;
            break;
          }
          amount = amount! + row.balance;
        }
      }
      if (amount == null) {
        missingDates.add(date);
      } else {
        final usdAmount = _usdAtDate(amount, currency, date);
        if (usdAmount == null) unavailableDates.add(date);
        values.add(
          AccountBalancePoint(
            date: date,
            nativeAmount: amount,
            usdAmount: usdAmount,
          ),
        );
      }
      date = date.add(const Duration(days: 1));
    }

    return DailySeries(
      points: List.unmodifiable(values),
      missingDates: List.unmodifiable(missingDates),
      unavailableDates: List.unmodifiable(unavailableDates),
    );
  }

  DailySeries<AccountBalancePoint> _manualAccountBalanceSeries(
    Account account,
    DateTimeRange range,
  ) {
    final dates = <DateTime>[];
    var date = _dateOnly(range.start);
    final end = _dateOnly(range.end);
    while (!date.isAfter(end)) {
      dates.add(date);
      date = date.add(const Duration(days: 1));
    }
    final openingDate = _dateOnly(account.openingDate);
    final valuations =
        data.manualValuationsByAccountId[account.id] ??
        const <DailyManualValuation>[];
    final rates =
        data.exchangeRatesByCurrencyId[account.currencyId] ??
        const <ExchangeRate>[];
    final currency = data.currenciesById[account.currencyId]!;
    final usd = data.currenciesById['USD']!;
    final points = <AccountBalancePoint>[];
    final unavailableDates = <DateTime>[];
    var valuationIndex = 0;
    DailyManualValuation? latestValuation;
    var rateIndex = 0;
    ExchangeRate? latestRate;
    for (final date in dates) {
      while (valuationIndex < valuations.length &&
          !_dateOnly(valuations[valuationIndex].date).isAfter(date)) {
        final valuation = valuations[valuationIndex++];
        if (!_dateOnly(valuation.date).isBefore(openingDate)) {
          latestValuation = valuation;
        }
      }
      while (rateIndex < rates.length &&
          !_dateOnly(rates[rateIndex].date).isAfter(date)) {
        latestRate = rates[rateIndex++];
      }
      final value = latestValuation?.value ?? Money.zero(currency);
      final usdValue = latestRate == null
          ? null
          : _convertToUsd(value, currency, latestRate, usd);
      if (usdValue == null) unavailableDates.add(date);
      points.add(
        AccountBalancePoint(
          date: date,
          nativeAmount: value,
          usdAmount: usdValue,
        ),
      );
    }
    return DailySeries(
      points: List.unmodifiable(points),
      missingDates: const [],
      unavailableDates: List.unmodifiable(unavailableDates),
    );
  }

  Money? _usdAtDate(Money value, CurrencyDefinition currency, DateTime date) {
    final usd = data.currenciesById['USD'];
    if (usd == null) return null;
    if (currency.id == usd.id) return value;
    final rates = data.exchangeRatesByCurrencyId[currency.id] ?? const [];
    var low = 0;
    var high = rates.length;
    final target = _dateOnly(date);
    while (low < high) {
      final middle = low + (high - low) ~/ 2;
      if (!_dateOnly(rates[middle].date).isAfter(target)) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    if (low == 0) return null;
    return _convertToUsd(value, currency, rates[low - 1], usd);
  }

  Money _convertToUsd(
    Money value,
    CurrencyDefinition currency,
    ExchangeRate rate,
    CurrencyDefinition usd,
  ) {
    final minorUnits =
        (value.toMajorUnits(currency) *
                rate.rateToUsd *
                Decimal.fromInt(_powerOfTen(usd.decimalPlaces)))
            .round()
            .toBigInt()
            .toInt();
    return Money(minorUnits: minorUnits, currencyId: usd.id);
  }

  static int _powerOfTen(int exponent) {
    var result = 1;
    for (var index = 0; index < exponent; index++) {
      result *= 10;
    }
    return result;
  }

  static bool _inRange(DateTime value, DateTimeRange range) {
    final date = _dateOnly(value);
    final start = _dateOnly(range.start);
    final end = _dateOnly(range.end);
    return !date.isBefore(start) && !date.isAfter(end);
  }

  static List<DateTime> _missingDates(
    DateTimeRange range,
    Iterable<DateTime> availableDates,
  ) {
    final available = availableDates.map(_dateOnly).toSet();
    final missing = <DateTime>[];
    var date = _dateOnly(range.start);
    final end = _dateOnly(range.end);
    while (!date.isAfter(end)) {
      if (!available.contains(date)) missing.add(date);
      date = date.add(const Duration(days: 1));
    }
    return missing;
  }

  static DateTime _dateOnly(DateTime value) {
    return DateTime.utc(value.year, value.month, value.day);
  }
}

class _LedgerBalanceCursor {
  _LedgerBalanceCursor(this.rows);

  final List<DailyAccountBalance> rows;
  int _index = 0;
  DailyAccountBalance? _latest;

  DailyAccountBalance? advanceTo(DateTime date) {
    while (_index < rows.length &&
        !AnalysisCalculator._dateOnly(rows[_index].date).isAfter(date)) {
      _latest = rows[_index++];
    }
    return _latest;
  }
}
