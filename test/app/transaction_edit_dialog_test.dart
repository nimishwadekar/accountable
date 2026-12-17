import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/app/pages/transactions_page.dart';
import 'package:accountable/app/theme/app_theme.dart';
import 'package:accountable/data/data.dart';

// The edit form is the full entry form opened on an existing transaction:
// prefilled with its values, type locked, ID and created_at preserved. All
// scenarios run inside a single testWidgets on purpose — see
// transaction_entry_dismiss_test.dart: this file opens desktop-width barrier
// dialogs in every cycle, and a focused dialog route left mounted across a
// testWidgets boundary wedges flutter_test's teardown. Every cycle closes
// its overlays before the next one begins.
void main() {
  testWidgets(
    'edit dialog prefills, saves, and deletes existing transactions',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final data = await AssetAppDataRepository().load();
      final edits = <(Transaction, Transaction)>[];
      final deletions = <Transaction>[];

      Widget transactionsApp({bool actionsAvailable = true}) => MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: TransactionsPage(
            data: data,
            onTransactionAdded: (_) async {},
            onTransactionsAdded: (_) async {},
            onTemplateAdded: (_) async {},
            onTemplateUpdated: (_) async {},
            onTransactionEdited: actionsAvailable
                ? (original, updated) async {
                    edits.add((original, updated));
                  }
                : null,
            onTransactionDeleted: actionsAvailable
                ? (transaction) async {
                    deletions.add(transaction);
                  }
                : null,
          ),
        ),
      );

      Future<void> openEditForm(String rowText) async {
        await tester.ensureVisible(find.text(rowText));
        await tester.pumpAndSettle();
        await tester.tap(find.text(rowText));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.widgetWithText(FilledButton, 'Edit'));
        await tester.tap(find.widgetWithText(FilledButton, 'Edit'));
        await tester.pumpAndSettle();
      }

      // This file reuses one app across cycles, so a cycle's snackbar stays
      // open (pumpAndSettle stops before its 4s timer) and would queue the
      // next cycle's snackbar behind it. Let the current one finish first.
      Future<void> flushSnackbars() async {
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      }

      // Saving with no changes is a no-op: the dialog closes without a write.
      await tester.pumpWidget(transactionsApp());
      await tester.pumpAndSettle();

      await openEditForm('reimbur');
      expect(find.text('Edit Reimbursement'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'reimbur'), findsOneWidget);
      expect(
        find.widgetWithText(OutlinedButton, '2026-10-12'),
        findsOneWidget,
        reason: 'Date prefilled.',
      );
      final formContent = find.byKey(
        const ValueKey('transaction-edit-flow-content'),
      );
      expect(
        find.descendant(of: formContent, matching: find.text('Chase Checking')),
        findsOneWidget,
        reason: 'Destination account prefilled.',
      );
      expect(
        find.widgetWithText(TextFormField, '10'),
        findsOneWidget,
        reason: 'Amount prefilled.',
      );

      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Save Changes'),
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
      await tester.pumpAndSettle();
      expect(edits, isEmpty, reason: 'An unchanged edit must not be written.');
      expect(find.text('Transaction updated.'), findsNothing);

      // A changed field saves through the callback, preserving the row's
      // identity: the same ID, created_at, date, and amount.
      await openEditForm('reimbur');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'reimbur'),
        'reimbur, changed',
      );
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Save Changes'),
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
      await tester.pumpAndSettle();

      expect(edits, hasLength(1));
      final (original, updated) = edits.single;
      expect(original.id, 'e2f4409d');
      expect(updated.id, original.id);
      expect(updated.createdAt, original.createdAt);
      expect(updated.date, original.date);
      expect(
        updated.destinationAmount!.minorUnits,
        original.destinationAmount!.minorUnits,
      );
      expect(updated.description, 'reimbur, changed');
      expect(find.text('Transaction updated.'), findsOneWidget);
      await flushSnackbars();

      // The header's delete action asks for confirmation and deletes the
      // original transaction. (The list still shows the original description:
      // the test's edit callback records but does not apply the change.)
      await openEditForm('reimbur');
      expect(find.byTooltip('Delete'), findsOneWidget);
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this transaction?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      // The delete result travels through two dialog pops before the page
      // shows its snackbar; give that chain an extra frame round.
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();

      expect(deletions, hasLength(1));
      expect(deletions.single.id, 'e2f4409d');
      expect(find.text('Transaction deleted.'), findsOneWidget);
      await flushSnackbars();

      // Transfer edits hide the fee section: fees are edited as their own
      // rows, never from the transfer.
      await tester.scrollUntilVisible(find.text('Credit Payment'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Credit Payment'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Edit'));
      await tester.tap(find.widgetWithText(FilledButton, 'Edit'));
      await tester.pumpAndSettle();

      expect(find.text('Edit Transfer'), findsOneWidget);
      expect(
        find.text('Source Account Fee'),
        findsNothing,
        reason: 'Fees are managed as their own rows.',
      );
      expect(find.text('Destination Account Fee'), findsNothing);
      expect(
        find.text('Destination Amount'),
        findsNothing,
        reason: 'Same-currency transfers show a single amount control.',
      );
      expect(find.widgetWithText(TextFormField, '380'), findsOneWidget);

      await tester.ensureVisible(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(edits, hasLength(1));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      // Without edit/delete callbacks (restricted startup), the details sheet
      // shows no actions.
      await tester.pumpWidget(transactionsApp(actionsAvailable: false));
      await tester.pumpAndSettle();
      await tester.tap(find.text('reimbur'));
      await tester.pumpAndSettle();
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Delete'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
