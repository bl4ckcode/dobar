import 'package:barz/features/payments/domain/models/billing_address.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Billing address inputs. Reports a validated [BillingAddress] (or null while
/// incomplete) on every change. Entry is manual; no lookup is required.
class BillingAddressFields extends StatefulWidget {
  final bool isDark;
  final ValueChanged<BillingAddress?> onChanged;
  final BillingAddress? initial;

  const BillingAddressFields({
    super.key,
    required this.isDark,
    required this.onChanged,
    this.initial,
  });

  @override
  State<BillingAddressFields> createState() => _BillingAddressFieldsState();
}

class _BillingAddressFieldsState extends State<BillingAddressFields> {
  final _zip = TextEditingController();
  final _street = TextEditingController();
  final _number = TextEditingController();
  final _complement = TextEditingController();
  final _neighborhood = TextEditingController();
  final _city = TextEditingController();
  final _state = TextEditingController();

  @override
  void initState() {
    super.initState();
    final a = widget.initial;
    if (a != null) {
      _zip.text = a.zipCode;
      _street.text = a.street;
      _number.text = a.number;
      _complement.text = a.complement ?? '';
      _neighborhood.text = a.neighborhood;
      _city.text = a.city;
      _state.text = a.state;
    }
  }

  @override
  void dispose() {
    for (final c in [
      _zip,
      _street,
      _number,
      _complement,
      _neighborhood,
      _city,
      _state,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _notify() {
    widget.onChanged(
      BillingAddress.tryCreate(
        zipCode: _zip.text,
        street: _street.text,
        number: _number.text,
        complement: _complement.text,
        neighborhood: _neighborhood.text,
        city: _city.text,
        state: _state.text,
      ),
    );
  }

  Widget _field(
    String key,
    TextEditingController controller,
    String label, {
    TextInputType? keyboardType,
    List<TextInputFormatter>? formatters,
    TextCapitalization capitalization = TextCapitalization.words,
    int? maxLength,
  }) {
    final textColor = widget.isDark ? Colors.white : Colors.black87;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        key: ValueKey(key),
        controller: controller,
        keyboardType: keyboardType,
        inputFormatters: formatters,
        textCapitalization: capitalization,
        maxLength: maxLength,
        onChanged: (_) => _notify(),
        style: TextStyle(color: textColor),
        decoration: InputDecoration(
          labelText: label,
          counterText: '',
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _field(
          'billing_zip',
          _zip,
          l10n.payment_billing_zip,
          keyboardType: TextInputType.number,
          formatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9-]'))],
          maxLength: 9,
        ),
        _field('billing_street', _street, l10n.payment_billing_street),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _field(
                'billing_number',
                _number,
                l10n.payment_billing_number,
                capitalization: TextCapitalization.none,
                maxLength: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: _field(
                'billing_complement',
                _complement,
                l10n.payment_billing_complement,
                maxLength: 60,
              ),
            ),
          ],
        ),
        _field(
          'billing_neighborhood',
          _neighborhood,
          l10n.payment_billing_neighborhood,
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: _field('billing_city', _city, l10n.payment_billing_city),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _field(
                'billing_state',
                _state,
                l10n.payment_billing_state,
                capitalization: TextCapitalization.characters,
                formatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z]')),
                ],
                maxLength: 2,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
