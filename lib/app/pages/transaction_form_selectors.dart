import 'package:flutter/material.dart';

import '../../data/data.dart';
import '../focus_restore.dart';
import '../formatters.dart';
import '../theme/design_tokens.dart';
import 'account_balance_row.dart';
import 'account_tree_guide.dart';
import 'account_visuals.dart';
import 'category_visuals.dart';

class CategoryChoice {
  const CategoryChoice(this.id);

  final String? id;
}

/// The balance an entry form should show for an account: the parent's own
/// ledger balance (its unallocated bucket) or a vault's own balance, and the
/// latest manual valuation for valuation accounts.
Money? entryAccountBalance(AppDataSnapshot data, Account account) {
  if (account.isValuationAccount) {
    final valuations = data.manualValuationsByAccountId[account.id];
    if (valuations == null || valuations.isEmpty) return null;
    return valuations.last.value;
  }
  return data.ledgerBalances[account.id];
}

class TransactionAccountSelector extends StatelessWidget {
  const TransactionAccountSelector({
    super.key,
    required this.label,
    required this.value,
    required this.accounts,
    required this.data,
    required this.onChanged,
    this.requiredSelection = true,
    this.forEntry = true,
  });

  final String label;
  final String? value;
  final List<Account> accounts;
  final AppDataSnapshot data;
  final ValueChanged<String?> onChanged;
  final bool requiredSelection;
  final bool forEntry;

  @override
  Widget build(BuildContext context) {
    final selected = value == null ? null : data.accountsById[value!];
    return FormField<String>(
      initialValue: value,
      validator: (current) =>
          requiredSelection && current == null ? 'Select an account.' : null,
      builder: (field) => _SelectorField(
        label: label,
        errorText: field.errorText,
        child: selected == null
            ? const Text('Select account')
            : DecoratedBox(
                decoration: BoxDecoration(
                  color: accountTypeColor(selected).withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.xs,
                  ),
                  child: _AccountSummary(
                    account: selected,
                    data: data,
                    forEntry: forEntry,
                  ),
                ),
              ),
        onTap: () async {
          final selectedId = await openOverlayRestoringFocus(
            () => showModalBottomSheet<String>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (_) => _AccountPicker(
                accounts: accounts,
                data: data,
                selectedId: value,
                forEntry: forEntry,
              ),
            ),
          );
          if (selectedId == null) return;
          field.didChange(selectedId);
          onChanged(selectedId);
        },
      ),
    );
  }
}

class TransactionCategorySelector extends StatelessWidget {
  const TransactionCategorySelector({
    super.key,
    required this.label,
    required this.value,
    required this.categories,
    required this.requiredSelection,
    required this.onChanged,
  });

  final String label;
  final String? value;
  final List<Category> categories;
  final bool requiredSelection;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final selected = value == null
        ? null
        : categories.where((category) => category.id == value).firstOrNull;
    return FormField<String?>(
      initialValue: value,
      validator: (current) =>
          requiredSelection && current == null ? 'Select a category.' : null,
      builder: (field) => _SelectorField(
        label: label,
        errorText: field.errorText,
        child: selected == null
            ? Text(requiredSelection ? 'Select category' : 'No category')
            : _CategorySummary(category: selected),
        onTap: () async {
          final choice = await openOverlayRestoringFocus(
            () => showModalBottomSheet<CategoryChoice>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (_) => _CategoryPicker(
                categories: categories,
                selectedId: value,
                requiredSelection: requiredSelection,
              ),
            ),
          );
          if (choice == null) return;
          field.didChange(choice.id);
          onChanged(choice.id);
        },
      ),
    );
  }
}

class _SelectorField extends StatelessWidget {
  const _SelectorField({
    required this.label,
    required this.child,
    required this.onTap,
    this.errorText,
  });

  final String label;
  final Widget child;
  final VoidCallback onTap;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadii.control),
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          errorText: errorText,
          suffixIcon: const Icon(Icons.expand_more),
        ),
        child: child,
      ),
    );
  }
}

class _AccountSummary extends StatelessWidget {
  const _AccountSummary({
    required this.account,
    required this.data,
    required this.forEntry,
  });

  final Account account;
  final AppDataSnapshot data;
  final bool forEntry;

  @override
  Widget build(BuildContext context) {
    final currency = data.currenciesById[account.currencyId];
    final balance = forEntry ? entryAccountBalance(data, account) : null;
    return Row(
      children: [
        AccountVisualIcon(account: account, currencies: data.currenciesById),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(accountSelectionLabel(account, data, forEntry: forEntry)),
        ),
        if (balance != null)
          Text(
            formatMoney(balance, data.currenciesById),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: amountColor(context, balance.minorUnits),
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          )
        else
          Text(
            currency?.id ?? account.currencyId,
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }
}

String _accountTypeLabel(Account account) =>
    account.accountTypeKind == AccountType.cash
    ? ''
    : accountTypeLabel(account);

class _CategorySummary extends StatelessWidget {
  const _CategorySummary({required this.category});

  final Category category;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(categoryIcon(category), color: categoryColor(category)),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: Text(category.name)),
      ],
    );
  }
}

