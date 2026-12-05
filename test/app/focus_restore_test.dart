import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/app/focus_restore.dart';

void main() {
  testWidgets('closing an overlay returns focus to its trigger', (
    tester,
  ) async {
    final trigger = FocusNode();
    addTearDown(trigger.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                focusNode: trigger,
                onPressed: () {
                  openOverlayRestoringFocus(
                    () => showDialog<void>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: const Text('Sample'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            child: const Text('Close'),
                          ),
                        ],
                      ),
                    ),
                  );
                },
                child: const Text('Open dialog'),
              ),
            ),
          ),
        ),
      ),
    );

    trigger.requestFocus();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, trigger);

    await tester.tap(find.text('Open dialog'));
    await tester.pumpAndSettle();
    expect(find.text('Sample'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, isNot(trigger));

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Sample'), findsNothing);
    expect(
      FocusManager.instance.primaryFocus,
      trigger,
      reason: 'Focus should return to the control that opened the overlay.',
    );
  });

  testWidgets('keeps framework focus when the trigger is unmounted', (
    tester,
  ) async {
    final trigger = FocusNode();
    addTearDown(trigger.dispose);
    var showTrigger = true;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Center(
              child: showTrigger
                  ? FilledButton(
                      focusNode: trigger,
                      onPressed: () {
                        // Remove the trigger while the overlay is open; the
                        // helper must leave focus alone rather than throw.
                        setState(() => showTrigger = false);
                        openOverlayRestoringFocus(
                          () => showDialog<void>(
                            context: context,
                            builder: (dialogContext) => AlertDialog(
                              title: const Text('Sample'),
                              actions: [
                                TextButton(
                                  onPressed: () =>
                                      Navigator.of(dialogContext).pop(),
                                  child: const Text('Close'),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                      child: const Text('Open dialog'),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );

    trigger.requestFocus();
    await tester.pump();
    await tester.tap(find.text('Open dialog'));
    await tester.pumpAndSettle();
    expect(
      trigger.context is Element && (trigger.context! as Element).mounted,
      isFalse,
      reason: 'The trigger should be unmounted while the overlay is open.',
    );

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Sample'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
