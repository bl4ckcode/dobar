import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';
import 'package:barz/core/theme/theme_cubit.dart';
import 'package:barz/core/locale/locale_cubit.dart';
import 'package:barz/core/rbac/rbac.dart';
import 'package:barz/core/router/app_routes.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:barz/ui/business/forms/business_details_form.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/business_settings/presentation/bloc/business_settings_bloc.dart';
import 'package:barz/features/business_settings/presentation/bloc/business_settings_event.dart';
import 'package:barz/features/business_settings/presentation/bloc/business_settings_state.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:barz/features/venue_payments/presentation/mercadopago_connect_card.dart';

class BusinessSettingsPage extends StatelessWidget {
  const BusinessSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider.value(
      value: getItInjector<BusinessSettingsBloc>(),
      child: BlocBuilder<SessionBloc, SessionState>(
        builder: (context, state) {
          if (state is! SessionReady) {
            return const Center(child: CircularProgressIndicator());
          }

          final activeBar = state.session.activeBar;
          if (activeBar == null) return const SizedBox.shrink();

          final l10n = AppLocalizations.of(context)!;
          final dobar = context.dobarColors;
          final mutedColor = dobar.labelSecondary;
          final bgColor = dobar.background;

          return Scaffold(
            backgroundColor: bgColor,
            body: SafeArea(
              bottom: false,
              child: ResponsiveCenterContainer(
                maxWidthPercentage: 0.8,
                maxWidth: 1200,
                padding: const EdgeInsets.symmetric(horizontal: BarzSpacing.md),
                child: ListView(
                  children: [
                    _SettingsHeader(
                      barName: activeBar.barName,
                      role: activeBar.role.displayName,
                    ),

                    _SectionHeader(label: l10n.settings_general),

                    // App Appearance with Sun/Moon icons on both sides (Lovable pattern)
                    BlocBuilder<ThemeCubit, ThemeMode>(
                      builder: (context, themeMode) {
                        final isDark = themeMode == ThemeMode.dark;
                        return _SettingItem(
                          icon: LucideIcons.palette,
                          label: l10n.settings_app_appearance,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                LucideIcons.sun,
                                size: 14,
                                color: isDark ? mutedColor : barzGold,
                              ),
                              const SizedBox(width: 6),
                              SizedBox(
                                height: 24,
                                child: Switch.adaptive(
                                  value: isDark,
                                  onChanged: (_) {
                                    context.read<ThemeCubit>().toggleTheme();
                                  },
                                  activeTrackColor: barzGold.withValues(
                                    alpha: 0.4,
                                  ),
                                  activeThumbColor: barzGold,
                                  inactiveTrackColor: mutedColor.withValues(
                                    alpha: 0.2,
                                  ),
                                  inactiveThumbColor: mutedColor,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Icon(
                                LucideIcons.moon,
                                size: 14,
                                color: isDark ? barzGold : mutedColor,
                              ),
                            ],
                          ),
                        );
                      },
                    ).animate().fadeIn(delay: 50.ms).slideY(begin: 0.1, end: 0),

                    // Language selector (dynamically shows current locale)
                    BlocBuilder<LocaleCubit, Locale>(
                          builder: (context, locale) {
                            final languageName = _languageDisplayName(
                              locale.languageCode,
                            );
                            return _SettingItem(
                              icon: LucideIcons.globe,
                              label: l10n.settings_language,
                              trailing: Text(
                                languageName,
                                style: TextStyle(
                                  color: mutedColor,
                                  fontSize: 13,
                                ),
                              ),
                              onTap: () => _showLanguageSelector(context),
                            );
                          },
                        )
                        .animate()
                        .fadeIn(delay: 100.ms)
                        .slideY(begin: 0.1, end: 0),

                    // Business Details
                    _SettingItem(
                          icon: LucideIcons.store,
                          label: l10n.settings_business_details,
                          trailing: Text(
                            l10n.edit,
                            style: TextStyle(color: mutedColor, fontSize: 13),
                          ),
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const BusinessDetailsForm(),
                              ),
                            );
                          },
                        )
                        .animate()
                        .fadeIn(delay: 150.ms)
                        .slideY(begin: 0.1, end: 0),

                    // Contact Settings
                    _SettingItem(
                          icon: LucideIcons.settings,
                          label: l10n.settings_contact_settings,
                          onTap: () {
                            _showComingSoon(
                              context,
                              l10n.settings_contact_settings,
                            );
                          },
                        )
                        .animate()
                        .fadeIn(delay: 200.ms)
                        .slideY(begin: 0.1, end: 0),

                    // M01: the venue's own Mercado Pago account receives in-app payments.
                    if (activeBar.role == BarRole.owner ||
                        activeBar.hasPermission(Permission.billingView)) ...[
                      _SectionHeader(label: l10n.vp_settingsSection),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: MercadoPagoConnectCard(
                          barId: activeBar.barId,
                          canManage: activeBar.role == BarRole.owner,
                        ),
                      ),
                    ],

                    _SectionHeader(label: l10n.settings_legal_compliance),

                    // Terms of Service
                    _SettingItem(
                          icon: LucideIcons.file_text,
                          label: l10n.settings_terms_of_service,
                          onTap: () {
                            AppRoute.termsOfService.push(context);
                          },
                        )
                        .animate()
                        .fadeIn(delay: 250.ms)
                        .slideY(begin: 0.1, end: 0),

                    // Privacy Policy
                    _SettingItem(
                          icon: LucideIcons.shield_check,
                          label: l10n.settings_privacy_policy,
                          onTap: () {
                            AppRoute.privacyPolicy.push(context);
                          },
                        )
                        .animate()
                        .fadeIn(delay: 300.ms)
                        .slideY(begin: 0.1, end: 0),

                    // Operational Rules
                    _SettingItem(
                          icon: LucideIcons.scale,
                          label: l10n.settings_operational_rules,
                          onTap: () {
                            _showComingSoon(
                              context,
                              l10n.settings_operational_rules,
                            );
                          },
                        )
                        .animate()
                        .fadeIn(delay: 350.ms)
                        .slideY(begin: 0.1, end: 0),

                    BlocConsumer<BusinessSettingsBloc, BusinessSettingsState>(
                      listener: (context, state) {
                        if (state.error != null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(state.error!),
                              behavior: SnackBarBehavior.floating,
                              backgroundColor: errorRed,
                            ),
                          );
                        }
                        if (state.deleteResult != null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(state.deleteResult!.message),
                              behavior: SnackBarBehavior.floating,
                              backgroundColor: successGreen,
                            ),
                          );
                        }
                        if (state.deactivateResult != null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(state.deactivateResult!.message),
                              behavior: SnackBarBehavior.floating,
                              backgroundColor: successGreen,
                            ),
                          );
                        }
                      },
                      builder: (context, state) {
                        return _DangerZone(
                          isProcessing: state.isProcessing,
                          onDeleteBusinessData: (barId) =>
                              _executeDeleteBusinessData(context, barId),
                          onDeactivateAccount: (barId) =>
                              _executeDeactivateAccount(context, barId),
                        );
                      },
                    ),

                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Center(
                        child: Text(
                          l10n.settings_version_session_active('2.4.1'),
                          style: TextStyle(
                            fontFamily: 'Courier',
                            letterSpacing: 2,
                            color: mutedColor,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  String _languageDisplayName(String code) {
    switch (code) {
      case 'pt':
        return 'Português';
      case 'es':
        return 'Español';
      default:
        return 'English';
    }
  }

  void _showLanguageSelector(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final currentLocale = context.read<LocaleCubit>().state;
    showModalBottomSheet(
      context: context,
      backgroundColor: context.dobarColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        final colors = context.dobarColors;
        final localeCubit = context.read<LocaleCubit>();
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.labelSecondary.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  l10n.settings_select_language,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: colors.labelPrimary,
                  ),
                ),
                const SizedBox(height: 16),
                _LanguageOption(
                  label: l10n.settings_lang_english,
                  subtitle: l10n.settings_lang_english_sub,
                  isSelected: currentLocale.languageCode == 'en',
                  onTap: () {
                    localeCubit.setLanguageCode('en');
                    Navigator.pop(context);
                  },
                ),
                _LanguageOption(
                  label: l10n.settings_lang_portuguese,
                  subtitle: l10n.settings_lang_portuguese_sub,
                  isSelected: currentLocale.languageCode == 'pt',
                  onTap: () {
                    localeCubit.setLanguageCode('pt');
                    Navigator.pop(context);
                  },
                ),
                _LanguageOption(
                  label: l10n.settings_lang_spanish,
                  subtitle: l10n.settings_lang_spanish_sub,
                  isSelected: currentLocale.languageCode == 'es',
                  onTap: () {
                    localeCubit.setLanguageCode('es');
                    Navigator.pop(context);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _executeDeleteBusinessData(BuildContext context, int barId) {
    context.read<BusinessSettingsBloc>().add(DeleteBusinessData(barId));
  }

  void _executeDeactivateAccount(BuildContext context, int barId) {
    context.read<BusinessSettingsBloc>().add(DeactivateAccount(barId));
  }

  void _showComingSoon(BuildContext context, String feature) {
    final l10n = AppLocalizations.of(context)!;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.business_feature_coming_soon(feature)),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }
}

class _LanguageOption extends StatelessWidget {
  final String label;
  final String subtitle;
  final bool isSelected;
  final VoidCallback onTap;

  const _LanguageOption({
    required this.label,
    required this.subtitle,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.dobarColors;
    return ListTile(
      leading: Icon(
        isSelected ? LucideIcons.circle_check : LucideIcons.languages,
        color: isSelected ? barzGold : colors.labelSecondary,
        size: 22,
      ),
      title: Text(
        label,
        style: TextStyle(
          color: isSelected ? barzGold : colors.labelPrimary,
          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(color: colors.labelSecondary, fontSize: 12),
      ),
      trailing: isSelected
          ? const Icon(LucideIcons.check, color: barzGold, size: 18)
          : null,
      onTap: onTap,
    );
  }
}

class _SettingsHeader extends StatelessWidget {
  final String barName;
  final String role;

  const _SettingsHeader({required this.barName, required this.role});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final dobar = context.dobarColors;
    final textColor = dobar.labelPrimary;
    final mutedColor = dobar.labelSecondary;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: barzGold),
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: Text(
                        role.toUpperCase(),
                        style: const TextStyle(
                          color: barzGold,
                          fontFamily: 'Courier',
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      barName.toUpperCase(),
                      style: TextStyle(
                        color: textColor,
                        fontFamily: 'Courier',
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'SYSTEM_SETTINGS // BUSINESS_CONTROL',
                      style: TextStyle(
                        color: mutedColor,
                        fontSize: 12,
                        letterSpacing: 1,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(LucideIcons.store, color: mutedColor, size: 20),
                onPressed: () {},
              ).animate().fadeIn().scale(),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              _HeaderAction(
                label: l10n.settings_switch_bar,
                icon: LucideIcons.chevron_right,
                onTap: () {},
                color: barzGold,
              ),
              const SizedBox(width: 16),
              Text('|', style: TextStyle(color: dobar.surfaceElevated)),
              const SizedBox(width: 16),
              _HeaderAction(
                label: l10n.settings_view_public_profile,
                icon: LucideIcons.chevron_right,
                onTap: () {},
                color: mutedColor,
              ),
            ],
          ),
          const SizedBox(height: 32),
          Divider(color: dobar.surfaceElevated),
        ],
      ),
    );
  }
}

class _HeaderAction extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final Color color;

  const _HeaderAction({
    required this.label,
    required this.icon,
    required this.onTap,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label.toUpperCase(),
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.bold,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(width: 4),
          Icon(icon, color: color, size: 14),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String label;

  const _SectionHeader({required this.label});

  @override
  Widget build(BuildContext context) {
    final mutedColor = context.dobarColors.labelSecondary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 12),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          color: mutedColor,
          fontFamily: 'Courier',
          fontSize: 11,
          fontWeight: FontWeight.bold,
          letterSpacing: 2,
        ),
      ),
    );
  }
}

