import 'package:barz/features/cart/domain/models/cart_models.dart';
import 'package:barz/features/cart/presentation/widgets/cart_item_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('removing the last unit updates the cart without waiting', (
    tester,
  ) async {
    final changes = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CartItemCard(
            item: CartItem(
              id: '1',
              name: 'Heineken',
              description: '',
              price: 9.5,
              quantity: 1,
            ),
            onQuantityChanged: changes.add,
            onRemove: () {},
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.remove));
    expect(changes, [0]);

    await tester.pump(const Duration(milliseconds: 500));
  });
}
