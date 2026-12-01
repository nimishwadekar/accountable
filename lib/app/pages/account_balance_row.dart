import 'package:flutter/material.dart';

import '../../data/data.dart';
import '../formatters.dart';
import '../theme/design_tokens.dart';
import 'account_tree_guide.dart';
import 'account_visuals.dart';

String accountSubtitle(
  Account account,
  Map<String, CurrencyDefinition> currencies,
) {
  final currency = currencies[account.currencyId];
  final currencyCode = currency?.id ?? account.currencyId;
  final type = account.accountTypeKind;
  if (type == AccountType.cash) return currencyCode;
  return '$currencyCode · ${type.displayName}';
}

/// A physical balance with its visible ledger components underneath it.
class AccountGroupBalanceRow extends StatelessWidget {
  const AccountGroupBalanceRow({
    super.key,
    required this.account,
    required this.data,
  });

  final Account account;
  final AppDataSnapshot data;

  @override
  Widget build(BuildContext context) {
    final vaults = data.vaultsFor(account.id);
    bool visible(String id) =>
        data.displayPreferenceFor('account', id)?.showInApp ?? true;
    final parentId = account.parentAccountId;
    final standaloneVault = parentId != null && !visible(parentId);
    final amount = account.isValuationAccount
        ? data.manualValuationsByAccountId[account.id]?.lastOrNull?.value
        : data.physicalLedgerBalance(account.id);
    final row = AccountBalanceRow(
      key: ValueKey('account-group-parent-${account.id}'),
      account: account,
      amount: amount,
      currencies: data.currenciesById,
      label: standaloneVault ? accountSelectionLabel(account, data) : null,
    );
    final visibleVaults = [
      for (final vault in vaults)
        if (visible(vault.id)) vault,
    ];
    // With no visible vault there is nothing to break down; the parent keeps
    // showing the physical total.
    if (visibleVaults.isEmpty) return row;
    // A zero unallocated bucket adds no information; show only the funded
    // components. An unknown balance stays visible rather than hiding state.
    final unallocated = data.ledgerBalances[account.id];
    final showUnallocated = unallocated == null || unallocated.minorUnits != 0;

    Widget childRow(Account account, String? label, {required bool isLast}) =>
        Stack(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(
                start: AccountTreeGuide.guideWidth,
              ),
              child: AccountBalanceRow(
                key: ValueKey('account-group-child-${account.id}'),
                account: account,
                amount: data.ledgerBalances[account.id],
                currencies: data.currenciesById,
                label: label,
                isChildRow: true,
              ),
            ),
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              width: AccountTreeGuide.guideWidth,
              child: IgnorePointer(child: AccountTreeGuide(isLast: isLast)),
            ),
          ],
        );

    return Column(
      children: [
        row,
        Padding(
          padding: const EdgeInsetsDirectional.only(start: AppSpacing.md),
          child: Column(
            children: [
              for (final (index, vault) in visibleVaults.indexed)
                childRow(
                  vault,
                  null,
                  isLast: !showUnallocated && index == visibleVaults.length - 1,
                ),
              if (showUnallocated)
                childRow(account, 'Unallocated', isLast: true),
            ],
          ),
        ),
      ],
    );
  }
}

Iterable<Account> visibleAccountBalanceRoots(AppDataSnapshot data) sync* {
  final accounts = data.visibleAccounts;
  final ids = accounts.map((account) => account.id).toSet();
  for (final account in accounts) {
    if (!ids.contains(account.parentAccountId)) yield account;
  }
}

class AccountBalanceRow extends StatelessWidget {
  const AccountBalanceRow({
    super.key,
    required this.account,
    required this.amount,
    required this.currencies,
    this.label,
    this.isChildRow = false,
  });

  final Account account;
  final Money? amount;
  final Map<String, CurrencyDefinition> currencies;
  final String? label;

  /// Vault-level rows render more compactly than physical account rows.
  final bool isChildRow;

