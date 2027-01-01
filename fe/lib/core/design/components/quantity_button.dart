import 'dart:async';

import 'package:flutter/material.dart';

/// Square +/- button that swaps its icon for a spinner while [loading].
class QuantityButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool loading;
  final Color fill;
  final Color borderColor;
  final Color foreground;

  const QuantityButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.loading,
    required this.fill,
    required this.borderColor,
    required this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: fill,
          border: Border.all(color: borderColor, width: 1),
          borderRadius: BorderRadius.circular(4),
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(scale: animation, child: child),
          ),
          child: loading
              ? SizedBox.square(
                  key: const ValueKey('loading'),
                  dimension: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: foreground,
                  ),
                )
              : Icon(
                  icon,
                  key: const ValueKey('icon'),
                  size: 16,
                  color: foreground,
                ),
        ),
      ),
    );
  }
}

/// Tracks one button: [running] while its action is pending (taps ignored),
/// [spinning] until the minimum spinner time has passed too. Taps during that
/// tail still count, so quick repeated taps are never lost.
class ButtonActivity {
  ButtonActivity(this._onChange);

  /// Long enough for the spinner to read as feedback on instant updates.
  static const minSpin = Duration(milliseconds: 450);

  final VoidCallback _onChange;
  Timer? _tail;
  bool running = false;
  bool _tailActive = false;

  bool get spinning => running || _tailActive;

  Future<void> run(FutureOr<void> Function() action) async {
    _tail?.cancel();
    _tailActive = true;
    _tail = Timer(minSpin, () {
      _tailActive = false;
      _onChange();
    });
    running = true;
    _onChange();
    try {
      final pending = action();
      if (pending is Future<void>) await pending;
    } finally {
      running = false;
      _onChange();
    }
  }

  void dispose() => _tail?.cancel();
}
