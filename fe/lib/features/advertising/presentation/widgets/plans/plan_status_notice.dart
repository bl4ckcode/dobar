import 'package:barz/features/advertising/domain/models/business_plans.dart';
import 'package:barz/features/advertising/domain/repositories/business_plans_repository.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'plan_controls.dart';

class PlanStatusNotice extends StatelessWidget {
  final BusinessPlans plans;
  final VoidCallback? onRefresh;

  const PlanStatusNotice({
    super.key,
    required this.plans,
    required this.onRefresh,
  });

  static bool visible(BusinessPlans plans, {required bool returning}) =>
      switch (plans.lastStatus) {
        null => false,
        'pending' || 'in_mediation' => true,
        _ => returning,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final (icon, title, body) = switch (plans.lastStatus) {
      'approved' => (
        LucideIcons.circle_check,
        l10n.plans_notice_approved,
        l10n.plans_notice_approved_body,
      ),
      'rejected' || 'cancelled' => (
        LucideIcons.circle_x,
        l10n.plans_notice_rejected,
        l10n.plans_notice_rejected_body,
      ),
      'expired' => (
        LucideIcons.clock,
        l10n.plans_notice_expired,
        l10n.plans_notice_expired_body,
      ),
      'refunded' || 'charged_back' => (
        LucideIcons.undo_2,
        l10n.plans_notice_refunded,
        l10n.plans_notice_refunded_body,
      ),
      'in_mediation' => (
        LucideIcons.triangle_alert,
        l10n.plans_notice_mediation,
        l10n.plans_notice_mediation_body,
      ),
      _ => (
        LucideIcons.clock,
        l10n.plans_notice_pending,
        l10n.plans_notice_pending_body,
      ),
    };
    final refreshable =
        plans.pending != null || plans.lastStatus == 'in_mediation';
    return PlanNotice(
      icon: icon,
      title: title,
      body: body,
      action: refreshable ? l10n.plans_refresh : null,
      onAction: onRefresh,
    );
  }
}

class PlanFailureNotice extends StatelessWidget {
  final PlanFailure? failure;
  final VoidCallback onRefresh;

  const PlanFailureNotice({
    super.key,
    required this.failure,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return switch (failure) {
      null => PlanNotice(
        icon: LucideIcons.external_link,
        title: l10n.plans_notice_opened,
        body: l10n.plans_notice_opened_body,
        action: l10n.plans_refresh,
        onAction: onRefresh,
      ),
      PlanFailure.forbidden => PlanNotice(
        icon: LucideIcons.lock,
        title: l10n.plans_error_forbidden,
        body: l10n.plans_error_forbidden_body,
      ),
      PlanFailure.conflict => PlanNotice(
        icon: LucideIcons.triangle_alert,
        title: l10n.plans_error_changed,
        body: l10n.plans_error_changed_body,
        action: l10n.plans_refresh,
        onAction: onRefresh,
      ),
      _ => PlanNotice(
        icon: LucideIcons.triangle_alert,
        title: l10n.plans_error_unavailable,
        body: l10n.plans_error_unavailable_body,
        action: l10n.plans_retry,
        onAction: onRefresh,
      ),
    };
  }
}
