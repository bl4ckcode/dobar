import 'package:barz/core/router/app_routes.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/cart/presentation/bloc/cart_bloc.dart';
import 'package:barz/features/cart/presentation/bloc/cart_event.dart';
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class CartToolbarButton extends StatefulWidget {
  const CartToolbarButton({super.key, this.color});

  final Color? color;

  @override
  State<CartToolbarButton> createState() => _CartToolbarButtonState();
}

class _CartToolbarButtonState extends State<CartToolbarButton> {
  late final CartBloc _cartBloc = getItInjector<CartBloc>();

  @override
  void initState() {
    super.initState();
    if (_cartBloc.state is CartInitial) {
      _cartBloc.add(const LoadCart());
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocSelector<CartBloc, CartState, bool>(
      bloc: _cartBloc,
      selector: (state) => switch (state) {
        CartLoaded(:final cart) => cart.items.isNotEmpty,
        CheckoutSuccess(:final result) => result.items.isNotEmpty,
        _ => false,
      },
      builder: (context, hasItems) {
        if (!hasItems) return const SizedBox.shrink();
        return IconButton(
          tooltip: AppLocalizations.of(context)!.cart_title,
          color: widget.color,
          onPressed: () => AppRoute.cart.push(context),
          icon: const Icon(Icons.shopping_cart_outlined),
        );
      },
    );
  }
}
