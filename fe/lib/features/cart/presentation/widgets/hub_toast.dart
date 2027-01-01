import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/cart/presentation/widgets/hub_primitives.dart';
import 'package:flutter/material.dart';

SnackBar hubToast(
  BuildContext context, {
  required String message,
  required double bottom,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  final foreground = context.dobarColors.background;
  return SnackBar(
    persist: false,
    duration: const Duration(seconds: 6),
    behavior: SnackBarBehavior.floating,
    backgroundColor: Colors.transparent,
    elevation: 0,
    padding: EdgeInsets.zero,
    margin: EdgeInsets.fromLTRB(15, 0, 15, bottom),
    content: Center(
      heightFactor: 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.dobarColors.labelPrimary,
          borderRadius: BorderRadius.circular(BarzRadii.lg),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 20,
            vertical: onAction == null ? 15 : 8,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  message,
                  style: context.hubText(12, color: foreground),
                ),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(width: 7),
                _ToastAction(
                  label: actionLabel,
                  color: foreground,
                  onPressed: onAction,
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

class _ToastAction extends StatelessWidget {
  const _ToastAction({
    required this.label,
    required this.color,
    required this.onPressed,
  });

  final String label;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      onPressed();
    },
    style: TextButton.styleFrom(
      foregroundColor: color,
      minimumSize: const Size(TouchTargets.minimum, TouchTargets.minimum),
      padding: const EdgeInsets.symmetric(horizontal: BarzSpacing.sm),
      textStyle: context
          .hubText(12, weight: FontWeight.w700)
          .copyWith(decoration: TextDecoration.underline),
    ),
    child: Text(label),
  );
}