class _SettingItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool destructive;

  const _SettingItem({
    required this.icon,
    required this.label,
    this.trailing,
    this.onTap,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final dobar = context.dobarColors;
    final theme = Theme.of(context);
    final color = destructive ? errorRed : dobar.labelPrimary;
    final iconColor = destructive ? errorRed : dobar.labelSecondary;
    final bgColor = dobar.background;
    final dividerColor = theme.colorScheme.outline;

    return InkWell(
      onTap: onTap,
      child: Container(
        height: 72,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        decoration: BoxDecoration(
          color: bgColor,
          border: Border(bottom: BorderSide(color: dividerColor)),
        ),
        child: Row(
          children: [
            Icon(icon, color: iconColor, size: 20),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            ?trailing,
            if (trailing == null)
              Icon(
                LucideIcons.chevron_right,
                color: destructive
                    ? errorRed.withValues(alpha: 0.4)
                    : dividerColor,
                size: 18,
              ),
          ],
        ),
      ),
    );
  }
}

class _DangerZone extends StatelessWidget {
  final Function(int) onDeleteBusinessData;
  final Function(int) onDeactivateAccount;
  final bool isProcessing;

  const _DangerZone({
    required this.onDeleteBusinessData,
    required this.onDeactivateAccount,
    this.isProcessing = false,
  });

