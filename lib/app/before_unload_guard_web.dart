import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'unsaved_work_registry.dart';

/// Asks the browser to confirm before the page — and any open form with it —
/// is discarded. Install once at startup.
void installBeforeUnloadGuard() {
  web.window.addEventListener(
    'beforeunload',
    ((web.Event event) {
      if (!UnsavedWorkRegistry.hasUnsavedWork) return;
      // The standard way to trigger the browser's "leave site?" dialog.
      event.preventDefault();
      // Required by some browsers for the dialog to appear.
      event.returnValue = false;
    }).toJS,
  );
}
