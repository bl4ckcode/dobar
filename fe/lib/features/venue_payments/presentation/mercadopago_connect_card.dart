import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/venue_payments/domain/venue_payment_account.dart';
import 'package:barz/features/venue_payments/presentation/venue_payment_account_cubit.dart';
import 'package:barz/l10n/app_localizations.dart';

/// Connection status and actions for a venue's Mercado Pago account (spec M01).
///
/// Owners can connect, reconnect and disconnect; other members with billing
/// access only see the status. The status is re-read when the app resumes,
/// because on mobile the authorization happens in the system browser.
class MercadoPagoConnectCard extends StatelessWidget {
  final int barId;
  final bool canManage;

  /// Test seam; production uses the injected cubit.
  final VenuePaymentAccountCubit Function(int barId)? createCubit;

  const MercadoPagoConnectCard({
    super.key,
    required this.barId,
    required this.canManage,
    this.createCubit,
  });

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      key: ValueKey(barId),
      create: (_) =>
          (createCubit?.call(barId) ??
                getItInjector<VenuePaymentAccountCubit>(param1: barId))
            ..load(),
      child: _MercadoPagoConnectView(canManage: canManage),
    );
  }
}

class _MercadoPagoConnectView extends StatefulWidget {
  final bool canManage;
  const _MercadoPagoConnectView({required this.canManage});

  @override
  State<_MercadoPagoConnectView> createState() =>
      _MercadoPagoConnectViewState();
}

class _MercadoPagoConnectViewState extends State<_MercadoPagoConnectView> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (mounted) context.read<VenuePaymentAccountCubit>().load();
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _confirmDisconnect(BuildContext context) async {
    final t = AppLocalizations.of(context)!;
    final cubit = context.read<VenuePaymentAccountCubit>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t.vp_disconnectTitle),
        content: Text(t.vp_disconnectBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t.vp_cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: Text(t.vp_disconnect),
          ),
        ],
      ),
    );
    if (confirmed == true) await cubit.disconnect();
  }

  String _issueText(AppLocalizations t, VenuePaymentIssue issue) =>
      switch (issue) {
        VenuePaymentIssue.loadFailed => t.vp_loadFailed,
        VenuePaymentIssue.connectFailed => t.vp_connectFailed,
        VenuePaymentIssue.disconnectFailed => t.vp_disconnectFailed,
        VenuePaymentIssue.forbidden => t.vp_forbidden,
      };

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final dobar = context.dobarColors;
    final scheme = Theme.of(context).colorScheme;

    return BlocBuilder<VenuePaymentAccountCubit, VenuePaymentAccountState>(
      builder: (context, state) {
        final cubit = context.read<VenuePaymentAccountCubit>();
        final account = state.account;
        final status =
            account?.status ?? VenuePaymentAccountStatus.notConnected;

        Widget primaryButton(String label, VoidCallback? onPressed) =>
            FilledButton.icon(
              onPressed: onPressed,
              icon: state.busy
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: dobar.buttonOnPrimary,
                      ),
                    )
                  : const Icon(LucideIcons.link, size: 18),
              label: Text(label),
              style: FilledButton.styleFrom(
                backgroundColor: dobar.buttonPrimary,
                foregroundColor: dobar.buttonOnPrimary,
                minimumSize: const Size(0, 48),
              ),
            );

        final children = <Widget>[
          Row(
            children: [
              Icon(LucideIcons.wallet, color: dobar.labelPrimary, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  t.vp_title,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: dobar.labelPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (status == VenuePaymentAccountStatus.connected)
                _StatusChip(
                  label: t.vp_connected,
                  icon: LucideIcons.circle_check,
                ),
            ],
          ),
          const SizedBox(height: 12),
        ];

        if (state.phase == VenuePaymentPhase.loading) {
          children.add(const LinearProgressIndicator());
        } else if (state.phase == VenuePaymentPhase.error) {
          children.addAll([
            _Message(_issueText(t, state.issue!), error: true),
            OutlinedButton(onPressed: cubit.load, child: Text(t.vp_retry)),
          ]);
        } else {
          switch (status) {
            case VenuePaymentAccountStatus.connected:
              children.addAll([
                _Message(t.vp_body),
                if (account!.sellerUserId != null)
                  _Message('Mercado Pago · ${account.sellerUserId}'),
                if (!account.liveMode) _Message(t.vp_testMode),
                if (!account.purchasesEnabled) _Message(t.vp_notActiveYet),
                if (widget.canManage)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: state.busy
                          ? null
                          : () => _confirmDisconnect(context),
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.error,
                      ),
                      child: Text(t.vp_disconnect),
                    ),
                  ),
              ]);
            case VenuePaymentAccountStatus.needsReconnection:
              children.addAll([
                _Message(t.vp_needsReconnection, error: true),
                if (widget.canManage)
                  primaryButton(
                    t.vp_reconnect,
                    state.busy ? null : cubit.connect,
                  )
                else
                  _Message(t.vp_ownerOnly),
              ]);
            case VenuePaymentAccountStatus.disconnected:
            case VenuePaymentAccountStatus.notConnected:
              children.addAll([
                _Message(t.vp_body),
                _Message(t.vp_requirements),
                if (widget.canManage)
                  primaryButton(t.vp_connect, state.busy ? null : cubit.connect)
                else
                  _Message(t.vp_ownerOnly),
              ]);
          }
          if (state.issue != null) {
            children.insert(
              2,
              _Message(_issueText(t, state.issue!), error: true),
            );
          }
        }

        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: dobar.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        );
      },
    );
  }
}

class _Message extends StatelessWidget {
  final String text;
  final bool error;
  const _Message(this.text, {this.error = false});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Semantics(
      liveRegion: error,
      child: Text(
        text,
        style: TextStyle(
          color: error
              ? Theme.of(context).colorScheme.error
              : context.dobarColors.labelSecondary,
        ),
      ),
    ),
  );
}

class _StatusChip extends StatelessWidget {
  final String label;
  final IconData icon;
  const _StatusChip({required this.label, required this.icon});

  @override
  Widget build(BuildContext context) {
    final dobar = context.dobarColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: dobar.labelSelected,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: dobar.labelOnSelected),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: dobar.labelOnSelected,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