  Future<bool> _confirmAction(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            backgroundColor: context.dobarColors.surface,
            title: Text(
              title,
              style: TextStyle(color: errorRed, fontWeight: FontWeight.bold),
            ),
            content: Text(
              message,
              style: TextStyle(color: context.dobarColors.labelPrimary),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(
                  l10n.cancel,
                  style: TextStyle(color: context.dobarColors.labelSecondary),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                style: TextButton.styleFrom(foregroundColor: errorRed),
                child: Text(confirmLabel),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    final dobar = context.dobarColors;
    final l10n = AppLocalizations.of(context)!;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 48, 16, 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [dobar.surface, errorRed.withValues(alpha: 0.05)],
        ),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: errorRed.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
            child: Text(
              l10n.settings_danger_zone,
              style: const TextStyle(
                color: errorRed,
                fontFamily: 'Courier',
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 2,
              ),
            ),
          ),
          _SettingItem(
            icon: LucideIcons.trash_off,
            label: isProcessing
                ? '${l10n.loading}...'
                : l10n.settings_delete_business_data,
            destructive: true,
            onTap: isProcessing
                ? null
                : () async {
                    final confirmed = await _confirmAction(
                      context,
                      title: l10n.settings_delete_business_data,
                      message: l10n.settings_delete_business_data_message,
                      confirmLabel: l10n.settings_delete_everything,
                    );
                    if (confirmed && context.mounted) {
                      final state = context.read<SessionBloc>().state;
                      if (state is SessionReady) {
                        final barId = state.session.activeBar?.barId;
                        if (barId != null) {
                          onDeleteBusinessData(barId);
                        }
                      }
                    }
                  },
          ),
          _SettingItem(
            icon: LucideIcons.triangle_alert,
            label: isProcessing
                ? '${l10n.loading}...'
                : l10n.settings_deactivate_account,
            destructive: true,
            onTap: isProcessing
                ? null
                : () async {
                    final confirmed = await _confirmAction(
                      context,
                      title: l10n.settings_deactivate_account,
                      message: l10n.settings_deactivate_account_message,
                      confirmLabel: l10n.settings_deactivate,
                    );
                    if (confirmed && context.mounted) {
                      final state = context.read<SessionBloc>().state;
                      if (state is SessionReady) {
                        final barId = state.session.activeBar?.barId;
                        if (barId != null) {
                          onDeactivateAccount(barId);
                        }
                      }
                    }
                  },
          ),
        ],
      ),
    );
  }
}
