import 'dart:async';

import 'package:flutter/material.dart';

import 'focus_restore.dart';

/// Displays an error until the user acknowledges it — via the OK button,
/// Escape, or an outside click, which all close the dialog.
void showPersistentErrorDialog(BuildContext context, String message) {
  unawaited(
    openOverlayRestoringFocus(
      () => showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Something went wrong'),
          content: SingleChildScrollView(child: SelectableText(message)),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      ),
    ),
  );
}
