import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/rbac/rbac.dart';
import 'package:barz/features/advertising/domain/models/models.dart';
import 'package:barz/features/advertising/presentation/bloc/advertising_bloc.dart';
import 'package:barz/features/advertising/presentation/bloc/advertising_event.dart';
import 'package:barz/features/advertising/presentation/bloc/advertising_state.dart';
import 'package:barz/features/advertising/presentation/widgets/multi_step_campaign_sheet.dart';
import 'package:barz/features/session/domain/models/bar_access.dart';
import 'package:barz/features/session/domain/models/user_session.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mocktail/mocktail.dart';

const _capture = String.fromEnvironment('PLANS_CAPTURE');

class _Advertising extends Mock implements AdvertisingBloc {}

class _Session extends Mock implements SessionBloc {}

class _UserSession extends Mock implements UserSession {}

void main() {
  setUpAll(() {
    registerFallbackValue(const LoadPlans());
    final previous = GoogleFonts.config.allowRuntimeFetching;
    GoogleFonts.config.allowRuntimeFetching = false;
    addTearDown(() => GoogleFonts.config.allowRuntimeFetching = previous);
  });

  testWidgets('Pro picks Home or map and sends one placement without budget', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1200);
    addTearDown(tester.view.reset);
    final advertising = _Advertising();
    final states = StreamController<AdvertisingState>.broadcast();
    addTearDown(states.close);
    var state = const AdvertisingState();
    when(() => advertising.state).thenAnswer((_) => state);
    when(() => advertising.stream).thenAnswer((_) => states.stream);
    when(() => advertising.close()).thenAnswer((_) async {});
    final user = _UserSession();
    when(() => user.activeBar).thenReturn(
      const BarAccess(
        barId: 7,
        barName: 'Bar Teste',
        role: BarRole.owner,
        permissions: {},
      ),
    );
    final session = _Session();
    when(() => session.state).thenReturn(SessionState.ready(session: user));
    when(() => session.stream).thenAnswer((_) => const Stream.empty());
    when(() => session.close()).thenAnswer((_) async {});
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MultiBlocProvider(
          providers: [
            BlocProvider<AdvertisingBloc>.value(value: advertising),
            BlocProvider<SessionBloc>.value(value: session),
          ],
          child: MaterialApp(
            theme: getBarzDarkTheme(),
            locale: const Locale('pt'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const MultiStepCampaignSheet(),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    state = AdvertisingState(
      rateCard: RateCard.fromJson({
        'tier': 'regular',
        'pro_allowance': {
          'remaining': 2,
          'campaign_types': ['featured', 'map'],
          'radius_km': 35,
          'run_days': 7,
        },
        'placements': {
          for (final (placement, type) in [
            ('featured', 'featured'),
            ('search', 'search'),
            ('map_pin', 'map'),
          ])
            placement: {
              'placement': placement,
              'campaign_type': type,
              'pricing_model': 'cpc',
              'rate': '1.00',
              'rate_unit': '/clique',
              'min_daily_budget': '5.00',
              'allowed_budget_types': ['fixed'],
            },
        },
      }),
    );
    states.add(state);
    await tester.pump(const Duration(seconds: 1));

    Future<void> next() async {
      await tester.tap(find.byIcon(LucideIcons.chevron_right).last);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await next();
    expect(find.textContaining('Escolha tela inicial ou mapa'), findsOneWidget);
    expect(find.text('Orçamento Total'), findsNothing);
    expect(find.text(CampaignPlacement.search.label), findsNothing);
    expect(find.text(CampaignPlacement.mapPin.label), findsOneWidget);
    expect(find.text(CampaignPlacement.featured.label), findsOneWidget);
    if (_capture.isNotEmpty) {
      await tester.runAsync(() async {
        final image =
            await (boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          '$_capture/wizard.png',
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }
    for (var step = 0; step < 3; step++) {
      await next();
    }
    expect(find.text('Performance Estimada'), findsNothing);
    await tester.tap(find.byIcon(LucideIcons.rocket).last);
    await tester.pump();
    final events = verify(() => advertising.add(captureAny())).captured;
    final request = events.whereType<CreateCampaignEvent>().single.request;
    expect(request.barId, 7);
    expect(request.campaignType, CampaignType.map);
    expect(request.placementDistribution, {'map_pin': 100});
    expect(request.targeting!.radiusKm, lessThanOrEqualTo(35));
    expect(tester.takeException(), isNull);
  });
}
