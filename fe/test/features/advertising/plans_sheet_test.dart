import 'dart:io';
import 'dart:ui' as ui;

import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/advertising/domain/models/ad_subscription.dart';
import 'package:barz/features/advertising/domain/models/business_plans.dart';
import 'package:barz/features/advertising/domain/repositories/business_plans_repository.dart';
import 'package:barz/features/advertising/presentation/bloc/business_plans_cubit.dart';
import 'package:barz/features/advertising/presentation/widgets/plans/business_plans_sheet.dart';
import 'package:barz/features/advertising/presentation/widgets/plans/pro_plan_card.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

const _capture = String.fromEnvironment('PLANS_CAPTURE');

class _Repository implements BusinessPlansRepository {
  BusinessPlans plans;
  PlanFailure? highlightFailure;
  final List<PlanOffer> checkouts = [];
  final List<String> highlights = [];

  _Repository(this.plans);

  @override
  Future<BusinessPlans> load(int barId) async => plans;

  @override
  Future<Uri> checkout(int barId, PlanOffer offer) async {
    checkouts.add(offer);
    return Uri.https('www.mercadopago.com.br', '/checkout');
  }

  @override
  Future<void> createHighlight(int barId, String category) async {
    if (highlightFailure != null) throw highlightFailure!;
    highlights.add(category);
  }
}

BusinessPlans _plans({
  bool pro = false,
  bool enabled = true,
  PlanSelection? pending,
}) {
  const list = {
    BusinessPlan.pro: 4900,
    BusinessPlan.master: 24900,
    BusinessPlan.vip: 74900,
  };
  const member = {BusinessPlan.master: 19900, BusinessPlan.vip: 59900};
  return BusinessPlans(
    enabled: enabled,
    proUntil: pro ? DateTime.utc(2027, 2, 1, 12) : null,
    tier: SubscriptionTier.regular,
    tierUntil: null,
    pending: pending,
    lastStatus: pending == null ? null : 'pending',
    offers: [
      for (final plan in BusinessPlan.values)
        for (final (cycle, months) in [
          (PlanCycle.monthly, 1),
          (PlanCycle.annual, 12),
        ])
          PlanOffer(
            (plan: plan, cycle: cycle),
            (pro && months == 1 ? member[plan] ?? list[plan]! : list[plan]!) *
                months,
            list[plan]! * months,
            proCents: member[plan] == null ? null : member[plan]! * months,
          ),
    ],
    allowances: PlanAllowances(
      resetsAt: DateTime.utc(2027, 2, 1, 12),
      used: const {
        PlanAllowance.scan: 3,
        PlanAllowance.campaign: 1,
        PlanAllowance.highlight: 0,
      },
      freeLimits: const {
        PlanAllowance.scan: 2,
        PlanAllowance.campaign: 0,
        PlanAllowance.highlight: 0,
      },
      proLimits: const {
        PlanAllowance.scan: 10,
        PlanAllowance.campaign: 2,
        PlanAllowance.highlight: 1,
      },
      radiusKm: 35,
      runDays: 7,
      highlightCategories: const [
        'cachaça_cocktails',
        'drinks_classicos',
        'batidas',
        'cervejas',
        'destilados',
      ],
      highlight: null,
    ),
    tiers: const [
      SubscriptionPlan(
        tier: SubscriptionTier.regular,
        name: 'Regular',
        price: 0,
        annualPrice: 0,
        commissionRate: 0.15,
        features: [
          'feature_basic_listing',
          'feature_order_management',
          'feature_basic_analytics',
        ],
      ),
      SubscriptionPlan(
        tier: SubscriptionTier.master,
        name: 'Master',
        price: 249,
        annualPrice: 2988,
        commissionRate: 0.12,
        credits: PlanCredits(
          featuredHours: 12,
          searchClicks: 1000,
          boostImpressions: 2000,
        ),
        features: [
          'feature_everything_regular',
          'feature_reduced_commission',
          'feature_monthly_credits',
          'feature_featured_home',
          'feature_sponsored_search',
          'feature_priority_support',
        ],
      ),
      SubscriptionPlan(
        tier: SubscriptionTier.vip,
        name: 'VIP',
        price: 749,
        annualPrice: 8988,
        commissionRate: 0.075,
        credits: PlanCredits(
          featuredHours: 40,
          searchClicks: 5000,
          mapHours: 100,
          boostImpressions: 10000,
        ),
        features: [
          'feature_everything_master',
          'feature_lowest_commission',
          'feature_max_credits',
          'feature_map_spotlight',
          'feature_rich_media_banners',
          'feature_verified_badge',
          'feature_dedicated_manager',
        ],
      ),
    ],
  );
}

