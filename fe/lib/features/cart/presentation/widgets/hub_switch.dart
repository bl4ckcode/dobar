import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/cart/presentation/widgets/hub_primitives.dart';
import 'package:barz/features/orders/presentation/widgets/active_order_badge.dart';
import 'package:flutter/material.dart';

class HubSwitch extends StatelessWidget {
  const HubSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.dobarColors;
    final motion = orderBadgeMotion(context, 150);
    return Semantics(
      toggled: value,
      child: InkWell(
        onTap: () => onChanged(!value),
        customBorder: const StadiumBorder(),
        child: SizedBox(
          width: TouchTargets.minimum,
          height: TouchTargets.minimum,
          child: Center(
            child: AnimatedContainer(
              duration: motion,
              width: 44,
              height: 24,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: value ? colors.buttonPrimary : context.hubBorder,
                borderRadius: BorderRadius.circular(BarzRadii.full),
              ),
              child: AnimatedAlign(
                duration: motion,
                alignment: value
                    ? AlignmentDirectional.centerEnd
                    : AlignmentDirectional.centerStart,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.background,
                    shape: BoxShape.circle,
                  ),
                  child: const SizedBox.square(dimension: 20),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
