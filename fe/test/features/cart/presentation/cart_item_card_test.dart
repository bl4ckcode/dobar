import 'package:barz/core/design/theme/barz_theme.dart';
import 'package:barz/features/cart/presentation/widgets/cart_item_card.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'cart_page_fixtures.dart';

void main() {
  testWidgets('removing the last unit updates the cart without waiting', (
    tester,
  ) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    final changes = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: getBarzLightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: CartItemCard(
            item: cartItem(1, 'Heineken', 9.5),
            onQuantityChanged: changes.add,
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(LucideIcons.minus));
    expect(changes, [0]);
  });
}