void main() {
  final boundary = GlobalKey();
  late List<Uri> opened;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final previous = GoogleFonts.config.allowRuntimeFetching;
    GoogleFonts.config.allowRuntimeFetching = false;
    addTearDown(() => GoogleFonts.config.allowRuntimeFetching = previous);
    if (_capture.isEmpty) return;
    final inter = File(
      '../.agent-workflow/reports/business-entry/fonts/Inter.ttf',
    ).readAsBytesSync();
    for (final weight in ['regular', '500', '600', '700', '800']) {
      await (FontLoader(
        'Inter_$weight',
      )..addFont(Future.value(ByteData.sublistView(inter)))).load();
    }
    await (FontLoader('packages/flutter_lucide/lucide')..addFont(
          rootBundle.load('packages/flutter_lucide/lib/fonts/lucide.ttf'),
        ))
        .load();
  });

  setUp(() => opened = []);

  Future<void> pump(
    WidgetTester tester,
    _Repository repository, {
    PlansView view = PlansView.pro,
    Size size = const Size(360, 800),
    Brightness brightness = Brightness.dark,
    Widget? child,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    getItInjector.registerFactoryParam<BusinessPlansCubit, int, void>(
      (barId, _) => BusinessPlansCubit(repository, barId),
    );
    addTearDown(() => getItInjector.unregister<BusinessPlansCubit>());
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: brightness == Brightness.dark
              ? getBarzDarkTheme()
              : getBarzLightTheme(),
          locale: const Locale('pt'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SafeArea(
              child:
                  child ??
                  BlocProvider(
                    create: (_) => BusinessPlansCubit(repository, 7)..refresh(),
                    child: BusinessPlansSheet(
                      initialView: view,
                      open: (url) async {
                        opened.add(url);
                        return true;
                      },
                    ),
                  ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> capture(WidgetTester tester, String name) async {
    if (_capture.isEmpty) return;
    await tester.runAsync(() async {
      final image =
          await (boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_capture/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  testWidgets('free venue compares in the same sheet and buys Pro', (
    tester,
  ) async {
    final repository = _Repository(_plans());
    await pump(tester, repository);
    await capture(tester, 'pro_narrow_dark');
    expect(find.text('10 leituras de cardápio com IA por mês'), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);

    await tester.ensureVisible(find.text('Comparar planos'));
    await tester.tap(find.text('Comparar planos'));
    await tester.pumpAndSettle();
    expect(find.byType(BusinessPlansSheet), findsOneWidget);
    expect(find.text('Leituras de cardápio com IA por mês'), findsOneWidget);
    await capture(tester, 'compare_narrow_dark');
    await tester.tap(find.byTooltip('Voltar'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Anual'));
    await tester.tap(find.text('Anual'));
    await tester.pumpAndSettle();
    expect(find.text('R\$\u00a0588', findRichText: true), findsOneWidget);
    await tester.ensureVisible(find.text('Continuar no Mercado Pago'));
    await tester.tap(find.text('Continuar no Mercado Pago'));
    await tester.pumpAndSettle();
    expect(repository.checkouts.single.selection, (
      plan: BusinessPlan.pro,
      cycle: PlanCycle.annual,
    ));
    expect(opened, hasLength(1));
    expect(find.text('Conclua o pagamento no Mercado Pago'), findsOneWidget);
  });

  testWidgets('Pro member manages usage instead of buying Pro again', (
    tester,
  ) async {
    final repository = _Repository(_plans(pro: true))
      ..highlightFailure = PlanFailure.invalid;
    await pump(tester, repository);
    await capture(tester, 'member_narrow_dark');
    expect(find.text('3 de 10'), findsOneWidget);
    expect(find.text('Continuar no Mercado Pago'), findsNothing);

    await tester.ensureVisible(find.text('Cervejas'));
    await tester.tap(find.text('Cervejas'));
    await tester.pumpAndSettle();
    final activate = find.text('Ativar destaque por 7 dias');
    await tester.ensureVisible(activate);
    await tester.tap(activate);
    await tester.pumpAndSettle();
    expect(find.textContaining('Cadastre o endereço'), findsOneWidget);
    repository.highlightFailure = null;
    await tester.ensureVisible(activate);
    await tester.tap(activate);
    await tester.pumpAndSettle();
    expect(repository.highlights, ['cervejas']);
  });

  testWidgets('campaign prices show the Pro discount only to members', (
    tester,
  ) async {
    const wide = Size(1280, 900);
    await pump(
      tester,
      _Repository(_plans(pro: true)),
      view: PlansView.campaigns,
      size: wide,
      brightness: Brightness.light,
    );
    await capture(tester, 'campaigns_wide_light');
    expect(find.text('R\$\u00a0249'), findsOneWidget);
    expect(find.text('R\$\u00a0199'), findsOneWidget);
    expect(find.text('Preço Pro'), findsNWidgets(2));
    await tester.tap(find.text('Anual'));
    await tester.pumpAndSettle();
    expect(find.text('Preço Pro'), findsNothing);
    expect(find.textContaining('cobre todo o período'), findsNWidgets(2));
    await tester.ensureVisible(find.text('Comparar planos'));
    await tester.tap(find.text('Comparar planos'));
    await tester.pumpAndSettle();
    await capture(tester, 'compare_wide_light');
  });

  testWidgets('free venue reaches Pro from the campaign discount', (
    tester,
  ) async {
    await pump(tester, _Repository(_plans()), view: PlansView.campaigns);
    await capture(tester, 'campaigns_narrow_dark');
    final link = find.text('Com Pro, R\$\u00a0199/mês');
    await tester.ensureVisible(link);
    await tester.pumpAndSettle();
    await capture(tester, 'campaigns_narrow_dark_master');
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.textContaining('Cardápio pronto'), findsOneWidget);
  });

  testWidgets('a pending payment can only be resumed', (tester) async {
    await pump(
      tester,
      _Repository(
        _plans(pending: (plan: BusinessPlan.pro, cycle: PlanCycle.monthly)),
      ),
      size: const Size(1280, 900),
      brightness: Brightness.light,
    );
    await capture(tester, 'pending_wide_light');
    expect(find.text('Pagamento em processamento'), findsOneWidget);
    expect(find.text('Retomar pagamento'), findsOneWidget);
    await tester.tap(find.text('Anual'));
    await tester.pumpAndSettle();
    expect(find.text('Retomar pagamento'), findsNothing);
    expect(find.text('Há um pagamento pendente'), findsOneWidget);
  });

  testWidgets('purchases stay closed while the rollout is off', (tester) async {
    await pump(tester, _Repository(_plans(enabled: false)));
    expect(find.text('Continuar no Mercado Pago'), findsNothing);
    expect(
      find.text('A contratação ainda não está disponível'),
      findsOneWidget,
    );
  });

  testWidgets('dashboard card disappears after Pro is active', (tester) async {
    final repository = _Repository(_plans());
    await pump(
      tester,
      repository,
      child: const SingleChildScrollView(
        padding: EdgeInsets.all(BarzSpacing.lg),
        child: ProPlanCard(barId: 7),
      ),
    );
    await capture(tester, 'card_narrow_dark');
    await tester.tap(find.text('Conhecer o Pro'));
    await tester.pumpAndSettle();
    expect(find.byType(BusinessPlansSheet), findsOneWidget);
    repository.plans = _plans(pro: true);
    await tester.tap(find.byTooltip('Fechar'));
    await tester.pumpAndSettle();
    expect(find.text('Conhecer o Pro'), findsNothing);
  });
}
