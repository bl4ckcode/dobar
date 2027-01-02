import 'package:barz/core/design/components/glow_button.dart';
import 'package:barz/features/advertising/presentation/widgets/visible_impression.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('impressions wait until a card is on screen', (tester) async {
    final seen = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 300,
            height: 100,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemExtent: 200,
              itemCount: 4,
              itemBuilder: (_, index) => VisibleImpression(
                onVisible: () => seen.add(index),
                child: Text('$index'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // Card 1 is half visible; card 2 is built in the cache area only.
    expect(seen, [0, 1]);
    await tester.drag(find.byType(ListView), const Offset(-200, 0));
    await tester.pumpAndSettle();
    expect(seen, [0, 1, 2]);
  });

  testWidgets('GlowButton activates from the keyboard only while enabled', (
    tester,
  ) async {
    var pressed = 0;
    Widget app({required bool enabled}) => MaterialApp(
      home: GlowButton(
        label: 'Pagar',
        enabled: enabled,
        onPressed: () => pressed++,
      ),
    );
    await tester.pumpWidget(app(enabled: true));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(pressed, 2);
    await tester.pumpWidget(app(enabled: false));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(pressed, 2);
  });
}
