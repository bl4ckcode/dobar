import 'package:flutter/material.dart';
import 'package:barz/core/design/tokens/colors.dart';
import 'package:barz/l10n/app_localizations.dart';
import '../../domain/models/checkout_models.dart';

class SavedCardsList extends StatelessWidget {
  final List<SavedCard> cards;
  final String? selectedCardId;
  final Function(String) onSelectCard;
  final VoidCallback onAddCard;
  final bool isDark;

  const SavedCardsList({
    super.key,
    required this.cards,
    required this.selectedCardId,
    required this.onSelectCard,
    required this.onAddCard,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.payment_saved_cards,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: isDark ? textOnDark : textPrimary,
            ),
          ),
          for (final card in cards) ...[
            const SizedBox(height: 12),
            _SavedCardRow(
              card: card,
              isSelected: card.id == selectedCardId,
              onTap: () => onSelectCard(card.id),
            ),
          ],
          const SizedBox(height: 12),
          _AddCardRow(isDark: isDark, onTap: onAddCard),
        ],
      ),
    );
  }
}

class _SavedCardRow extends StatelessWidget {
  final SavedCard card;
  final bool isSelected;
  final VoidCallback onTap;

  const _SavedCardRow({
    required this.card,
    required this.isSelected,
    required this.onTap,
  });

  Color _getBrandColor(CardBrand brand) {
    switch (brand) {
      case CardBrand.visa:
        return Colors.blue.shade600;
      case CardBrand.mastercard:
        return Colors.orange.shade500;
      case CardBrand.elo:
        return Colors.yellow.shade600;
      default:
        return Colors.blue.shade600;
    }
  }

  String _getBrandText(CardBrand brand) {
    switch (brand) {
      case CardBrand.visa:
        return 'VISA';
      case CardBrand.mastercard:
        return 'MC';
      case CardBrand.elo:
        return 'ELO';
      default:
        return 'CARD';
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Semantics(
      button: true,
      selected: isSelected,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF2B2B2B), Color(0xFF141414)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isSelected ? barzGold : Colors.transparent,
              width: 2,
            ),
            boxShadow: [
              if (isSelected)
                BoxShadow(
                  color: barzGold.withValues(alpha: 0.3),
                  blurRadius: 10,
                ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(vertical: 6),
                decoration: BoxDecoration(
                  color: _getBrandColor(card.brand),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  _getBrandText(card.brand),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '•••• ${card.last4}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontFamily: 'monospace',
                        fontSize: 15,
                        letterSpacing: 2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.payment_expires_label(card.expiry),
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected ? barzGold : Colors.transparent,
                  border: Border.all(
                    color: isSelected ? barzGold : Colors.white38,
                    width: 2,
                  ),
                ),
                child: isSelected
                    ? const Icon(Icons.check, size: 16, color: barzDark)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddCardRow extends StatelessWidget {
  final bool isDark;
  final VoidCallback onTap;

  const _AddCardRow({required this.isDark, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Semantics(
      button: true,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? barzDarkLight : surfaceMuted,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? const Color(0xFF444444) : const Color(0xFFDDDDDD),
              width: 2,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.add, color: textSecondary, size: 20),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  l10n.payment_add_card,
                  style: const TextStyle(
                    color: textSecondary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
