import 'dart:async';

import 'package:barz/core/design/components/bar_menu_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final spinner = find.byType(CircularProgressIndicator);

  Future<void> pumpCard(
    WidgetTester tester, {
    required int quantity,
    FutureOr<void> Function()? onAdd,
    FutureOr<void> Function()? onRemove,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: BarMenuCard(
          name: 'Chopp',
          price: 10,
          quantity: quantity,
          onAdd: onAdd,
          onRemove: onRemove,
        ),
      ),
    ),
  );

  testWidgets('add spins until its action completes and ignores taps', (
    tester,
  ) async {
    final done = Completer<void>();
    var calls = 0;
    await pumpCard(
      tester,
      quantity: 0,
      onAdd: () {
        calls++;
        return done.future;
      },
    );
    await tester.tap(find.byIcon(Icons.add));
    await tester.pump(const Duration(seconds: 2));
    expect(spinner, findsOneWidget);
    await tester.tap(spinner);
    expect(calls, 1);

    done.complete();
    await tester.pumpAndSettle();
    expect(spinner, findsNothing);
    expect(find.byIcon(Icons.add), findsOneWidget);
  });

  testWidgets('quick repeated adds are all counted while it spins', (
    tester,
  ) async {
    var calls = 0;
    await pumpCard(tester, quantity: 1, onAdd: () => calls++);
    final add = tester.getCenter(find.byIcon(Icons.add));
    for (var i = 0; i < 3; i++) {
      await tester.tapAt(add);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(calls, 3);
    expect(spinner, findsOneWidget);
    await tester.pumpAndSettle();
    expect(spinner, findsNothing);
  });

  testWidgets('removing the last item still shows the spinner', (tester) async {
    var calls = 0;
    void remove() => calls++;
    await pumpCard(tester, quantity: 1, onRemove: remove);
    final button = tester.getCenter(find.byIcon(Icons.remove));
    await tester.tapAt(button);
    await pumpCard(tester, quantity: 0, onRemove: remove);
    await tester.pump(const Duration(milliseconds: 200));
    expect(spinner, findsOneWidget);
    await tester.tapAt(button);
    expect(calls, 1);

    await tester.pumpAndSettle();
    expect(spinner, findsNothing);
    expect(find.byIcon(Icons.remove), findsNothing);
  });
}
