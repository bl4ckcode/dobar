import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:barz/l10n/app_localizations.dart';

/// Shows the outcome of a Mercado Pago connection once, when the backend
/// callback sends the owner back with `?mercadopago=connected|error&reason=…`
/// (spec M01), then drops the query so a reload does not repeat it.
///
/// The return is a full page load on web, so the venue that started the
/// connection comes back as `bar_id` and is reselected through [onVenue].
class MercadoPagoReturnNotice extends StatefulWidget {
  final String? result;
  final String? reason;
  final int? barId;
  final void Function(int barId)? onVenue;
  final String cleanPath;
  final Widget child;

  const MercadoPagoReturnNotice({
    super.key,
    required this.result,
    required this.reason,
    this.barId,
    this.onVenue,
    required this.cleanPath,
    required this.child,
  });

  @override
  State<MercadoPagoReturnNotice> createState() =>
      _MercadoPagoReturnNoticeState();
}

class _MercadoPagoReturnNoticeState extends State<MercadoPagoReturnNotice> {
  @override
  void initState() {
    super.initState();
    if (widget.result == null) return;
    final barId = widget.barId;
    if (barId != null) widget.onVenue?.call(barId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final t = AppLocalizations.of(context)!;
      final connected = widget.result == 'connected';
      final message = connected
          ? t.vp_resultConnected
          : switch (widget.reason) {
              'denied' => t.vp_resultDenied,
              'payments_pending' => t.vp_resultPaymentsPending,
              'connection_changed' => t.vp_resultChanged,
              _ => t.vp_resultError,
            };
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: connected
              ? null
              : Theme.of(context).colorScheme.error,
        ),
      );
      GoRouter.maybeOf(context)?.replace(widget.cleanPath);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
