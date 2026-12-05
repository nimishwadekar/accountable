import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/app/pages/transactions_page.dart';
import 'package:accountable/app/theme/app_theme.dart';
import 'package:accountable/data/data.dart';

// The entry flow is dismissible by keyboard and pointer: Escape and an
// outside click run through the flow's own graceful close path (the PopScope
// that confirms before discarding unsaved input), matching how system Back
// behaves.
//
// All dismissal scenarios run inside a single testWidgets on purpose: this
// file is the only one in the suite that closes a desktop-width (barrier)
// entry dialog with the Escape key, and leaving that focused route mounted
// across the test boundary wedges flutter_test's teardown (the tree unmounts
// in the *next* test, after the binding has already disposed the old
// FocusManager). The responsive entry test uses the same single-test,
// multi-cycle shape for the same kind of reason.
void main() {
  testWidgets('escape and outside clicks run the graceful close path', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final data = await AssetAppDataRepository().load();

    await tester.pumpWidget(_transactionsApp(data));
    await tester.pump();

    // Escape closes a clean flow.
    await tester.tap(find.text('Add transaction'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(_flowContent, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_flowContent, findsNothing);

    // An outside click does the same. The dialog is centered with a capped
    // width, so the corner is barrier.
    await tester.tap(find.text('Add transaction'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(_flowContent, findsNothing);

    // On a dirty form, Escape offers the discard confirmation, Escape on the
    // confirmation means "keep editing", and Discarding walks back one flow
    // step at a time.
    await tester.tap(find.text('Add transaction'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(OutlinedButton, 'New Transaction'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Expense'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Description'),
      'Dismiss-check lunch',
    );
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsNothing);
    expect(_flowContent, findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Transaction Type'), findsOneWidget);
    expect(find.text('Dismiss-check lunch'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(OutlinedButton, 'New Transaction'),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_flowContent, findsNothing);

    expect(tester.takeException(), isNull);
  });
}

Finder get _flowContent =>
    find.byKey(const ValueKey('transaction-entry-flow-content'));

Widget _transactionsApp(AppDataSnapshot data) => MaterialApp(
  theme: AppTheme.light(),
  home: Scaffold(
    body: TransactionsPage(
      data: data,
      onTransactionAdded: (_) async {},
      onTransactionsAdded: (_) async {},
      onTemplateAdded: (_) async {},
      onTemplateUpdated: (_) async {},
    ),
  ),
);
