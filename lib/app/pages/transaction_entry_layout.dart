import 'package:flutter/material.dart';

import '../theme/design_tokens.dart';

class TransactionEntryHeader extends StatelessWidget {
  const TransactionEntryHeader({
    super.key,
    required this.title,
    required this.onClose,
    this.onBack,
    this.onDelete,
  });

  final String title;
  final VoidCallback onClose;
  final VoidCallback? onBack;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < AppBreakpoints.compact;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? AppPageSpacing.compactGutter : AppPageSpacing.desktopGutter,
        AppSpacing.xs,
        compact ? AppPageSpacing.compactGutter : AppPageSpacing.desktopGutter,
        AppSpacing.xs,
      ),
      child: Row(
        children: [
          if (onBack != null)
            IconButton(
              tooltip: 'Back',
              onPressed: onBack,
              icon: const Icon(Icons.arrow_back),
            ),
          Expanded(
            child: Text(
              title,
              maxLines: 2,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          if (onDelete != null)
            IconButton(
              tooltip: 'Delete',
              onPressed: onDelete,
              style: IconButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              icon: const Icon(Icons.delete_outline),
            ),
          IconButton(
            tooltip: 'Close',
            onPressed: onClose,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}
