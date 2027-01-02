import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/presentation/widgets/barz_loading_widget.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/advertising/data/storage/plan_checkout_store.dart';
import 'package:barz/features/advertising/domain/models/business_plans.dart';
import 'package:barz/features/advertising/domain/repositories/business_plans_repository.dart';
import 'package:barz/features/advertising/presentation/bloc/business_plans_cubit.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:url_launcher/url_launcher.dart';
import 'campaign_plans_view.dart';
import 'compare_plans_view.dart';
import 'plan_controls.dart';
import 'plan_status_notice.dart';
import 'pro_plan_view.dart';

enum PlansView { pro, campaigns, compare }

Future<bool> openPlanCheckout(Uri url) => launchUrl(
  url,
  mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
  webOnlyWindowName: '_self',
);

class BusinessPlansSheet extends StatefulWidget {
  final PlansView initialView;
  final Future<bool> Function(Uri) open;

  const BusinessPlansSheet({
    super.key,
    this.initialView = PlansView.pro,
    this.open = openPlanCheckout,
  });

  /// Ticks whenever a plans sheet closes, so other plan views can reload.
  static final closed = ValueNotifier<int>(0);

  static Future<void> show(
    BuildContext context, {
    required int barId,
    PlansView view = PlansView.pro,
  }) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    useSafeArea: true,
    backgroundColor: context.dobarColors.surface,
    constraints: const BoxConstraints(maxWidth: 1080),
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(BarzRadii.xl)),
    ),
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (_) => BlocProvider(
      create: (_) =>
          getItInjector<BusinessPlansCubit>(param1: barId)..refresh(),
      child: BusinessPlansSheet(initialView: view),
    ),
  ).whenComplete(() => closed.value++);

  @override
  State<BusinessPlansSheet> createState() => _BusinessPlansSheetState();
}

class _BusinessPlansSheetState extends State<BusinessPlansSheet> {
  late final List<PlansView> _history = [widget.initialView];
  late final AppLifecycleListener _lifecycle;
  PlanCycle _cycle = PlanCycle.monthly;

  BusinessPlansCubit get _cubit => context.read<BusinessPlansCubit>();

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      // Plans can expire while suspended, so reload even without a pending payment.
      onResume: () => _cubit.refresh(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _go(PlansView view) => setState(() {
    final known = _history.indexOf(view);
    if (known < 0) {
      _history.add(view);
    } else {
      _history.removeRange(known + 1, _history.length);
    }
  });

  void _back() => setState(_history.removeLast);

  Future<void> _checkout(PlanOffer offer) async {
    final cubit = _cubit;
    final url = await cubit.checkout(offer);
    if (url == null) return;
    PlanCheckoutStore.instance.save(cubit.barId);
    var opened = false;
    try {
      opened = await widget.open(url);
    } catch (_) {
      opened = false;
    }
    if (!opened) await cubit.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final state = context.watch<BusinessPlansCubit>().state;
    final view = _history.last;
    final plans = state.plans;
    return PopScope(
      canPop: _history.length == 1,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: FractionallySizedBox(
        heightFactor: 0.94,
        child: Column(
          children: [
            _Header(
              title: switch (view) {
                PlansView.pro => 'Dobar Pro',
                PlansView.campaigns => l10n.plans_campaigns,
                PlansView.compare => l10n.plans_compare,
              },
              onBack: _history.length > 1 ? _back : null,
            ),
            Divider(height: 1, color: planBorder(context)),
            Expanded(
              child: AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.topCenter,
                  children: [...previous, ?current],
                ),
                child: KeyedSubtree(
                  key: ValueKey((view, plans == null)),
                  child: plans == null
                      ? _empty(l10n, state)
                      : view == PlansView.compare
                      ? ComparePlansView(plans: plans)
                      : _content(l10n, state, plans, view),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _empty(AppLocalizations l10n, BusinessPlansState state) {
    if (state.busy) return const Center(child: BarzLoadingWidget());
    return SingleChildScrollView(
      padding: const EdgeInsets.all(BarzSpacing.lg),
      child: PlanFailureNotice(
        failure: state.failure,
        onRefresh: _cubit.refresh,
      ),
    );
  }

  Widget _content(
    AppLocalizations l10n,
    BusinessPlansState state,
    BusinessPlans plans,
    PlansView view,
  ) {
    final body = switch (view) {
      PlansView.campaigns => CampaignPlansView(
        plans: plans,
        cycle: _cycle,
        busy: state.busy,
        onCycle: (cycle) => setState(() => _cycle = cycle),
        onCheckout: _checkout,
        onShowPro: () => _go(PlansView.pro),
      ),
      _ when plans.isPro => ProMemberView(
        plans: plans,
        busy: state.busy,
        message: switch (state.failure) {
          null => null,
          PlanFailure.invalid => l10n.plans_highlight_no_address,
          PlanFailure.conflict => l10n.plans_highlight_used,
          PlanFailure.forbidden => l10n.plans_error_forbidden,
          PlanFailure.unavailable => l10n.plans_error_unavailable,
        },
        onHighlight: _cubit.createHighlight,
      ),
      _ => ProOfferView(
        plans: plans,
        cycle: _cycle,
        busy: state.busy,
        onCycle: (cycle) => setState(() => _cycle = cycle),
        onCheckout: _checkout,
      ),
    };
    return SingleChildScrollView(
      padding: const EdgeInsets.all(BarzSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (PlanStatusNotice.visible(plans, returning: false)) ...[
            PlanStatusNotice(
              plans: plans,
              onRefresh: state.busy ? null : _cubit.refresh,
            ),
            const SizedBox(height: BarzSpacing.lg),
          ],
          body,
          const SizedBox(height: BarzSpacing.lg),
          Wrap(
            spacing: BarzSpacing.lg,
            children: [
              PlanLink(
                label: l10n.plans_compare,
                icon: LucideIcons.columns_3,
                onPressed: () => _go(PlansView.compare),
              ),
              if (view == PlansView.pro)
                PlanLink(
                  label: l10n.plans_see_campaigns,
                  icon: LucideIcons.megaphone,
                  onPressed: () => _go(PlansView.campaigns),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String title;
  final VoidCallback? onBack;

  const _Header({required this.title, required this.onBack});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: BarzSpacing.sm,
        vertical: BarzSpacing.sm,
      ),
      child: Row(
        children: [
          if (onBack != null)
            IconButton(
              tooltip: l10n.plans_back,
              onPressed: onBack,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(LucideIcons.arrow_left, color: colors.labelPrimary),
            )
          else
            const SizedBox(width: BarzSpacing.sm),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: barzTextTheme.titleLarge!.copyWith(
                  color: colors.labelPrimary,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: () => Navigator.of(context).pop(),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: Icon(LucideIcons.x, color: colors.labelSecondary),
          ),
        ],
      ),
    );
  }
}
