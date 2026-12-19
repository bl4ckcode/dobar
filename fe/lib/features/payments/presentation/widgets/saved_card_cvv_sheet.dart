import 'package:barz/core/design/tokens/dobar_colors.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

/// Asks for the security code of a saved card. Mercado Pago never stores the
/// CVV, so every payment with a saved card needs it again. Resolves to the
/// digits typed, or null when dismissed. Never logged or kept after the token.
class SavedCardCvvSheet extends StatefulWidget {
  final String cardLabel;

  const SavedCardCvvSheet({super.key, required this.cardLabel});

  static Future<String?> show(
    BuildContext context, {
    required String cardLabel,
  }) => showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => SavedCardCvvSheet(cardLabel: cardLabel),
  );

  @override
  State<SavedCardCvvSheet> createState() => _SavedCardCvvSheetState();
}

class _SavedCardCvvSheetState extends State<SavedCardCvvSheet> {
  final _cvv = TextEditingController();
  bool _invalid = false;

  @override
  void dispose() {
    _cvv.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _cvv.text.trim();
    if (code.length < 3 || code.length > 4) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;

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
              l10n.saved_card_cvv_title,
              textAlign: TextAlign.center,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: colors.labelPrimary,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              l10n.saved_card_cvv_subtitle(widget.cardLabel),
              textAlign: TextAlign.center,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 14,
                color: colors.labelSecondary,
              ),
            ),
            const SizedBox(height: 24),
            TextField(
              key: const ValueKey('saved-card-cvv-field'),
              controller: _cvv,
              autofocus: true,
              obscureText: true,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(4),
              ],
              decoration: InputDecoration(
                hintText: l10n.saved_card_cvv_hint,
                errorText: _invalid ? l10n.saved_card_cvv_invalid : null,
              ),
              onChanged: (_) {
                if (_invalid) setState(() => _invalid = false);
              },
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 24),
            FilledButton(
              key: const ValueKey('saved-card-cvv-submit'),
              onPressed: _submit,
              child: Text(l10n.saved_card_cvv_cta),
            ),
          ],
        ),
      ),
    );
  }
}
