import 'package:barz/core/design/tokens/dobar_colors.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/cart/domain/models/cart_models.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_bloc.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Asks where the customer is right before the order is placed.
///
/// The backend only accepts the location stored on the active check-in, so any
/// change made here is saved to the check-in first. Resolves to the location the
/// order must use, or null when the customer dismisses the sheet.
class CheckoutLocationSheet extends StatefulWidget {
  final String? current;
  final LocationConfig? config;

  const CheckoutLocationSheet({super.key, this.current, this.config});

  static Future<String?> show(
    BuildContext context, {
    required String? current,
    required LocationConfig? config,
  }) => showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => CheckoutLocationSheet(current: current, config: config),
  );

  @override
  State<CheckoutLocationSheet> createState() => _CheckoutLocationSheetState();
}

class _CheckoutLocationSheetState extends State<CheckoutLocationSheet> {
  late final TextEditingController _text;
  late bool _editing;
  String? _spotId;
  String? _error;
  bool _saving = false;

  LocationMethod get _method =>
      widget.config?.method ?? LocationMethod.tableNumber;

  String? get _current {
    final value = widget.current?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  @override
  void initState() {
    super.initState();
    _editing = _current == null;
    _text = TextEditingController(text: _current ?? '');
    if (_method == LocationMethod.spotList &&
        widget.config!.spots.any((s) => s.id == _current)) {
      _spotId = _current;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String _label(String value) {
    if (_method != LocationMethod.spotList) return value;
    final spots = widget.config!.spots.where((s) => s.id == value);
    return spots.isEmpty ? value : spots.first.name;
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    final value = (_method == LocationMethod.spotList ? _spotId : _text.text)
        ?.trim();
    if (value == null || value.isEmpty) {
      setState(() => _error = l10n.checkout_location_required);
      return;
    }
    if (value == _current) {
      Navigator.of(context).pop(value);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final code = await getItInjector<CheckinBloc>().updateLocation(value);
    if (!mounted) return;
    if (code == null) {
      Navigator.of(context).pop(value);
      return;
    }
    setState(() {
      _saving = false;
      _error = switch (code) {
        'CHECKIN_LOCATION_OCCUPIED' => l10n.checkout_location_occupied,
        'CHECKIN_INVALID_LOCATION' => l10n.checkin_invalid_location,
        _ => l10n.checkout_location_failed,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    final current = _current;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.labelSecondary.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                _editing
                    ? l10n.checkout_location_ask_title
                    : l10n.checkout_location_confirm_title,
                textAlign: TextAlign.center,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: colors.labelPrimary,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _editing || current == null
                    ? l10n.checkout_location_ask_subtitle
                    : l10n.checkout_location_confirm_subtitle(_label(current)),
                textAlign: TextAlign.center,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 14,
                  color: colors.labelSecondary,
                ),
              ),
              const SizedBox(height: 24),
              if (_editing) ...[
                _input(l10n, colors),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(l10n.checkout_location_save_cta),
                ),
              ] else ...[
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(current),
                  child: Text(l10n.checkout_location_confirm_cta),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => setState(() => _editing = true),
                  child: Text(l10n.checkout_location_edit),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _input(AppLocalizations l10n, DobarColors colors) {
    if (_method == LocationMethod.spotList) {
      return DropdownButtonFormField<String>(
        initialValue: _spotId,
        items: [
          for (final spot in widget.config!.spots)
            DropdownMenuItem(value: spot.id, child: Text(spot.name)),
        ],
        onChanged: _saving ? null : (value) => setState(() => _spotId = value),
        decoration: InputDecoration(hintText: l10n.cart_select_location),
      );
    }
    final freeText = _method == LocationMethod.freeText;
    return TextField(
      controller: _text,
      autofocus: true,
      enabled: !_saving,
      keyboardType: freeText ? TextInputType.text : TextInputType.number,
      textAlign: freeText ? TextAlign.start : TextAlign.center,
      decoration: InputDecoration(
        hintText: freeText
            ? l10n.cart_location_hint
            : l10n.cart_table_number_hint,
      ),
      onSubmitted: (_) => _save(),
    );
  }
}
