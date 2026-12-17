import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/data/data.dart';

void main() {
  test('column letters cover the single and double letter ranges', () {
    expect(RuntimeTableSchema.columnLetterForIndex(0), 'A');
    expect(RuntimeTableSchema.columnLetterForIndex(25), 'Z');
    expect(RuntimeTableSchema.columnLetterForIndex(26), 'AA');
    expect(RuntimeTableSchema.columnLetterForIndex(27), 'AB');
    expect(RuntimeTableSchema.columnLetterForIndex(52), 'BA');
    expect(
      () => RuntimeTableSchema.columnLetterForIndex(-1),
      throwsArgumentError,
    );
  });

  test('column ranges are derived from the header order', () {
    final schema = RuntimeTableSchemas.transactionsToMigrate;
    expect(
      schema.columnRange('transaction_id', firstRow: 2, lastRow: 4),
      'TransactionsToMigrate!A2:A4',
    );
    expect(
      schema.columnRange('created_at', firstRow: 2, lastRow: 4),
      'TransactionsToMigrate!K2:K4',
    );
    // A schema without the header fails loudly instead of writing to the
    // wrong column.
    expect(
      () => schema.columnRange('updated_at', firstRow: 2, lastRow: 4),
      throwsArgumentError,
    );
  });

  test('column ranges follow header reordering', () {
    const schema = RuntimeTableSchema(
      name: 'Example',
      headers: ['created_at', 'transaction_id'],
      range: 'Example!A:B',
    );
    expect(
      schema.columnRange('transaction_id', firstRow: 2, lastRow: 9),
      'Example!B2:B9',
    );
    expect(
      schema.columnRange('created_at', firstRow: 2, lastRow: 9),
      'Example!A2:A9',
    );
  });

  test('row ranges cover every column of one row', () {
    expect(RuntimeTableSchemas.transactions.rowRange(5), 'Transactions!A5:K5');
    expect(
      RuntimeTableSchemas.dailyNetWorth.rowRange(12),
      'DailyNetWorth!A12:D12',
    );
  });

  test('column scans cover a column from the first data row down', () {
    expect(
      RuntimeTableSchemas.transactions.columnScan('transaction_id'),
      'Transactions!A2:A',
    );
    expect(
      RuntimeTableSchemas.transactions.columnScan('tag'),
      'Transactions!J2:J',
    );
    expect(
      () => RuntimeTableSchemas.transactions.columnScan('updated_at'),
      throwsArgumentError,
    );
  });
}
