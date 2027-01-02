import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/presentation/widgets/barz_loading_widget.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/advertising/data/storage/plan_checkout_store.dart';
import 'package:barz/features/advertising/domain/models/ad_subscription.dart';
import 'package:barz/features/advertising/domain/models/business_plans.dart';
import 'package:barz/features/advertising/presentation/bloc/business_plans_cubit.dart';
import 'package:barz/features/advertising/presentation/widgets/plans/business_plans_sheet.dart';
import 'package:barz/features/advertising/presentation/widgets/plans/plan_controls.dart';
import 'package:barz/features/advertising/presentation/widgets/plans/plan_formatting.dart';
import 'package:barz/features/advertising/presentation/widgets/plans/plan_status_notice.dart';
import 'package:barz/features/session/domain/models/bar_access.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_event.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

class SubscriptionPlansPage extends StatefulWidget {
  const SubscriptionPlansPage({super.key});

  @override
  State<SubscriptionPlansPage> createState() => _SubscriptionPlansPageState();
}

class _SubscriptionPlansPageState extends State<SubscriptionPlansPage> {
  final int? _returnedVenue = PlanCheckoutStore.instance.venueId;
  bool _returnHandled = false;

  @override
  void initState() {
    super.initState();
    PlanCheckoutStore.instance.clear();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<SessionBloc>().state;
    if (state is! SessionReady || state.session.activeBar == null) {
      return const Center(child: BarzLoadingWidget());
    }
    final active = state.session.activeBar!;
    final returned = _returnedVenue;
    final accessible = state.session.barAccess.any(
      (bar) => bar.barId == returned,
    );
    if (!_returnHandled) {
      _returnHandled = true;
      if (returned != null && returned != active.barId && accessible) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            context.read<SessionBloc>().add(
              SessionEvent.switchActiveBar(barId: returned),
            );
          }
        });
        return const Center(child: BarzLoadingWidget());
      }
    }
    return BlocProvider(
      key: ValueKey('plans_page_${active.barId}'),
      create: (_) =>
          getItInjector<BusinessPlansCubit>(param1: active.barId)..refresh(),
      child: _PlansOverview(
        bar: active,
        returning: returned == active.barId,
        inaccessibleVenue: returned != null && !accessible,
      ),
    );
  }
}

class _PlansOverview extends StatelessWidget {
  final BarAccess bar;
  final bool returning;
  final bool inaccessibleVenue;

  const _PlansOverview({
    required this.bar,
    required this.returning,
    required this.inaccessibleVenue,
  });

  Future<void> _open(BuildContext context, PlansView view) async {
    final cubit = context.read<BusinessPlansCubit>();
    await BusinessPlansSheet.show(context, barId: bar.barId, view: view);
    await cubit.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    final state = context.watch<BusinessPlansCubit>().state;
    final cubit = context.read<BusinessPlansCubit>();
    final plans = state.plans;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: ListView(
              padding: const EdgeInsets.all(BarzSpacing.xl),
              children: [
                Text(
                  l10n.plans_title,
                  style: barzTextTheme.headlineSmall!.copyWith(
                    color: colors.labelPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                PlanCaption(bar.barName),
                const SizedBox(height: BarzSpacing.xl),
                if (inaccessibleVenue) ...[
                  PlanNotice(
                    icon: LucideIcons.store,
                    title: l10n.plans_error_forbidden,
                    body: l10n.plans_other_venue,
                  ),
                  const SizedBox(height: BarzSpacing.lg),
                ],
                if (plans == null && state.busy)
                  const Padding(
                    padding: EdgeInsets.all(BarzSpacing.xxxl),
                    child: Center(child: BarzLoadingWidget()),
                  )
                else if (plans == null)
                  PlanFailureNotice(
                    failure: state.failure,
                    onRefresh: cubit.refresh,
                  )
                else ...[
                  if (PlanStatusNotice.visible(
                    plans,
                    returning: returning,
                  )) ...[
                    PlanStatusNotice(plans: plans, onRefresh: cubit.refresh),
                    const SizedBox(height: BarzSpacing.lg),
                  ],
                  ..._memberships(context, l10n, plans),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _memberships(
    BuildContext context,
    AppLocalizations l10n,
    BusinessPlans plans,
  ) {
    final until = plans.tierUntil;
    return [
      _Membership(
        name: plans.isPro
            ? 'Dobar Pro'
            : '${l10n.plans_free} (${l10n.plans_current})',
        status: plans.isPro
            ? l10n.plans_active_until(planDate(context, plans.proUntil!))
            : l10n.plans_pro_headline,
        action: plans.isPro ? l10n.plans_manage_pro : l10n.plans_see_pro,
        onTap: () => _open(context, PlansView.pro),
      ),
      const SizedBox(height: BarzSpacing.lg),
      _Membership(
        name: '${l10n.plans_campaigns}: ${plans.tier.plan?.label ?? 'Regular'}',
        status: plans.tier == SubscriptionTier.regular || until == null
            ? l10n.plans_current
            : l10n.plans_active_until(planDate(context, until)),
        action: l10n.plans_see_campaigns,
        onTap: () => _open(context, PlansView.campaigns),
      ),
      const SizedBox(height: BarzSpacing.sm),
      Align(
        alignment: Alignment.centerLeft,
        child: PlanLink(
          label: l10n.plans_compare,
          icon: LucideIcons.columns_3,
          onPressed: () => _open(context, PlansView.compare),
        ),
      ),
    ];
  }
}

class _Membership extends StatelessWidget {
  final String name;
  final String status;
  final String action;
  final VoidCallback onTap;

  const _Membership({
    required this.name,
    required this.status,
    required this.action,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => PlanPanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          style: barzTextTheme.titleMedium!.copyWith(
            color: context.dobarColors.labelPrimary,
          ),
        ),
        PlanCaption(status),
        const SizedBox(height: BarzSpacing.sm),
        PlanLink(label: action, onPressed: onTap),
      ],
    ),
  );
}
