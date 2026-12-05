import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/app/unsaved_work_registry.dart';

class _FormLikeState {
  bool dirty = false;

  // A method tear-off, the way the real forms register and unregister: two
  // tear-offs of the same method on the same instance are equal.
  bool hasUnsavedWork() => dirty;
}

void main() {
  setUp(UnsavedWorkRegistry.clear);
  tearDown(UnsavedWorkRegistry.clear);

  test('reports unsaved work only while a checker is registered and dirty', () {
    expect(UnsavedWorkRegistry.hasUnsavedWork, isFalse);

    var dirty = false;
    bool checker() => dirty;
    UnsavedWorkRegistry.add(checker);
    expect(UnsavedWorkRegistry.hasUnsavedWork, isFalse);

    dirty = true;
    expect(UnsavedWorkRegistry.hasUnsavedWork, isTrue);

    UnsavedWorkRegistry.remove(checker);
    expect(UnsavedWorkRegistry.hasUnsavedWork, isFalse);
  });

  test('unregisters via an equal method tear-off, as the forms do', () {
    final state = _FormLikeState();
    UnsavedWorkRegistry.add(state.hasUnsavedWork);

    state.dirty = true;
    expect(UnsavedWorkRegistry.hasUnsavedWork, isTrue);

    UnsavedWorkRegistry.remove(state.hasUnsavedWork);
    expect(UnsavedWorkRegistry.hasUnsavedWork, isFalse);
  });

  test('any dirty form reports unsaved work', () {
    final clean = _FormLikeState();
    final dirty = _FormLikeState();
    UnsavedWorkRegistry.add(clean.hasUnsavedWork);
    UnsavedWorkRegistry.add(dirty.hasUnsavedWork);

    dirty.dirty = true;

    expect(UnsavedWorkRegistry.hasUnsavedWork, isTrue);
  });
}