  @override
  Widget build(BuildContext context) {
    final valueColor = amount == null
        ? null
        : amountColor(context, amount!.minorUnits);
    final text = amount == null || !currencies.containsKey(amount!.currencyId)
        ? '—'
        : formatMoney(amount!, currencies);
    final amountStyle =
        (isChildRow
                ? Theme.of(context).textTheme.bodyMedium
                : Theme.of(context).textTheme.titleMedium)
            ?.copyWith(
              color: valueColor,
              fontWeight: isChildRow ? FontWeight.w600 : FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            );
    final enlargedText = MediaQuery.textScalerOf(context).scale(14) > 16.8;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            constraints.maxWidth < AppBreakpoints.compact || enlargedText;
        final compactSpacing = usesCompactVerticalSpacing(
          context,
          availableWidth: constraints.maxWidth,
        );
        final amountPainter = TextPainter(
          text: TextSpan(text: text, style: amountStyle),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        const minimumIdentityWidth = 88.0;
        final leadingWidth = isChildRow ? 28.0 : 40.0;
        final trailingAmountBudget =
            constraints.maxWidth -
            AppSpacing.md * 2 -
            leadingWidth -
            AppSpacing.sm * 2 -
            minimumIdentityWidth;
        final showAmountOnRight =
            trailingAmountBudget >= 72 &&
            amountPainter.width <= trailingAmountBudget;
        return Container(
          color: accountTypeColor(account)
              .withValues(alpha: isChildRow ? 0.03 : 0.06),
          child: compact
              ? Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: isChildRow
                        ? AppSpacing.xs + 2
                        : (compactSpacing ? AppSpacing.sm : AppSpacing.md),
                  ),
                  child: showAmountOnRight
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            _leadingAvatar(),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(child: _buildIdentity(context)),
                            const SizedBox(width: AppSpacing.sm),
                            SizedBox(
                              width: amountPainter.width,
                              child: _CompleteAccountAmount(
                                text: text,
                                style: amountStyle,
                                textAlign: TextAlign.right,
                              ),
                            ),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _leadingAvatar(),
                                const SizedBox(width: AppSpacing.sm),
                                Expanded(child: _buildIdentity(context)),
                              ],
                            ),
                            SizedBox(
                              height: compactSpacing
                                  ? AppSpacing.xs
                                  : AppSpacing.sm,
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: _CompleteAccountAmount(
                                text: text,
                                style: amountStyle,
                                textAlign: TextAlign.right,
                              ),
                            ),
                          ],
                        ),
                )
              : ListTile(
                  visualDensity: isChildRow ? VisualDensity.compact : null,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: isChildRow ? 0 : AppSpacing.xs,
                  ),
                  leading: _leadingAvatar(),
                  title: Text(
                    label ?? account.name,
                    style: isChildRow
                        ? Theme.of(context).textTheme.bodyMedium
                        : null,
                  ),
                  subtitle: isChildRow
                      ? null
                      : Text(accountSubtitle(account, currencies)),
                  trailing: _CompleteAccountAmount(
                    text: text,
                    style: amountStyle,
                    textAlign: TextAlign.right,
                  ),
                ),
        );
      },
    );
  }

  Widget _leadingAvatar() => CircleAvatar(
    radius: isChildRow ? 14 : null,
    backgroundColor: accountTypeColor(account).withValues(alpha: 0.14),
    foregroundColor: accountTypeColor(account),
    child: AccountVisualIcon(
      account: account,
      currencies: currencies,
      size: isChildRow ? 18 : null,
    ),
  );

  Widget _buildIdentity(BuildContext context) {
    if (isChildRow) {
      return Text(
        label ?? account.name,
        style: Theme.of(context).textTheme.bodyMedium,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label ?? account.name),
        Text(
          accountSubtitle(account, currencies),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _CompleteAccountAmount extends StatelessWidget {
  const _CompleteAccountAmount({
    required this.text,
    required this.style,
    this.textAlign = TextAlign.left,
  });

  final String text;
  final TextStyle? style;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final amount = Text(
        text,
        maxLines: 1,
        softWrap: false,
        textAlign: textAlign,
        style: style,
      );
      if (painter.width <= constraints.maxWidth ||
          !constraints.maxWidth.isFinite) {
        return amount;
      }
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: amount,
      );
    },
  );
}

Color? amountColor(BuildContext context, int minorUnits) {
  if (minorUnits > 0) return AppColors.success;
  if (minorUnits < 0) return Theme.of(context).colorScheme.error;
  return null;
}
