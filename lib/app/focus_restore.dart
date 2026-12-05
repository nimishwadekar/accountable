import 'package:flutter/widgets.dart';

/// Opens an overlay via [open] and, when it closes, returns focus to the
/// element that had focus when it opened.
///
/// This is the focus-return step of the standard dialog pattern: keyboard
/// and screen-reader users land back on the control that opened the overlay
/// instead of being dropped. Flutter does not do this automatically. If the
/// trigger no longer exists — the page behind the overlay was replaced —
/// focus is left where the framework put it.
Future<T?> openOverlayRestoringFocus<T>(Future<T?> Function() open) async {
  final trigger = FocusManager.instance.primaryFocus;
  try {
    return await open();
  } finally {
    if (trigger != null && trigger.canRequestFocus && _isStillMounted(trigger)) {
      trigger.requestFocus();
    }
  }
}

/// Whether [node]'s widget is still in the tree. A node whose widget was
/// unmounted keeps a defunct context, so a null check is not enough.
bool _isStillMounted(FocusNode node) {
  final context = node.context;
  return context is Element && context.mounted;
}