class _AccountPicker extends StatelessWidget {
  const _AccountPicker({
    required this.accounts,
    required this.data,
    required this.selectedId,
    required this.forEntry,
  });

  final List<Account> accounts;
  final AppDataSnapshot data;
  final String? selectedId;
  final bool forEntry;

  @override
  Widget build(BuildContext context) {
    final ids = accounts.map((account) => account.id).toSet();
    final childrenByParent = <String, List<Account>>{};
    for (final account in accounts) {
      final parentId = account.parentAccountId;
      if (parentId != null && ids.contains(parentId)) {
        (childrenByParent[parentId] ??= []).add(account);
      }
    }
    final groups = [
      for (final root in accounts.where(
        (account) => !ids.contains(account.parentAccountId),
      ))
        (root: root, children: childrenByParent[root.id] ?? const <Account>[]),
    ];
    final colorScheme = Theme.of(context).colorScheme;

    Widget tile(Account account, {required bool isChild}) {
      final balance = forEntry ? entryAccountBalance(data, account) : null;
      return ListTile(
        visualDensity: isChild ? VisualDensity.compact : null,
        contentPadding: EdgeInsetsDirectional.only(
          start: isChild ? AppSpacing.sm : AppSpacing.md,
          end: AppSpacing.md,
        ),
        leading: AccountVisualIcon(
          account: account,
          currencies: data.currenciesById,
          size: isChild ? 20 : null,
        ),
        title: Text(
          accountSelectionLabel(
            account,
            data,
            forEntry: forEntry,
            includeParent: !ids.contains(account.parentAccountId),
          ),
          style: isChild ? Theme.of(context).textTheme.bodyMedium : null,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: isChild
            ? null
            : Text(
                [
                  account.currencyId,
                  if (_accountTypeLabel(account).isNotEmpty)
                    _accountTypeLabel(account),
                ].join(' · '),
              ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (balance != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: AppSpacing.sm),
                child: Text(
                  formatMoney(balance, data.currenciesById),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: amountColor(context, balance.minorUnits),
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            if (account.id == selectedId) const Icon(Icons.check),
          ],
        ),
        tileColor: account.id == selectedId
            ? colorScheme.secondaryContainer
            : null,
        onTap: () => Navigator.of(context).pop(account.id),
      );
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Select account',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: AppSpacing.sm),
              for (final group in groups)
                Card(
                  margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                  clipBehavior: Clip.hardEdge,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.control),
                    side: const BorderSide(color: AppColors.border),
                  ),
                  color: accountTypeColor(group.root).withValues(alpha: 0.06),
                  child: Column(
                    children: [
                      tile(group.root, isChild: false),
                      for (final (index, child) in group.children.indexed)
                        Stack(
                          children: [
                            Padding(
                              padding: const EdgeInsetsDirectional.only(
                                start: AccountTreeGuide.guideWidth,
                              ),
                              child: tile(child, isChild: true),
                            ),
                            PositionedDirectional(
                              start: 0,
                              top: 0,
                              bottom: 0,
                              width: AccountTreeGuide.guideWidth,
                              child: IgnorePointer(
                                child: AccountTreeGuide(
                                  isLast: index == group.children.length - 1,
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryPicker extends StatelessWidget {
  const _CategoryPicker({
    required this.categories,
    required this.selectedId,
    required this.requiredSelection,
  });

  final List<Category> categories;
  final String? selectedId;
  final bool requiredSelection;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Select category',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: AppSpacing.md),
              if (!requiredSelection)
                _CategoryTile(
                  label: 'No category',
                  icon: Icons.remove_circle_outline,
                  color: AppColors.mutedText,
                  selected: selectedId == null,
                  onTap: () =>
                      Navigator.of(context).pop(const CategoryChoice(null)),
                ),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 4,
                  crossAxisSpacing: AppSpacing.sm,
                  mainAxisSpacing: AppSpacing.sm,
                  childAspectRatio: 1.15,
                ),
                itemCount: categories.length,
                itemBuilder: (context, index) {
                  final category = categories[index];
                  return _CategoryTile(
                    label: category.name,
                    icon: categoryIcon(category),
                    color: categoryColor(category),
                    selected: category.id == selectedId,
                    onTap: () =>
                        Navigator.of(context).pop(CategoryChoice(category.id)),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    required this.label,
    required this.icon,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: selected ? color.withValues(alpha: 0.18) : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.card),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: color),
              const SizedBox(height: AppSpacing.xs),
              Text(label, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}
