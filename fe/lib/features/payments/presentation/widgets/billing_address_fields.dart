import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/payments/domain/models/billing_address.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Raw billing inputs, owned by the host so an incomplete draft survives
/// navigating away from and back to the billing fields.
class BillingAddressDraft {
  final zip = TextEditingController();
  final street = TextEditingController();
  final number = TextEditingController();
  final complement = TextEditingController();
  final neighborhood = TextEditingController();
  final city = TextEditingController();
  final state = TextEditingController();

  /// The validated address, or null while any required field is missing/invalid.
  BillingAddress? build() => BillingAddress.tryCreate(
    zipCode: zip.text,
    street: street.text,
    number: number.text,
    complement: complement.text,
    neighborhood: neighborhood.text,
    city: city.text,
    state: state.text,
  );

  void dispose() {
    for (final c in [
      zip,
      street,
      number,
      complement,
      neighborhood,
      city,
      state,
    ]) {
      c.dispose();
    }
  }
}

/// Billing address inputs. Reports a validated [BillingAddress] (or null while
/// incomplete) on every change. Entry is manual; no lookup is required.
class BillingAddressFields extends StatelessWidget {
  final BillingAddressDraft draft;
  final ValueChanged<BillingAddress?> onChanged;

  const BillingAddressFields({
    super.key,
    required this.draft,
    required this.onChanged,
  });

  Widget _field(
    BuildContext context,
    String key,
    TextEditingController controller,
    String label, {
    TextInputType? keyboardType,
    List<TextInputFormatter>? formatters,
    TextCapitalization capitalization = TextCapitalization.words,
    required int maxLength,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        key: ValueKey(key),
        controller: controller,
        keyboardType: keyboardType,
        inputFormatters: formatters,
        textCapitalization: capitalization,
        maxLength: maxLength,
        maxLengthEnforcement: MaxLengthEnforcement.enforced,
        onChanged: (_) => onChanged(draft.build()),
        style: TextStyle(color: context.dobarColors.labelPrimary),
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
          context,
          'billing_zip',
          draft.zip,
          l10n.payment_billing_zip,
          keyboardType: TextInputType.number,
          formatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9-]'))],
          maxLength: 9,
        ),
        _field(
          context,
          'billing_street',
          draft.street,
          l10n.payment_billing_street,
          maxLength: BillingAddress.maxStreet,
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _field(
                context,
                'billing_number',
                draft.number,
                l10n.payment_billing_number,
                capitalization: TextCapitalization.none,
                maxLength: BillingAddress.maxNumber,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: _field(
                context,
                'billing_complement',
                draft.complement,
                l10n.payment_billing_complement,
                maxLength: BillingAddress.maxComplement,
              ),
            ),
          ],
        ),
        _field(
          context,
          'billing_neighborhood',
          draft.neighborhood,
          l10n.payment_billing_neighborhood,
          maxLength: BillingAddress.maxNeighborhood,
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: _field(
                context,
                'billing_city',
                draft.city,
                l10n.payment_billing_city,
                maxLength: BillingAddress.maxCity,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _field(
                context,
                'billing_state',
                draft.state,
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
