import 'package:flutter/foundation.dart';

/// Tracks whether any open form currently holds unsaved work.
///
/// Overlays register a checker when they open and unregister it when they
/// close. Checkers are evaluated synchronously when the browser is about to
/// discard the page, so the answer is always current without forms having to
/// push every keystroke into a flag.
class UnsavedWorkRegistry {
  UnsavedWorkRegistry._();

  static final List<bool Function()> _checkers = [];

  /// Registers [checker]. Unregister it with [remove] — the same function —
  /// when the form closes.
  static void add(bool Function() checker) => _checkers.add(checker);

  static void remove(bool Function() checker) => _checkers.remove(checker);

  /// Whether any registered form currently has unsaved work.
  static bool get hasUnsavedWork => _checkers.any((checker) => checker());

  /// Clears all checkers. Testing only.
  @visibleForTesting
  static void clear() => _checkers.clear();
}
