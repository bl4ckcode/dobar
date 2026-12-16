// M01: venue Mercado Pago connection (cubit, model and card). No network.
import 'package:barz/core/design/tokens/colors.dart';
import 'package:barz/features/venue_payments/domain/venue_payment_account.dart';
import 'package:barz/features/venue_payments/presentation/mercadopago_connect_card.dart';
import 'package:barz/features/venue_payments/presentation/venue_payment_account_cubit.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeRepository implements VenuePaymentAccountRepository {
  VenuePaymentAccount account = const VenuePaymentAccount(
    status: VenuePaymentAccountStatus.notConnected,
    purchasesEnabled: true,
  );
  int? loadError;
  int? connectError;
  int loads = 0;
  int disconnects = 0;
  final authorizationUrl = Uri.parse(
    'https://auth.mercadopago.com/authorization?state=abc',
  );

  @override
  Future<VenuePaymentAccount> load(int barId) async {
    loads++;
    if (loadError != null) throw VenuePaymentAccountException(loadError);
    return account;
  }

  @override
  Future<Uri> startConnection(int barId) async {
    if (connectError != null) throw VenuePaymentAccountException(connectError);
    return authorizationUrl;
  }

  @override
  Future<VenuePaymentAccount> disconnect(int barId) async {
    disconnects++;
    account = const VenuePaymentAccount(
      status: VenuePaymentAccountStatus.disconnected,
    );
    return account;
  }
}

void main() {
  group('VenuePaymentAccount.fromJson', () {
    test('parses the BE status payload', () {
      final account = VenuePaymentAccount.fromJson({
        'provider': 'mercadopago',
        'status': 'needs_reconnection',
        'purchases_enabled': true,
        'seller_user_id': '998877',
        'live_mode': true,
        'connected_at': '2026-12-14T12:00:00',
      });
      expect(account.status, VenuePaymentAccountStatus.needsReconnection);
      expect(account.purchasesEnabled, isTrue);
      expect(account.liveMode, isTrue);
      expect(account.connectedAt, DateTime.utc(2026, 12, 14, 12));
    });

    test('unknown status is treated as not connected', () {
      expect(
        VenuePaymentAccount.fromJson({'status': 'weird'}).status,
        VenuePaymentAccountStatus.notConnected,
      );
    });
  });

  group('VenuePaymentAccountCubit', () {
    late FakeRepository repo;
    late List<Uri> opened;
    var openResult = true;

    VenuePaymentAccountCubit build() =>
        VenuePaymentAccountCubit(repo, (url) async {
          opened.add(url);
          return openResult;
        }, barId: 7);

    setUp(() {
      repo = FakeRepository();
      opened = [];
      openResult = true;
    });

    test('load then connect opens the authorization URL', () async {
      final cubit = build();
      await cubit.load();
      expect(cubit.state.phase, VenuePaymentPhase.ready);
      await cubit.connect();
      expect(opened, [repo.authorizationUrl]);
      expect(cubit.state.busy, isFalse);
      expect(cubit.state.issue, isNull);
    });

    test('a 403 load is reported as forbidden', () async {
      repo.loadError = 403;
      final cubit = build();
      await cubit.load();
      expect(cubit.state.phase, VenuePaymentPhase.error);
      expect(cubit.state.issue, VenuePaymentIssue.forbidden);
    });

    test('connect failures do not open anything', () async {
      repo.connectError = 503;
      final cubit = build();
      await cubit.load();
      await cubit.connect();
      expect(opened, isEmpty);
      expect(cubit.state.issue, VenuePaymentIssue.connectFailed);
    });

    test('a browser that cannot open is reported', () async {
      openResult = false;
      final cubit = build();
      await cubit.load();
      await cubit.connect();
      expect(cubit.state.issue, VenuePaymentIssue.connectFailed);
    });

    test('a failed reload keeps the last known account', () async {
      final cubit = build();
      await cubit.load();
      repo.loadError = 500;
      await cubit.load();
      expect(cubit.state.phase, VenuePaymentPhase.ready);
      expect(cubit.state.account, isNotNull);
      expect(cubit.state.issue, VenuePaymentIssue.loadFailed);
    });
  });

  group('MercadoPagoConnectCard', () {
    late FakeRepository repo;
    late List<Uri> opened;

    Future<void> pump(WidgetTester tester, {required bool canManage}) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('pt'),
          theme: ThemeData(extensions: const [dobarLightColors]),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: MercadoPagoConnectCard(
              barId: 7,
              canManage: canManage,
              createCubit: (barId) =>
                  VenuePaymentAccountCubit(repo, (url) async {
                    opened.add(url);
                    return true;
                  }, barId: barId),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    setUp(() {
      repo = FakeRepository();
      opened = [];
    });

    testWidgets('owner of an unconnected venue can connect', (tester) async {
      await pump(tester, canManage: true);
      expect(find.text('Receba pelo Mercado Pago'), findsOneWidget);
      await tester.tap(find.text('Conectar Mercado Pago'));
      await tester.pumpAndSettle();
      expect(opened, [repo.authorizationUrl]);
    });

    testWidgets('other members only see the status', (tester) async {
      await pump(tester, canManage: false);
      expect(find.text('Conectar Mercado Pago'), findsNothing);
      expect(
        find.text(
          'Somente o proprietário do estabelecimento pode conectar ou alterar esta conta.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('connected venue shows status and confirms disconnect', (
      tester,
    ) async {
      repo.account = const VenuePaymentAccount(
        status: VenuePaymentAccountStatus.connected,
        purchasesEnabled: false,
        sellerUserId: '998877',
      );
      await pump(tester, canManage: true);
      expect(find.text('Conectado'), findsOneWidget);
      expect(find.text('Modo de teste'), findsOneWidget);
      expect(
        find.text(
          'Os pagamentos no app passam a usar esta conta assim que ativarmos o Mercado Pago na Dobar.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Desconectar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(repo.disconnects, 0);

      await tester.tap(find.text('Desconectar'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Desconectar').last);
      await tester.pumpAndSettle();
      expect(repo.disconnects, 1);
      expect(find.text('Conectar Mercado Pago'), findsOneWidget);
    });

    testWidgets('lapsed authorization asks the owner to reconnect', (
      tester,
    ) async {
      repo.account = const VenuePaymentAccount(
        status: VenuePaymentAccountStatus.needsReconnection,
        purchasesEnabled: true,
      );
      await pump(tester, canManage: true);
      expect(find.text('Reconectar Mercado Pago'), findsOneWidget);
      await tester.tap(find.text('Reconectar Mercado Pago'));
      await tester.pumpAndSettle();
      expect(opened, hasLength(1));
    });

    testWidgets('load failure offers a retry', (tester) async {
      repo.loadError = 500;
      await pump(tester, canManage: true);
      expect(
        find.text('Não foi possível carregar o status do Mercado Pago.'),
        findsOneWidget,
      );
      repo.loadError = null;
      await tester.tap(find.text('Tentar novamente'));
      await tester.pumpAndSettle();
      expect(find.text('Conectar Mercado Pago'), findsOneWidget);
    });
  });
}
