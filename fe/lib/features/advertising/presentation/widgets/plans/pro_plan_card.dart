import 'package:barz/core/design/components/glow_button.dart';
import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/advertising/domain/models/business_plans.dart';
import 'package:barz/features/advertising/presentation/bloc/business_plans_cubit.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'business_plans_sheet.dart';
import 'plan_controls.dart';
import 'pro_badge.dart';

class ProPlanCard extends StatelessWidget {
  final int barId;

  const ProPlanCard({super.key, required this.barId});

  @override
  Widget build(BuildContext context) => BlocProvider(
    key: ValueKey('pro_plan_$barId'),
    create: (_) => getItInjector<BusinessPlansCubit>(param1: barId)..refresh(),
    child: BlocBuilder<BusinessPlansCubit, BusinessPlansState>(
      builder: (context, state) {
        final plans = state.plans;
        if (plans == null || plans.isPro) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: BarzSpacing.xl),
          child: _FreeCard(
            plans: plans,
            onOpen: () async {
              final cubit = context.read<BusinessPlansCubit>();
              await BusinessPlansSheet.show(context, barId: barId);
              await cubit.refresh();
            },
          ),
        );
      },
    ),
  );
}

class _FreeCard extends StatelessWidget {
  final BusinessPlans plans;
  final VoidCallback onOpen;

  const _FreeCard({required this.plans, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    String limit(PlanAllowance kind) => '${plans.allowances.proLimits[kind]}';
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const ProBadge(),
        const SizedBox(height: BarzSpacing.md),
        Text(
          l10n.plans_card_title,
          style: barzTextTheme.titleMedium!.copyWith(
            color: colors.labelPrimary,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: BarzSpacing.xs),
        Text(
          l10n.plans_card_body(
            limit(PlanAllowance.scan),
            limit(PlanAllowance.campaign),
            limit(PlanAllowance.highlight),
          ),
          style: barzTextTheme.bodyMedium!.copyWith(
            color: colors.labelSecondary,
          ),
        ),
      ],
    );
    final action = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        PlanPrice(offer: plans.offer(BusinessPlan.pro, PlanCycle.monthly)),
        const SizedBox(height: BarzSpacing.md),
        Semantics(
          button: true,
          child: GlowButton(
            label: l10n.plans_card_cta,
            wrapLabel: true,
            onPressed: onOpen,
          ),
        ),
      ],
    );
    return PlanPanel(
      emphasized: true,
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 640
            ? Row(
                children: [
                  Expanded(child: copy),
                  const SizedBox(width: BarzSpacing.xl),
                  SizedBox(width: 240, child: action),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  copy,
                  const SizedBox(height: BarzSpacing.lg),
                  action,
                ],
              ),
      ),
    );
  }
}
