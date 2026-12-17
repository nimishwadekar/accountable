import 'dart:async';

import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

import '../../data/data.dart';
import '../error_dialog.dart';
import '../focus_restore.dart';
import '../formatters.dart';
import '../theme/design_tokens.dart';
import 'transaction_form.dart';
import '../session_ui_preferences.dart';
import 'transaction_list_widgets.dart';
import 'account_visuals.dart';

bool isTransactionDateInRange(DateTime transactionDate, DateTimeRange range) {
  final date = _dateOnlyUtc(transactionDate);
  final start = _dateOnlyUtc(range.start);
  final end = _dateOnlyUtc(range.end);
  return !date.isBefore(start) && !date.isAfter(end);
}

DateTime _dateOnlyUtc(DateTime value) {
  return DateTime.utc(value.year, value.month, value.day);
}

/// Which action the user chose from a transaction's details sheet.
enum _DetailsAction { edit, delete }

class TransactionsPage extends StatefulWidget {
  const TransactionsPage({
    super.key,
    required this.data,
    required this.onTransactionAdded,
    required this.onTransactionsAdded,
    required this.onTemplateAdded,
    required this.onTemplateUpdated,
    this.onTransactionEdited,
    this.onTransactionDeleted,
    this.allowTemplateManagement = true,
    this.restrictedStartup = false,
    this.startupConnectionAction,
    this.startupError,
    this.onRetryOutbox,
    this.onTransactionFormActiveChanged,
  });

  final AppDataSnapshot data;
  final Future<void> Function(Transaction transaction) onTransactionAdded;
  final Future<void> Function(List<Transaction> transactions)
  onTransactionsAdded;
  final Future<void> Function(TransactionTemplate template) onTemplateAdded;
  final Future<void> Function(TransactionTemplate template) onTemplateUpdated;

  /// Saves an edit that replaced [original] with [updated]. Null in
  /// restricted (offline) startup mode, where editing is unavailable and the
  /// details sheet shows no Edit action.
  final Future<void> Function(Transaction original, Transaction updated)?
  onTransactionEdited;

  /// Deletes a transaction. Null in restricted (offline) startup mode.
  final Future<void> Function(Transaction transaction)? onTransactionDeleted;

  final bool allowTemplateManagement;
  final bool restrictedStartup;
  final Widget? startupConnectionAction;
  final String? startupError;
  final Future<void> Function()? onRetryOutbox;
  final ValueChanged<bool>? onTransactionFormActiveChanged;

  @override
  State<TransactionsPage> createState() => _TransactionsPageState();
}

class _TransactionsPageState extends State<TransactionsPage> {
  final ScrollController _scrollController = ScrollController();

  TransactionType? _transactionType;
  String? _accountId;
  String? _categoryId;
  String? _tagId;
  DateTimeRange? _dateRange;
  bool _entryFlowActive = false;
  final ValueNotifier<bool> _showScrollToTop = ValueNotifier(false);
  final ValueNotifier<bool> _showAccountBalances = ValueNotifier(false);
  AppDataSnapshot? _cachedFilterData;
  String? _cachedFilterKey;
  List<Transaction>? _cachedFilteredTransactions;
  List<_TransactionListItem>? _cachedListItems;
  List<Transaction>? _cachedListSource;

  @override
  void initState() {
    super.initState();
    final session = SessionUiPreferences.instance;
    _transactionType = _transactionTypeFromName(session.transactionType);
    _accountId =
        widget.data.accountsById.containsKey(session.transactionAccountId)
        ? session.transactionAccountId
        : null;
    _categoryId =
        widget.data.categoriesById.containsKey(session.transactionCategoryId)
        ? session.transactionCategoryId
        : null;
    _tagId = widget.data.tagsById.containsKey(session.transactionTagId)
        ? session.transactionTagId
        : null;
    final start = DateTime.tryParse(session.transactionDateStart ?? '');
    final end = DateTime.tryParse(session.transactionDateEnd ?? '');
    if (start != null && end != null) {
      _dateRange = DateTimeRange(start: start, end: end);
    }
    _scrollController.addListener(_handleScroll);
  }

