import 'package:barz/core/design/tokens/dobar_colors.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Version of the consent text below. Sent to the backend with the card and
/// stored with the consent timestamp; bump it together with the backend's
/// `CARD_CONSENT_VERSION` whenever the wording changes.
const cardConsentVersion = '2026-12';

/// LGPD opt-in before a card is stored at the payment provider.
///
/// Nothing is pre-ticked: the customer must tick the box to enable saving.
/// Resolves to true only when the customer agrees, false when they choose not to
/// save, and null when the sheet is dismissed (treated as no consent).
class SaveCardConsentSheet extends StatefulWidget {
  const SaveCardConsentSheet({super.key});

  static Future<bool> show(BuildContext context) async {
    final agreed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const SaveCardConsentSheet(),
    );
    return agreed == true;
  }

  @override
  State<SaveCardConsentSheet> createState() => _SaveCardConsentSheetState();
}

class _SaveCardConsentSheetState extends State<SaveCardConsentSheet> {
  bool _agreed = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;

    return Container(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
      decoration: BoxDecoration(
        color: colors.surfaceElevated,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: SafeArea(
        top: false,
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
                l10n.card_consent_title,
                textAlign: TextAlign.center,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: colors.labelPrimary,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                l10n.card_consent_body,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 14,
                  color: colors.labelSecondary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.card_consent_remove,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 12,
                  color: colors.labelSecondary,
                ),
              ),
              const SizedBox(height: 16),
              Material(
                type: MaterialType.transparency,
                child: CheckboxListTile(
                  key: const ValueKey('card-consent-checkbox'),
                  value: _agreed,
                  onChanged: (value) =>
                      setState(() => _agreed = value ?? false),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    l10n.card_consent_checkbox,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 14,
                      color: colors.labelPrimary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              FilledButton(
                key: const ValueKey('card-consent-save'),
                onPressed: _agreed
                    ? () => Navigator.of(context).pop(true)
                    : null,
                child: Text(l10n.card_consent_save),
              ),
              const SizedBox(height: 8),
              TextButton(
                key: const ValueKey('card-consent-skip'),
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l10n.card_consent_skip),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