  @override
  void didUpdateWidget(covariant TransactionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.data, widget.data)) return;
    if (!widget.data.accountsById.containsKey(_accountId)) _accountId = null;
    if (!widget.data.categoriesById.containsKey(_categoryId)) {
      _categoryId = null;
    }
    if (!widget.data.tagsById.containsKey(_tagId)) _tagId = null;
    _cachedFilterData = null;
    _cachedFilterKey = null;
    _cachedFilteredTransactions = null;
    _cachedListItems = null;
    _cachedListSource = null;
  }

  TransactionType? _transactionTypeFromName(String? value) {
    for (final type in TransactionType.values) {
      if (type.name == value) return type;
    }
    return null;
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_handleScroll)
      ..dispose();
    _showScrollToTop.dispose();
    _showAccountBalances.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isCompact = MediaQuery.sizeOf(context).width < AppBreakpoints.compact;
    final transactions = _filteredTransactions;

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: isCompact
          ? null
          : FloatingActionButton.extended(
              onPressed: _openAddTransaction,
              icon: const Icon(Icons.add),
              label: const Text('Add transaction'),
            ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final shortViewport =
              constraints.maxHeight < 600 ||
              MediaQuery.viewInsetsOf(context).bottom > 0;
          final compactSpacing = usesCompactVerticalSpacing(
            context,
            availableWidth: constraints.maxWidth,
          );
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppBreakpoints.maxContentWidth,
              ),
              child: SizedBox(
                height: constraints.maxHeight,
                child: Padding(
                  padding: EdgeInsets.all(
                    constraints.maxWidth < AppBreakpoints.compact
                        ? AppPageSpacing.compactGutter
                        : AppPageSpacing.desktopGutter,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!_entryFlowActive) ...[
                        if (!shortViewport) ...[
                          Text(
                            'Transactions',
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                          if (widget.restrictedStartup) ...[
                            SizedBox(
                              height: compactSpacing ? 2 : AppSpacing.xs,
                            ),
                            Text(
                              '${transactions.length} pending local transactions',
                              style: Theme.of(context).textTheme.bodyLarge
                                  ?.copyWith(color: AppColors.mutedText),
                            ),
                          ],
                        ],
                        if (isCompact) ...[
                          if (!shortViewport)
                            const SizedBox(
                              height: AppSpacing.sm + AppSpacing.xs,
                            ),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: _openAddTransaction,
                              icon: const Icon(Icons.add),
                              label: const Text('Add transaction'),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 48),
                              ),
                            ),
                          ),
                        ],
                        if (widget.restrictedStartup &&
                            (widget.startupError != null ||
                                widget.startupConnectionAction != null ||
                                widget.onRetryOutbox != null)) ...[
                          const SizedBox(height: AppSpacing.sm),
                          if (shortViewport)
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: (constraints.maxHeight * 0.3)
                                    .clamp(72.0, 180.0)
                                    .toDouble(),
                              ),
                              child: SingleChildScrollView(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${transactions.length} pending local transactions',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                    if (widget.startupError != null)
                                      _startupErrorMessage(context),
                                    _buildStartupActions(),
                                  ],
                                ),
                              ),
                            )
                          else ...[
                            if (widget.startupError != null)
                              _startupErrorMessage(context),
                            _buildStartupActions(),
                          ],
                        ],
                        if (!shortViewport) ...[
                          SizedBox(
                            height: isCompact
                                ? AppSpacing.sm + AppSpacing.xs
                                : AppSpacing.md,
                          ),
                          if (isCompact)
                            _buildCompactFilterButton(context)
                          else
                            _buildDesktopFilters(context),
                          SizedBox(
                            height: compactSpacing
                                ? AppSpacing.xs
                                : isCompact
                                ? AppSpacing.sm
                                : AppSpacing.md,
                          ),
                        ],
                      ],
                      Expanded(
                        child: Stack(
                          children: [
                            if (transactions.isEmpty)
                              const EmptyTransactionsState()
                            else
                              _buildGroupedList(transactions),
                            ValueListenableBuilder<bool>(
                              valueListenable: _showScrollToTop,
                              builder: (context, visible, _) => visible
                                  ? Positioned(
                                      right: AppSpacing.md,
                                      bottom: AppSpacing.lg * 3,
                                      child: FloatingActionButton.small(
                                        onPressed: _scrollToTop,
                                        tooltip: 'Back to top',
                                        child: const Icon(Icons.arrow_upward),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<T?> _showTransactionDialog<T>(Widget child) {
    // Dismissible so Escape and an outside click close the flow through the
    // same graceful path as the system Back gesture (the flow's PopScope
    // routes maybePop through its close/discard-confirmation logic).
    return showDialog<T>(
      context: context,
      barrierDismissible: true,
      useSafeArea: false,
      builder: (_) => LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < AppBreakpoints.compact;
          final maxHeight = (constraints.maxHeight - AppSpacing.lg * 2)
              .clamp(280.0, 760.0)
              .toDouble();
          final surfaceConstraints = compact
              ? BoxConstraints.tightFor(
                  width: constraints.maxWidth,
                  height: constraints.maxHeight,
                )
              : BoxConstraints(maxWidth: 560, maxHeight: maxHeight);

          return Semantics(
            role: SemanticsRole.dialog,
            child: Align(
              alignment: Alignment.center,
              child: ConstrainedBox(
                constraints: surfaceConstraints,
                child: Material(
                  key: const ValueKey('transaction-entry-surface'),
                  color: Theme.of(context).colorScheme.surface,
                  elevation: compact ? 0 : 24,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(compact ? 0 : 28),
                  ),
                  child: child,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openAddTransaction() async {
    if (mounted) setState(() => _entryFlowActive = true);
    widget.onTransactionFormActiveChanged?.call(true);
    try {
      await _openAddTransactionFlow();
    } finally {
      if (mounted) setState(() => _entryFlowActive = false);
      // A data reload can replace this page while the dialog is open. Always
      // release the gate's active-form flag, even if this State was disposed.
      widget.onTransactionFormActiveChanged?.call(false);
    }
  }

  Future<void> _openAddTransactionFlow() async {
    final result = await openOverlayRestoringFocus(
      () => _showTransactionDialog<Object>(
        TransactionEntryFlowDialog(
          data: widget.data,
          onTemplateUpdated: widget.onTemplateUpdated,
          allowTemplateManagement: widget.allowTemplateManagement,
        ),
      ),
    );
    if (!mounted || result == null) return;

    try {
      if (result is List<Transaction>) {
        await widget.onTransactionsAdded(result);
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Transfer added.')));
        return;
      }
      if (result is TransactionTemplate) {
        await widget.onTemplateAdded(result);
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Template saved.')));
        return;
      }
      await widget.onTransactionAdded(result as Transaction);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Transaction added.')));
    } catch (error) {
      if (!mounted) return;
      final message = error is TransactionSavedHistoryRepairException
          ? error.toString()
          : 'Could not add transaction: $error';
      showPersistentErrorDialog(context, message);
    }
  }

  List<Transaction> get _filteredTransactions {
    final filterKey = [
      _transactionType?.name ?? '',
      _accountId ?? '',
      _categoryId ?? '',
      _tagId ?? '',
      _dateRange?.start.toIso8601String() ?? '',
      _dateRange?.end.toIso8601String() ?? '',
    ].join('|');
    if (identical(_cachedFilterData, widget.data) &&
        _cachedFilterKey == filterKey &&
        _cachedFilteredTransactions != null) {
      return _cachedFilteredTransactions!;
    }

    final hasFilters =
        _transactionType != null ||
        _accountId != null ||
        _categoryId != null ||
        _tagId != null ||
        _dateRange != null;
    final accountIds = _accountId == null
        ? null
        : widget.data.accountFilterIds(_accountId!);
    final filtered = hasFilters
        ? widget.data.transactionsByDisplayOrder
              .where((transaction) {
                if (_transactionType != null &&
                    transaction.type != _transactionType) {
                  return false;
                }
                if (accountIds != null &&
                    !accountIds.contains(transaction.sourceAccountId) &&
                    !accountIds.contains(transaction.destinationAccountId)) {
                  return false;
                }
                if (_categoryId != null &&
                    transaction.categoryId != _categoryId) {
                  return false;
                }
                if (_tagId != null && transaction.tagId != _tagId) {
                  return false;
                }
                if (_dateRange != null &&
                    !isTransactionDateInRange(transaction.date, _dateRange!)) {
                  return false;
                }
                return true;
              })
              .toList(growable: false)
        : widget.data.transactionsByDisplayOrder;
    _cachedFilterData = widget.data;
    _cachedFilterKey = filterKey;
    _cachedFilteredTransactions = filtered;
    _cachedListItems = null;
    _cachedListSource = null;
    return filtered;
  }

  Widget _buildCompactFilterButton(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          onPressed: _openFilterSheet,
          icon: const Icon(Icons.filter_list),
          label: Text(_filterButtonLabel),
        ),
        _buildBalanceVisibilityButton(),
        if (_hasFilters)
          TextButton(onPressed: _clearFilters, child: const Text('Clear')),
      ],
    );
  }

  Widget _startupErrorMessage(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
    child: Text(
      'Pending upload issue: ${widget.startupError}',
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );

  Widget _buildStartupActions() => Wrap(
    spacing: AppSpacing.sm,
    runSpacing: AppSpacing.xs,
    children: [
      ?widget.startupConnectionAction,
      if (widget.onRetryOutbox != null)
        TextButton.icon(
          onPressed: widget.onRetryOutbox,
          icon: const Icon(Icons.sync),
          label: const Text('Retry upload'),
        ),
    ],
  );

  Widget _buildDesktopFilters(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Wrap(
          spacing: AppSpacing.md,
          runSpacing: AppSpacing.md,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(width: 180, child: _buildTypeDropdown()),
            SizedBox(width: 220, child: _buildAccountDropdown()),
            SizedBox(width: 220, child: _buildCategoryDropdown()),
            SizedBox(width: 180, child: _buildTagDropdown()),
            OutlinedButton.icon(
              onPressed: _selectDateRange,
              icon: const Icon(Icons.date_range),
              label: Text(_dateRangeLabel),
            ),
            if (_hasFilters)
              TextButton(
                onPressed: _clearFilters,
                child: const Text('Clear Filters'),
              ),
            _buildBalanceVisibilityButton(),
          ],
        ),
      ),
    );
  }

  Widget _buildBalanceVisibilityButton() => ValueListenableBuilder<bool>(
    valueListenable: _showAccountBalances,
    builder: (context, visible, _) => OutlinedButton.icon(
      onPressed: () => _showAccountBalances.value = !visible,
      icon: Icon(
        visible ? Icons.visibility_off_outlined : Icons.visibility_outlined,
      ),
      label: Text(visible ? 'Hide balances' : 'Show balances'),
    ),
  );

  Widget _buildGroupedList(List<Transaction> transactions) {
    final items = _listItemsFor(transactions);
    return ListView.separated(
      key: const PageStorageKey<String>('transactions-list'),
      controller: _scrollController,
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        if (item.date != null) {
          return TransactionDateHeader(date: item.date!);
        }
        return ValueListenableBuilder<bool>(
          valueListenable: _showAccountBalances,
          builder: (context, showBalances, _) => TransactionListRow(
            transaction: item.transaction!,
            data: widget.data,
            onTap: () => _showTransactionDetails(item.transaction!),
            showAccountBalances: showBalances,
          ),
        );
      },
      separatorBuilder: (context, index) {
        final nextItem = items[index + 1];
        if (nextItem.date == null) {
          return const SizedBox.shrink();
        }
        return const SizedBox(height: AppSpacing.xs);
      },
    );
  }

  List<_TransactionListItem> _listItemsFor(List<Transaction> transactions) {
    if (identical(_cachedListSource, transactions) &&
        _cachedListItems != null) {
      return _cachedListItems!;
    }
    final items = <_TransactionListItem>[];
    DateTime? lastDate;
    for (final transaction in transactions) {
      final date = DateTime.utc(
        transaction.date.year,
        transaction.date.month,
        transaction.date.day,
      );
      if (lastDate != date) {
        items.add(_TransactionListItem.header(date));
        lastDate = date;
      }
      items.add(_TransactionListItem.transaction(transaction));
    }
    _cachedListSource = transactions;
    _cachedListItems = List.unmodifiable(items);
    return _cachedListItems!;
  }

  Widget _buildTypeDropdown() {
    return DropdownButtonFormField<TransactionType?>(
      initialValue: _transactionType,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Type'),
      items: [
        const DropdownMenuItem<TransactionType?>(
          value: null,
          child: Text('All Types'),
        ),
        for (final type in TransactionType.values)
          DropdownMenuItem<TransactionType?>(
            value: type,
            child: Text(transactionTypeLabel(type)),
          ),
      ],
      onChanged: (value) {
        setState(() => _transactionType = value);
        _persistFilters();
      },
    );
  }

  Widget _buildAccountDropdown() {
    return DropdownButtonFormField<String?>(
      initialValue: _accountId,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Account'),
      items: [
        const DropdownMenuItem<String?>(
          value: null,
          child: Text('All Accounts'),
        ),
        for (final account in widget.data.groupedAccounts(
          widget.data.visibleAccounts,
        ))
          DropdownMenuItem<String?>(
            value: account.id,
            child: accountDropdownLabel(account, widget.data),
          ),
      ],
      onChanged: (value) {
        setState(() => _accountId = value);
        _persistFilters();
      },
    );
  }

  Widget _buildCategoryDropdown() {
    return DropdownButtonFormField<String?>(
      initialValue: _categoryId,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Category'),
      items: [
        const DropdownMenuItem<String?>(
          value: null,
          child: Text('All Categories'),
        ),
        for (final category in widget.data.visibleCategories)
          DropdownMenuItem<String?>(
            value: category.id,
            child: Text(category.name),
          ),
      ],
      onChanged: (value) {
        setState(() => _categoryId = value);
        _persistFilters();
      },
    );
  }

  Widget _buildTagDropdown() {
    return DropdownButtonFormField<String?>(
      initialValue: _tagId,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Tag'),
      items: [
        const DropdownMenuItem<String?>(value: null, child: Text('All Tags')),
        for (final tag in widget.data.visibleTags)
          DropdownMenuItem<String?>(value: tag.id, child: Text(tag.name)),
      ],
      onChanged: (value) {
        setState(() => _tagId = value);
        _persistFilters();
      },
    );
  }

  Future<void> _openFilterSheet() async {
    final filters = await openOverlayRestoringFocus(
      () => showModalBottomSheet<_TransactionFilters>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => _TransactionFilterSheet(
          data: widget.data,
          initialFilters: _TransactionFilters(
            transactionType: _transactionType,
            accountId: _accountId,
            categoryId: _categoryId,
            tagId: _tagId,
            dateRange: _dateRange,
          ),
        ),
      ),
    );
    if (!mounted || filters == null) return;
    setState(() {
      _transactionType = filters.transactionType;
      _accountId = filters.accountId;
      _categoryId = filters.categoryId;
      _tagId = filters.tagId;
      _dateRange = filters.dateRange;
    });
    _persistFilters();
  }

  Future<void> _selectDateRange() async {
    final selectedRange = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      initialDateRange: _dateRange,
    );
    if (!mounted || selectedRange == null) return;
    setState(() => _dateRange = selectedRange);
    _persistFilters();
  }

  void _clearFilters() {
    setState(() {
      _transactionType = null;
      _accountId = null;
      _categoryId = null;
      _tagId = null;
      _dateRange = null;
    });
    _persistFilters();
  }

  void _persistFilters() {
    final session = SessionUiPreferences.instance;
    session
      ..transactionType = _transactionType?.name
      ..transactionAccountId = _accountId
      ..transactionCategoryId = _categoryId
      ..transactionTagId = _tagId
      ..transactionDateStart = _dateRange?.start.toIso8601String()
      ..transactionDateEnd = _dateRange?.end.toIso8601String();
    unawaited(session.persist());
  }

  void _handleScroll() {
    final shouldShow = _scrollController.offset > 300;
    if (shouldShow != _showScrollToTop.value) {
      _showScrollToTop.value = shouldShow;
    }
  }

  void _scrollToTop() {
    _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  Future<void> _showTransactionDetails(Transaction transaction) async {
    // The details sheet doubles as the entry point for editing and deleting:
    // the buttons are absent in restricted (offline) startup mode, where
    // neither action is available.
    final action = await openOverlayRestoringFocus<_DetailsAction?>(
      () => showModalBottomSheet<_DetailsAction>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) => LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth < AppBreakpoints.compact
                ? constraints.maxWidth
                : 560.0;
            return SizedBox(
              width: width,
              child: TransactionDetailsSheet(
                transaction: transaction,
                data: widget.data,
                onEdit: widget.onTransactionEdited == null
                    ? null
                    : () => Navigator.of(context).pop(_DetailsAction.edit),
                onDelete: widget.onTransactionDeleted == null
                    ? null
                    : () => Navigator.of(context).pop(_DetailsAction.delete),
              ),
            );
          },
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _DetailsAction.edit:
        await _openEditTransaction(transaction);
      case _DetailsAction.delete:
        await _deleteTransaction(transaction);
    }
  }

  /// Opens the full form prefilled with [transaction]. Saving performs the
  /// edit; the header's delete action deletes the transaction instead.
  Future<void> _openEditTransaction(Transaction transaction) async {
    if (mounted) setState(() => _entryFlowActive = true);
    widget.onTransactionFormActiveChanged?.call(true);
    try {
      final result = await openOverlayRestoringFocus(
        () => _showTransactionDialog<TransactionEditResult>(
          TransactionEditDialog(transaction: transaction, data: widget.data),
        ),
      );
      if (!mounted || result == null) return;
      if (result.deleted) {
        await _performDeletion(transaction);
        return;
      }
      final updated = result.updated;
      if (updated == null) return;
      // An edit that changed nothing costs no write and no history repair.
      if (_isSameTransaction(transaction, updated)) return;
      try {
        await widget.onTransactionEdited!(transaction, updated);
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Transaction updated.')));
      } catch (error) {
        if (!mounted) return;
        final message = error is TransactionSavedHistoryRepairException
            ? error.toString()
            : 'Could not update transaction: $error';
        showPersistentErrorDialog(context, message);
      }
    } finally {
      if (mounted) setState(() => _entryFlowActive = false);
      // A data reload can replace this page while the dialog is open. Always
      // release the gate's active-form flag, even if this State was disposed.
      widget.onTransactionFormActiveChanged?.call(false);
    }
  }

  /// Deletes [transaction] after asking the user to confirm.
  Future<void> _deleteTransaction(Transaction transaction) async {
    if (!await confirmTransactionDeletion(context)) return;
    await _performDeletion(transaction);
  }

  /// Runs the already-confirmed deletion: the repository write, the derived
  /// history repair it triggers, and the result UI.
  Future<void> _performDeletion(Transaction transaction) async {
    final delete = widget.onTransactionDeleted;
    if (delete == null) return;
    try {
      await delete(transaction);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Transaction deleted.')));
    } catch (error) {
      if (!mounted) return;
      final message = error is TransactionSavedHistoryRepairException
          ? error.toString()
          : 'Could not delete transaction: $error';
      showPersistentErrorDialog(context, message);
    }
  }

  /// Whether two transactions have the same canonical row contents, so an
  /// edit that changed nothing costs no write.
  bool _isSameTransaction(Transaction first, Transaction second) {
    final accountCurrencies = {
      for (final account in widget.data.accounts)
        account.id: account.currencyId,
    };
    final firstRow = transactionToRow(
      first,
      widget.data.currenciesById,
      accountCurrencies,
    );
    final secondRow = transactionToRow(
      second,
      widget.data.currenciesById,
      accountCurrencies,
    );
    return firstRow.entries.every(
      (entry) => secondRow[entry.key] == entry.value,
    );
  }

  bool get _hasFilters =>
      _transactionType != null ||
      _accountId != null ||
      _categoryId != null ||
      _tagId != null ||
      _dateRange != null;

  String get _filterButtonLabel {
    if (!_hasFilters) return 'Filters';
    final count = [
      _transactionType,
      _accountId,
      _categoryId,
      _tagId,
      _dateRange,
    ].where((value) => value != null).length;
    return 'Filters ($count)';
  }

  String get _dateRangeLabel {
    if (_dateRange == null) return 'All Dates';
    return '${formatDate(_dateRange!.start)} – ${formatDate(_dateRange!.end)}';
  }
}

class _TransactionListItem {
  const _TransactionListItem.header(this.date) : transaction = null;

  const _TransactionListItem.transaction(this.transaction) : date = null;

  final DateTime? date;
  final Transaction? transaction;
}

class _TransactionFilters {
  const _TransactionFilters({
    this.transactionType,
    this.accountId,
    this.categoryId,
    this.tagId,
    this.dateRange,
  });

  final TransactionType? transactionType;
  final String? accountId;
  final String? categoryId;
  final String? tagId;
  final DateTimeRange? dateRange;
}

class _TransactionFilterSheet extends StatefulWidget {
  const _TransactionFilterSheet({
    required this.data,
    required this.initialFilters,
  });

  final AppDataSnapshot data;
  final _TransactionFilters initialFilters;

  @override
  State<_TransactionFilterSheet> createState() =>
      _TransactionFilterSheetState();
}

class _TransactionFilterSheetState extends State<_TransactionFilterSheet> {
  late TransactionType? _transactionType =
      widget.initialFilters.transactionType;
  late String? _accountId = widget.initialFilters.accountId;
  late String? _categoryId = widget.initialFilters.categoryId;
  late String? _tagId = widget.initialFilters.tagId;
  late DateTimeRange? _dateRange = widget.initialFilters.dateRange;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          MediaQuery.viewInsetsOf(context).bottom + AppSpacing.md,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Filters', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: AppSpacing.md),
              _buildTypeDropdown(),
              const SizedBox(height: AppSpacing.md),
              _buildAccountDropdown(),
              const SizedBox(height: AppSpacing.md),
              _buildCategoryDropdown(),
              const SizedBox(height: AppSpacing.md),
              _buildTagDropdown(),
              const SizedBox(height: AppSpacing.md),
              OutlinedButton.icon(
                onPressed: _selectDateRange,
                icon: const Icon(Icons.date_range),
                label: Text(_dateRangeLabel),
              ),
              const SizedBox(height: AppSpacing.lg),
              FilledButton(
                onPressed: _apply,
                child: const Text('Apply filters'),
              ),
              TextButton(onPressed: _clear, child: const Text('Clear Filters')),
            ],
          ),
        ),
      ),
    );
  }

  DropdownButtonFormField<TransactionType?> _buildTypeDropdown() {
    return DropdownButtonFormField<TransactionType?>(
      initialValue: _transactionType,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Type'),
      items: [
        const DropdownMenuItem<TransactionType?>(
          value: null,
          child: Text('All Types'),
        ),
        for (final type in TransactionType.values)
          DropdownMenuItem<TransactionType?>(
            value: type,
            child: Text(transactionTypeLabel(type)),
          ),
      ],
      onChanged: (value) => setState(() => _transactionType = value),
    );
  }

  DropdownButtonFormField<String?> _buildAccountDropdown() {
    return DropdownButtonFormField<String?>(
      initialValue: _accountId,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Account'),
      items: [
        const DropdownMenuItem<String?>(
          value: null,
          child: Text('All Accounts'),
        ),
        for (final account in widget.data.groupedAccounts(
          widget.data.visibleAccounts,
        ))
          DropdownMenuItem<String?>(
            value: account.id,
            child: accountDropdownLabel(account, widget.data),
          ),
      ],
      onChanged: (value) => setState(() => _accountId = value),
    );
  }

  DropdownButtonFormField<String?> _buildCategoryDropdown() {
    return DropdownButtonFormField<String?>(
      initialValue: _categoryId,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Category'),
      items: [
        const DropdownMenuItem<String?>(
          value: null,
          child: Text('All Categories'),
        ),
        for (final category in widget.data.visibleCategories)
          DropdownMenuItem<String?>(
            value: category.id,
            child: Text(category.name),
          ),
      ],
      onChanged: (value) => setState(() => _categoryId = value),
    );
  }

  DropdownButtonFormField<String?> _buildTagDropdown() {
    return DropdownButtonFormField<String?>(
      initialValue: _tagId,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Tag'),
      items: [
        const DropdownMenuItem<String?>(value: null, child: Text('All Tags')),
        for (final tag in widget.data.visibleTags)
          DropdownMenuItem<String?>(value: tag.id, child: Text(tag.name)),
      ],
      onChanged: (value) => setState(() => _tagId = value),
    );
  }

  Future<void> _selectDateRange() async {
    final selectedRange = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      initialDateRange: _dateRange,
    );
    if (!mounted || selectedRange == null) return;
    setState(() => _dateRange = selectedRange);
  }

  void _apply() {
    Navigator.of(context).pop(
      _TransactionFilters(
        transactionType: _transactionType,
        accountId: _accountId,
        categoryId: _categoryId,
        tagId: _tagId,
        dateRange: _dateRange,
      ),
    );
  }

  void _clear() {
    setState(() {
      _transactionType = null;
      _accountId = null;
      _categoryId = null;
      _tagId = null;
      _dateRange = null;
    });
  }

  String get _dateRangeLabel {
    if (_dateRange == null) return 'All Dates';
    return '${formatDate(_dateRange!.start)} – ${formatDate(_dateRange!.end)}';
  }
}
