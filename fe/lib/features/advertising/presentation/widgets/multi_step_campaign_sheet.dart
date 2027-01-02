import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:intl/intl.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/advertising/domain/models/models.dart';
import 'package:barz/features/advertising/presentation/bloc/advertising_bloc.dart';
import 'package:barz/features/advertising/presentation/bloc/advertising_event.dart';
import 'package:barz/features/advertising/presentation/bloc/advertising_state.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'campaign_step_indicator.dart';
import 'plans/pro_badge.dart';

/// Multi-step campaign creation page.
///
/// 5-step immersive workflow inspired by Lovable design:
/// Step 1: Passo 1 de 5 - Objetivo
/// Step 2: Passo 2 de 5 - Orçamento
/// Step 3: Passo 3 de 5 - Criativo
/// Step 4: Passo 4 de 5 - Segmentação
/// Step 5: Revisar e Lançar
class MultiStepCampaignSheet extends StatefulWidget {
  const MultiStepCampaignSheet({super.key});

  static void show(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MultiBlocProvider(
          providers: [
            BlocProvider.value(value: context.read<AdvertisingBloc>()),
            BlocProvider.value(value: context.read<SessionBloc>()),
          ],
          child: const MultiStepCampaignSheet(),
        ),
        fullscreenDialog: true,
      ),
    );
  }

  @override
  State<MultiStepCampaignSheet> createState() => _MultiStepCampaignSheetState();
}

class _MultiStepCampaignSheetState extends State<MultiStepCampaignSheet>
    with SingleTickerProviderStateMixin {
  late final PageController _pageController;
  late final AnimationController _slideController;

  int _currentStep = 0;
  bool _isLaunching = false;

  /// Watches campaign-creation outcomes so the success dialog is only shown
  /// once the backend has actually answered.
  StreamSubscription<AdvertisingState>? _advertisingSubscription;

  // Step 1: Goal
  CampaignGoal _selectedGoal = CampaignGoal.footTraffic;
  final _nameController = TextEditingController();
  String _barName = '';
  bool _barNameLoaded = false;

  // Step 2: Budget — canonical source is GET /advertising/rates
  // (pricing, min daily budgets, allowed budget types, credit balances).
  // Never derive minimums/balances from client-side constants.
  final _budgetController = TextEditingController(text: '500');
  BudgetType _budgetType = BudgetType.fixed;
  DateTime _startDate = DateTime.now();
  DateTime? _endDate;
  List<PlacementDistribution> _distribution = [];

  // Step 3: Creative
  final _taglineController = TextEditingController();
  String _selectedCta = 'visit_now';
  bool _promoteHappyHour = false;

  // Step 4: Targeting
  double _radiusKm = 5.0;
  double _ageMin = 18;
  double _ageMax = 65;
  bool _peakHoursOnly = false;
  bool _budgetOptimizerEnabled = true;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _slideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _slideController.value = 1.0;
    _initBarName();
    _applySmartDistribution();
    _advertisingSubscription = context.read<AdvertisingBloc>().stream.listen(
      _onAdvertisingStateChanged,
    );
    // Rate card is the wizard's pricing source (rates, min daily budgets,
    // allowed budget types, credit balances). Fetch once per open.
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadRateCard());
  }

  void _loadRateCard() {
    final barId = _activeBarId;
    if (barId == null || !mounted) return;
    context.read<AdvertisingBloc>().add(
      AdvertisingEvent.loadRateCard(barId: barId),
    );
  }

  void _initBarName() {
    final sessionState = context.read<SessionBloc>().state;
    if (sessionState is SessionReady) {
      final bar = sessionState.session.activeBar;
      if (bar != null) {
        _barName = bar.barName;
        _barNameLoaded = true;
        _prefillName();
        return;
      }
    }
    // Fallback: try to get from the user session's active bar
    _barName = 'Meu Bar';
    _prefillName();
  }

  void _prefillName() {
    final dateStr = DateFormat('d/M').format(DateTime.now());
    final goalLabels = {
      CampaignGoal.discovery: 'Descoberta',
      CampaignGoal.footTraffic: 'Clientes',
      CampaignGoal.promotion: 'Promoção',
      CampaignGoal.fullPresence: 'Presença Total',
    };
    _nameController.text = '$_barName — ${goalLabels[_selectedGoal]} $dateStr';
  }

  void _applySmartDistribution() {
    _distribution = _selectedGoal.smartRecommendations(
      double.tryParse(_budgetController.text) ?? 500.0,
    );
    final available = _availablePlacements;
    if (_onlyIncluded && available.isNotEmpty) {
      _selectOnly(
        _distribution
                .map((d) => d.placement)
                .where(available.contains)
                .firstOrNull ??
            available.first,
      );
    }
  }

  @override
  void dispose() {
    _advertisingSubscription?.cancel();
    _pageController.dispose();
    _slideController.dispose();
    _nameController.dispose();
    _budgetController.dispose();
    _taglineController.dispose();
    super.dispose();
  }

  CampaignPlacement? get _primaryPlacement => _distribution.isEmpty
      ? null
      : _distribution
            .reduce((a, b) => b.percentage > a.percentage ? b : a)
            .placement;

  ProCampaignAllowance? get _included {
    final placement = _primaryPlacement;
    final rateCard = context.read<AdvertisingBloc>().state.rateCard;
    if (placement == null || rateCard == null || _distribution.length != 1) {
      return null;
    }
    return rateCard.includedCampaign(_campaignTypeOf(placement));
  }

  String _campaignTypeOf(CampaignPlacement placement) =>
      context
          .read<AdvertisingBloc>()
          .state
          .rateCard
          ?.placements[placement.canonicalKey]
          ?.campaignType ??
      placement.canonicalKey;

  bool get _onlyIncluded =>
      context.read<AdvertisingBloc>().state.rateCard?.onlyIncludedCampaigns ??
      false;

  List<CampaignPlacement> get _availablePlacements {
    if (!_onlyIncluded) return CampaignPlacement.values;
    final types = context
        .read<AdvertisingBloc>()
        .state
        .rateCard!
        .proAllowance!
        .campaignTypes;
    return [
      for (final placement in CampaignPlacement.values)
        if (types.contains(_campaignTypeOf(placement))) placement,
    ];
  }

  void _selectOnly(CampaignPlacement placement) {
    _distribution = [
      PlacementDistribution(
        placement: placement,
        percentage: 100,
        budget: _totalBudget,
      ),
    ];
  }

  double get _maxRadiusKm => _included?.radiusKm.toDouble() ?? 50;

  double get _totalBudget => double.tryParse(_budgetController.text) ?? 0.0;

  /// The backend ends an included campaign after its run when no date is set.
  DateTime? get _effectiveEndDate {
    if (_endDate != null) return _endDate;
    final included = _included;
    return included == null
        ? null
        : _startDate.add(Duration(days: included.runDays));
  }

  int get _campaignDays {
    final end = _effectiveEndDate;
    if (end == null) return 7;
    return end.difference(_startDate).inDays.clamp(1, 90);
  }

  EstimatedPerformance get _estimatedPerformance {
    final days = _campaignDays;
    final dailyReach = (_totalBudget * 2.4).round().clamp(100, 50000);
    return EstimatedPerformance(
      dailyReach: dailyReach,
      estimatedClicks: (dailyReach * 0.07).round(),
      estimatedImpressions: dailyReach * days,
    );
  }

  void _goToStep(int step) {
    if (step < 0 || step > 4) return;
    if (step > _currentStep && !_validateCurrentStep()) return;

    setState(() => _currentStep = step);
    _pageController.animateToPage(
      step,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  bool _validateCurrentStep() {
    switch (_currentStep) {
      case 0:
        return _nameController.text.trim().length >= 3;
      case 1:
        final total = _distribution.fold<double>(
          0.0,
          (sum, d) => sum + d.percentage,
        );
        if (!((total - 100).abs() < 0.01)) return false;
        final included = _included;
        if (included != null) {
          return _endDate == null ||
              _endDate!.difference(_startDate) <=
                  Duration(days: included.runDays);
        }
        if (_budgetType == BudgetType.credits) {
          return _validateCreditBudgets();
        }
        // Cash: enforce the rate card's minimum daily budget per placement
        // so the backend does not reject the launch with a 400.
        // backend: daily = placement.budget / max(days,1); reject if
        // daily < min_daily_budget. Unknown placements (no rate card entry)
        // fall back to the static metadata floor.
        if (_totalBudget <= 0) return false;
        final rateCard = context.read<AdvertisingBloc>().state.rateCard;
        final days = _campaignDays.clamp(1, 90);
        for (final d in _distribution) {
          final minTotal =
              rateCard?.minTotalBudget(d.placement.canonicalKey, days) ??
              (d.placement.minDailyBudget * days);
          if (minTotal > 0 && d.budget < minTotal) return false;
        }
        return true;
      case 2:
        return _taglineController.text.length <= 60;
      case 3:
        return true;
      case 4:
        return true;
      default:
        return true;
    }
  }

  /// Credit campaigns skip the cash minimum check; instead the requested
  /// amount per placement must fit the bar's remaining `credits_available`
  /// bucket (hours / clicks / impressions — not currency).
  bool _validateCreditBudgets() {
    final rateCard = context.read<AdvertisingBloc>().state.rateCard;
    if (rateCard == null) return false;
    if (_totalBudget <= 0) return false;
    for (final d in _distribution) {
      final key = d.placement.canonicalKey;
      final card = rateCard.placements[key];
      // Push is never credit-backed.
      if (card == null || !card.creditBacked) return false;
      if (d.budget > rateCard.spendableCredits(key)) return false;
    }
    return true;
  }

  /// First placement that violates the cash minimum, for inline messaging.
  /// Null when everything passes (or when credits mode handles validation).
  String? _minBudgetViolation() {
    if (_budgetType == BudgetType.credits) return null;
    final rateCard = context.read<AdvertisingBloc>().state.rateCard;
    final days = _campaignDays.clamp(1, 90);
    for (final d in _distribution) {
      final minTotal =
          rateCard?.minTotalBudget(d.placement.canonicalKey, days) ??
          (d.placement.minDailyBudget * days);
      if (minTotal > 0 && d.budget < minTotal) {
        return '${d.placement.label} exige mínimo de R\$ ${minTotal.toStringAsFixed(2)} '
            'para $days dia(s) (atual: R\$ ${d.budget.toStringAsFixed(2)}).';
      }
    }
    return null;
  }

  /// Budget types the wizard may offer for the current placement mix,
  /// derived from the rate card. `credits` is only offered when every
  /// selected placement is credit-backed AND has balance > 0.
  List<BudgetType> _availableBudgetTypes() {
    final rateCard = context.read<AdvertisingBloc>().state.rateCard;
    if (rateCard == null || _distribution.isEmpty) {
      return const [BudgetType.fixed];
    }
    var creditsOk = true;
    final cash = <String>{};
    for (final d in _distribution) {
      final key = d.placement.canonicalKey;
      final usable = rateCard.usableBudgetTypes(key).toSet();
      cash.addAll(usable.where((t) => t != 'credits'));
      if (!usable.contains('credits')) creditsOk = false;
    }
    final out = <BudgetType>[];
    if (creditsOk) out.add(BudgetType.credits);
    for (final t in cash) {
      final bt = _budgetTypeFromWire(t);
      if (bt != null && !out.contains(bt)) out.add(bt);
    }
    if (!out.contains(BudgetType.fixed)) out.add(BudgetType.fixed);
    // Keep the current selection valid when the mix changes.
    if (!out.contains(_budgetType)) {
      // Defer setState-safe assignment: caller rebuilds anyway.
      _budgetType = out.first;
    }
    return out;
  }

  static BudgetType? _budgetTypeFromWire(String wire) {
    return switch (wire) {
      'credits' => BudgetType.credits,
      'fixed' => BudgetType.fixed,
      'cpc' => BudgetType.cpc,
      'cpm' => BudgetType.cpm,
      'cph' || 'hourly' => BudgetType.hourly,
      _ => null,
    };
  }

  static String _budgetTypeLabel(BudgetType t) {
    return switch (t) {
      BudgetType.credits => 'Créditos',
      BudgetType.fixed => 'Saldo (R\$)',
      BudgetType.cpc => 'CPC',
      BudgetType.cpm => 'CPM',
      BudgetType.hourly => 'Por hora',
    };
  }

  void _showCloseConfirmation() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: barzDarkCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFF2C2C2C)),
        ),
        title: const Text(
          'Descartar campanha?',
          style: TextStyle(color: Colors.white),
        ),
        content: const Text(
          'Tem certeza que deseja descartar esta campanha? As alterações não serão salvas.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text(
              'Cancelar',
              style: TextStyle(color: Colors.white70),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              Navigator.of(context).pop();
            },
            style: TextButton.styleFrom(foregroundColor: errorRed),
            child: const Text('Descartar'),
          ),
        ],
      ),
    );
  }

  Future<void> _selectDate(bool isStart) async {
    final now = DateTime.now();
    final included = _included;
    final lastDate = !isStart && included != null
        ? _startDate.add(Duration(days: included.runDays))
        : now.add(const Duration(days: 90));
    final suggested = isStart
        ? _startDate
        : (_endDate ?? _startDate.add(const Duration(days: 7)));
    final picked = await showDatePicker(
      context: context,
      initialDate: suggested.isAfter(lastDate) ? lastDate : suggested,
      firstDate: isStart ? now : _startDate,
      lastDate: lastDate,
      builder: (ctx, child) => Theme(
        data: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(
            primary: barzGold,
            onPrimary: Colors.black,
            surface: barzDarkLight,
            onSurface: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) {
      setState(() {
        if (isStart) {
          _startDate = picked;
          if (_endDate != null &&
              (_endDate!.isBefore(_startDate) ||
                  (included != null &&
                      _endDate!.difference(_startDate).inDays >
                          included.runDays))) {
            _endDate = null;
          }
        } else {
          _endDate = picked;
        }
      });
    }
  }

  void _onDistributionChanged(int index, double percentage) {
    setState(() {
      percentage = percentage.clamp(0.0, 100.0);
      _distribution[index] = PlacementDistribution(
        placement: _distribution[index].placement,
        percentage: percentage,
        budget: _totalBudget * percentage / 100,
      );
    });
  }

  /// Whether `push_notification` must stay locked: the rate card tier is
  /// neither `master` nor `vip` (push is tier-gated and never credit-backed).
  bool get _isPushGated {
    final rateCard = context.read<AdvertisingBloc>().state.rateCard;
    final tier = rateCard?.tier.toLowerCase();
    return tier != 'master' && tier != 'vip';
  }

  void _showPushUpsell() {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text(
            'Push notifications exigem plano Master ou VIP. Veja os planos para desbloquear.',
          ),
        ),
      );
  }

  void _togglePlacement(CampaignPlacement placement, int index) {
    if (_onlyIncluded) {
      setState(() => _selectOnly(placement));
      return;
    }
    // `push_notification` is tier-gated (master/vip only) and never
    // credit-backed — redirect regular bars to the plans upsell.
    if (placement == CampaignPlacement.pushNotification &&
        index < 0 &&
        _isPushGated) {
      _showPushUpsell();
      return;
    }
    setState(() {
      if (index >= 0 && _distribution.length > index) {
        final list = [..._distribution];
        list.removeAt(index);
        _distribution = list;
      } else if (!_distribution.any((d) => d.placement == placement)) {
        final evenShare = 100.0 / (_distribution.length + 1);
        _distribution = _distribution
            .map(
              (d) => PlacementDistribution(
                placement: d.placement,
                percentage: evenShare,
                budget: _totalBudget * evenShare / 100,
              ),
            )
            .toList();
        _distribution.add(
          PlacementDistribution(
            placement: placement,
            percentage: evenShare,
            budget: _totalBudget * evenShare / 100,
          ),
        );
      }
    });
  }

  /// Dispatches a real `POST /advertising/campaigns` request.
  ///
  /// The celebration dialog is only shown once the backend has answered —
  /// see [_onAdvertisingStateChanged].
  void _launchCampaign() {
    if (!_validateCurrentStep()) return;

    final barId = _activeBarId;
    if (barId == null) {
      _showLaunchError(
        'Selecione um estabelecimento antes de lançar a campanha.',
      );
      return;
    }

    setState(() => _isLaunching = true);
    context.read<AdvertisingBloc>().add(
      AdvertisingEvent.createCampaign(request: _buildCampaignRequest(barId)),
    );
  }

  int? get _activeBarId {
    final sessionState = context.read<SessionBloc>().state;
    if (sessionState is SessionReady) {
      return sessionState.session.activeBar?.barId;
    }
    return null;
  }

  /// Resolves the in-flight create-campaign request. The bloc chains
  /// create → publish, so by the time `isLoadingCampaign` flips false the
  /// selected campaign already carries its post-publish status.
  void _onAdvertisingStateChanged(AdvertisingState state) {
    if (mounted &&
        !_isLaunching &&
        _onlyIncluded &&
        (_distribution.length != 1 ||
            !_availablePlacements.contains(_distribution.first.placement))) {
      setState(_applySmartDistribution);
    }
    if (!mounted || !_isLaunching || state.isLoadingCampaign) return;

    setState(() => _isLaunching = false);

    final error = state.error;
    if (error != null) {
      _showLaunchError(error);
      return;
    }

    _showLaunchSuccess(state.selectedCampaign?.status);
  }

  void _showLaunchError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), backgroundColor: errorRed),
      );
  }

  /// Maps the wizard state onto the backend create-campaign contract.
  ///
  /// The API accepts a single `campaign_type`, so the placement carrying the
  /// largest share of the budget drives it while the full split travels
  /// alongside it in `placement_distribution`.
  CreateCampaignRequest _buildCampaignRequest(int barId) {
    final placements = _distribution.isNotEmpty
        ? _distribution
        : _selectedGoal.smartRecommendations(_totalBudget);
    final primary = placements.reduce(
      (a, b) => b.percentage > a.percentage ? b : a,
    );
    final name = _nameController.text.trim();
    final tagline = _taglineController.text.trim();
    final included = _included;

    return CreateCampaignRequest(
      barId: barId,
      name: name,
      campaignType: _campaignTypeFor(primary.placement),
      budgetType: included == null ? _budgetType : BudgetType.fixed,
      budgetAmount: included == null ? _totalBudget : 1,
      startDate: _startDate,
      endDate: _endDate,
      targeting: CampaignTargeting(
        radiusKm: _radiusKm.clamp(1, _maxRadiusKm).toDouble(),
        ageMin: _ageMin.round(),
        ageMax: _ageMax.round(),
        peakHoursOnly: _peakHoursOnly,
        budgetOptimizerEnabled: _budgetOptimizerEnabled,
      ),
      creative: CampaignCreative(
        title: name,
        tagline: tagline.isEmpty ? null : tagline,
        cta: _selectedCta,
        promoteHappyHour: _promoteHappyHour,
      ),
      placementDistribution: {
        for (final distribution in placements)
          _placementWireName(distribution.placement): distribution.percentage,
      },
    );
  }

  static CampaignType _campaignTypeFor(CampaignPlacement placement) {
    return switch (placement) {
      CampaignPlacement.featured => CampaignType.featured,
      CampaignPlacement.search => CampaignType.search,
      CampaignPlacement.mapPin => CampaignType.map,
      CampaignPlacement.promo => CampaignType.promoBoost,
      CampaignPlacement.banner => CampaignType.banner,
      CampaignPlacement.pushNotification => CampaignType.pushNotification,
    };
  }

  /// Backend wire name for a placement (`/advertising/campaigns`).
  ///
  /// Delegates to [CampaignPlacementMeta.canonicalKey] so aliases stay in
  /// one place (`map_pin`, `promo_boost`, `push_notification`).
  static String _placementWireName(CampaignPlacement placement) =>
      placement.canonicalKey;

  /// One-line rate label for a placement row: prefers the live rate card
  /// (`rate + rate_unit`, `rate_max` as "up to" for search, response
  /// currency) and falls back to the static metadata when offline.
  String _rateLineFor(
    BuildContext context,
    CampaignPlacement placement,
    PlacementDistribution? dist,
  ) {
    final rateCard = context.watch<AdvertisingBloc>().state.rateCard;
    final daily = dist == null ? 0.0 : dist.budget / _campaignDays.clamp(1, 90);
    final card = rateCard?.placements[placement.canonicalKey];
    if (card == null || card.rate <= 0) {
      return 'R\$ ${daily.toStringAsFixed(2)}/dia · ${placement.pricingModel}';
    }
    final currency = rateCard?.currency ?? 'BRL';
    final symbol = currency == 'BRL' ? r'R$' : '$currency ';
    var rateLabel = '$symbol${card.rate.toStringAsFixed(2)} ${card.rateUnit}';
    if ((card.rateMax ?? 0) > card.rate) {
      rateLabel += ' (até $symbol${card.rateMax!.toStringAsFixed(2)})';
    }
    final minLabel = 'mín $symbol${card.minDailyBudget.toStringAsFixed(2)}/dia';
    return 'R\$ ${daily.toStringAsFixed(2)}/dia · $rateLabel · $minLabel';
  }

  void _showLaunchSuccess([CampaignStatus? status]) {
    final ep = _estimatedPerformance;
    final included = _included;
    final title = switch (status) {
      CampaignStatus.active => 'Campanha no ar!',
      CampaignStatus.scheduled => 'Campanha agendada!',
      CampaignStatus.pending => 'Campanha agendada!',
      _ => 'Campanha Lançada!',
    };
    showDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.transparent,
      builder: (ctx) => _LaunchSuccessDialog(
        name: _nameController.text,
        title: title,
        budget: included == null ? _totalBudget : null,
        days: _campaignDays,
        estimatedPerformance: ep,
        onViewCampaign: () {
          Navigator.of(ctx).pop();
          Navigator.of(context).pop();
        },
        onCreateAnother: () {
          Navigator.of(ctx).pop();
          setState(() {
            _currentStep = 0;
            _selectedGoal = CampaignGoal.footTraffic;
            _budgetController.text = '500';
            _loadRateCard();
            _applySmartDistribution();
            _taglineController.clear();
            _prefillName();
          });
          _pageController.jumpToPage(0);
        },
        onClose: () {
          Navigator.of(ctx).pop();
          Navigator.of(context).pop();
        },
      ),
    );
  }

  /// There is no draft endpoint in the backend contract yet, so a draft is kept
  /// in the open wizard rather than persisted — we deliberately do not close it,
  /// otherwise the user's work would be lost. Server-side drafts are tracked in
  /// `docs/FE_BE_COMMUNICATION.md`.
  void _saveDraft() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Rascunho mantido nesta tela. Salvar no servidor ainda não está disponível.',
        ),
        backgroundColor: pixGreen,
      ),
    );
  }

  String get _stepHeaderTitle {
    return 'Passo ${_currentStep + 1} de 5 - $_stepShortLabel';
  }

  String get _stepShortLabel {
    return switch (_currentStep) {
      0 => 'Objetivo',
      1 => 'Orçamento',
      2 => 'Criativo',
      3 => 'Segmentação',
      4 => 'Revisão',
      _ => '',
    };
  }

  String get _continueLabel =>
      _currentStep == 4 ? 'Lançar Campanha' : 'Continuar';

  // Color palette for placement distribution - matches Lovable color scheme
  static const Color _placementGold = Color(0xFFFFDE59);
  static const Color _placementOrange = Color(0xFFFFB347);
  static const Color _placementRed = Color(0xFFFF6B6B);
  static const Color _placementGreen = Color(0xFF4ECDC4);
  static const Color _placementPurple = Color(0xFF9B59B6);

  Color _placementColor(CampaignPlacement p) {
    return switch (p) {
      CampaignPlacement.featured => _placementGold,
      CampaignPlacement.search => _placementOrange,
      CampaignPlacement.mapPin => _placementRed,
      CampaignPlacement.promo => _placementGreen,
      CampaignPlacement.banner => _placementPurple,
      CampaignPlacement.pushNotification => _placementOrange,
    };
  }

  @override
  Widget build(BuildContext context) {
    final dobar = context.dobarColors;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0A0A),
        automaticallyImplyLeading: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Nova Campanha',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                letterSpacing: 0.8,
                color: dobarColors.labelSecondary,
              ),
            ),
            Text(
              _stepHeaderTitle,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.white,
                fontFamily: 'Space Grotesk',
              ),
            ),
          ],
        ),
        leading: IconButton(
          icon: const Icon(LucideIcons.chevron_left, color: Colors.white),
          onPressed: _currentStep > 0
              ? () => _goToStep(_currentStep - 1)
              : _showCloseConfirmation,
        ),
        actions: [
          IconButton(
            icon: const Icon(LucideIcons.x, color: Colors.white70),
            onPressed: _showCloseConfirmation,
          ),
        ],
      ),
      body: Column(
        children: [
          CampaignStepIndicator(
            currentStep: _currentStep,
            onStepTapped: (step) {
              if (step < _currentStep) {
                setState(() => _currentStep = step);
                _pageController.animateToPage(
                  step,
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                );
              } else if (step > _currentStep && _validateCurrentStep()) {
                setState(() => _currentStep = step);
                _pageController.animateToPage(
                  step,
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                );
              }
            },
          ),

          const Divider(color: Color(0xFF2C2C2C), height: 1),

          Expanded(
            child: PageView(
              controller: _pageController,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                _buildStep1Goal(),
                _buildStep2Budget(),
                _buildStep3Creative(),
                _buildStep4Targeting(),
                _buildStep5Review(),
              ],
            ),
          ),

          _buildFooter(dobar),
        ],
      ),
    );
  }

  // STEP 1: CAMPAIGN GOAL & NAME - "Passo 1 de 5 - Objetivo"
  Widget _buildStep1Goal() {
    final goals = [
      _GoalCardData(
        goal: CampaignGoal.discovery,
        icon: LucideIcons.compass,
        title: 'Ser Descoberto',
        subtitle: 'Sou novo e quero que as pessoas conheçam meu bar',
      ),
      _GoalCardData(
        goal: CampaignGoal.footTraffic,
        icon: LucideIcons.users,
        title: 'Atrair Mais Clientes',
        subtitle: 'Quero aumentar o fluxo de clientes no meu bar',
      ),
      _GoalCardData(
        goal: CampaignGoal.promotion,
        icon: LucideIcons.tag,
        title: 'Promover Oferta Especial',
        subtitle: 'Estou com happy hour ou promoção especial',
      ),
      _GoalCardData(
        goal: CampaignGoal.fullPresence,
        icon: LucideIcons.sparkles,
        title: 'Presença Total',
        subtitle: 'Quero aparecer em todos os lugares!',
      ),
    ];

    return ResponsiveCenterContainer(
      maxWidthPercentage: 0.5,
      minWidth: 320,
      maxWidth: 720,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Goal selection grid - matching Lovable 2-column card layout
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: goals.map((g) {
                final isSelected = _selectedGoal == g.goal;
                return GestureDetector(
                  onTap: () {
                    setState(() {
                      _selectedGoal = g.goal;
                      _prefillName();
                      _applySmartDistribution();
                    });
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 312,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? barzGold.withValues(alpha: 0.08)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isSelected ? barzGold : const Color(0xFF2C2C2C),
                        width: isSelected ? 1.5 : 1,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: barzGold.withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            g.icon,
                            size: 24,
                            color: isSelected ? barzGold : Colors.white70,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                g.title,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: isSelected ? barzGold : Colors.white,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                g.subtitle,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFFB0B0B0),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),

            const SizedBox(height: 28),

            // Campaign name field
            Text(
              'Nome da Campanha',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
                color: dobarColors.labelSecondary,
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _nameController,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
              decoration: InputDecoration(
                hintText: _barNameLoaded
                    ? 'Ex: $_barName — Promoção 1/1'
                    : 'Ex: Meu Bar — Promoção 1/1',
                hintStyle: TextStyle(
                  color: dobarColors.labelSecondary.withValues(alpha: 0.5),
                ),
                filled: true,
                fillColor: const Color(0xFF121212),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: barzGold, width: 1.5),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
              ),
            ),
            const SizedBox(height: 80),
          ],
        ),
      ),
    );
  }

  DobarColors get dobarColors => context.dobarColors;

  // STEP 2: BUDGET & DISTRIBUTION - "Passo 2 de 5 - Orçamento"
  Widget _buildStep2Budget() {
    final totalPct = _distribution.fold<double>(
      0.0,
      (sum, d) => sum + d.percentage,
    );
    final isValid = (totalPct - 100).abs() < 0.01;
    final budgetOptions = _availableBudgetTypes();
    final included = _included;
    final minViolation = included == null ? _minBudgetViolation() : null;
    final isCredits = _budgetType == BudgetType.credits;
    final rateCard = context.watch<AdvertisingBloc>().state.rateCard;
    final isLoadingRates = context
        .watch<AdvertisingBloc>()
        .state
        .isLoadingRateCard;

    return ResponsiveCenterContainer(
      maxWidthPercentage: 0.5,
      minWidth: 320,
      maxWidth: 720,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (included != null) ...[
              _IncludedCampaignNotice(allowance: included),
              const SizedBox(height: 16),
            ] else ...[
              // Budget input - matching Lovable
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: const Color(0xFF121212),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFF2C2C2C)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Orçamento Total',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.8,
                        color: dobarColors.labelSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _budgetController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                          RegExp(r'^\d+\.?\d{0,2}'),
                        ),
                      ],
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'Space Grotesk',
                      ),
                      decoration: InputDecoration(
                        prefixText: 'R\$ ',
                        prefixStyle: const TextStyle(
                          color: barzGold,
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'Space Grotesk',
                        ),
                        hintText: '500',
                        hintStyle: TextStyle(
                          color: dobarColors.labelSecondary.withValues(
                            alpha: 0.5,
                          ),
                        ),
                        filled: true,
                        fillColor: const Color(0xFF0A0A0A),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(
                            color: barzGold,
                            width: 1.5,
                          ),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 18,
                        ),
                      ),
                      onChanged: (_) {
                        setState(() {
                          _distribution = _distribution.map((d) {
                            return PlacementDistribution(
                              placement: d.placement,
                              percentage: d.percentage,
                              budget: _totalBudget * d.percentage / 100,
                            );
                          }).toList();
                        });
                      },
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'orçamento total da campanha',
                      style: TextStyle(
                        fontSize: 11,
                        color: dobarColors.labelSecondary.withValues(
                          alpha: 0.7,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),
              Text(
                'Forma de pagamento',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8,
                  color: dobarColors.labelSecondary,
                ),
              ),
              const SizedBox(height: 8),
              if (isLoadingRates && rateCard == null)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF121212),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF2C2C2C)),
                  ),
                  child: const Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: barzGold,
                        ),
                      ),
                      SizedBox(width: 12),
                      Text(
                        'Carregando tabela de preços…',
                        style: TextStyle(fontSize: 12, color: Colors.white70),
                      ),
                    ],
                  ),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: budgetOptions.map((t) {
                    final selected = _budgetType == t;
                    return GestureDetector(
                      onTap: () => setState(() => _budgetType = t),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: selected
                                ? barzGold
                                : const Color(0xFF2C2C2C),
                            width: selected ? 1.5 : 1,
                          ),
                          color: selected
                              ? barzGold.withValues(alpha: 0.1)
                              : Colors.transparent,
                        ),
                        child: Text(
                          _budgetTypeLabel(t),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: selected
                                ? barzGold
                                : dobarColors.labelSecondary,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              if (minViolation != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: errorRed.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: errorRed.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        LucideIcons.triangle_alert,
                        size: 16,
                        color: errorRed,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          minViolation,
                          style: const TextStyle(fontSize: 11, color: errorRed),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 16),
            ],

            // Date range - matching Lovable style
            Row(
              children: [
                Expanded(
                  child: _buildDateField(
                    label: 'Início',
                    date: _startDate,
                    onTap: () => _selectDate(true),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildDateField(
                    label: 'Término',
                    date: _effectiveEndDate,
                    placeholder: 'Sem data fim',
                    onTap: () => _selectDate(false),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 20),

            // Credit balances — `credits_available` is the bar's real
            // balance; `credits_by_tier` is plan marketing data (upsell copy).
            if (included == null && isCredits && rateCard != null)
              Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: barzGold.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: barzGold.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(LucideIcons.wallet, size: 14, color: barzGold),
                        SizedBox(width: 6),
                        Text(
                          'Seus créditos disponíveis',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ..._distribution.map((d) {
                      final key = d.placement.canonicalKey;
                      final card = rateCard.placements[key];
                      final balance = rateCard.spendableCredits(key);
                      final unit = card?.creditUnit ?? '';
                      final short = d.budget > balance;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                d.placement.label,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.white70,
                                ),
                              ),
                            ),
                            Text(
                              '$balance $unit',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: short ? errorRed : pixGreen,
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ),

            if (!_onlyIncluded)
              // Smart distribution button - matching Lovable
              Center(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: const Color(0xFF121212),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF2C2C2C)),
                  ),
                  child: MaterialButton(
                    onPressed: () {
                      setState(() {
                        _applySmartDistribution();
                      });
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Distribuição inteligente aplicada!'),
                          backgroundColor: barzGold,
                          duration: Duration(seconds: 1),
                        ),
                      );
                    },
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 14,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: barzGold.withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            LucideIcons.wand_sparkles,
                            size: 16,
                            color: barzGold,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Text(
                          'Distribuição Inteligente',
                          style: TextStyle(
                            color: barzGold,
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            const SizedBox(height: 24),

            Text(
              'Distribuição por Canal',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: dobarColors.labelPrimary,
              ),
            ),
            const SizedBox(height: 12),

            // Placement channels with colored icons
            ..._availablePlacements.asMap().entries.map((entry) {
              final placement = entry.value;
              final index = _distribution.indexWhere(
                (d) => d.placement == placement,
              );
              final isEnabled = index >= 0;
              final dist = isEnabled ? _distribution[index] : null;
              final pct = dist?.percentage ?? 0.0;
              final color = _placementColor(placement);

              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF121212),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isEnabled
                        ? color.withValues(alpha: 0.3)
                        : const Color(0xFF2C2C2C),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            _placementIcon(placement),
                            size: 18,
                            color: color,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                placement.label,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                              Text(
                                placement.description,
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Color(0xFFB0B0B0),
                                ),
                              ),
                            ],
                          ),
                        ),
                        GestureDetector(
                          onTap: () => _togglePlacement(placement, index),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: 44,
                            height: 24,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              color: isEnabled
                                  ? color
                                  : const Color(0xFF2C2C2C),
                            ),
                            child: AnimatedAlign(
                              duration: const Duration(milliseconds: 200),
                              alignment: isEnabled
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              child: Container(
                                margin: const EdgeInsets.all(2),
                                width: 20,
                                height: 20,
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (isEnabled && included == null) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          GestureDetector(
                            onTap: () => _onDistributionChanged(index, pct - 5),
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: const Color(0xFF2C2C2C),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                LucideIcons.minus,
                                size: 14,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                activeTrackColor: color,
                                inactiveTrackColor: const Color(0xFF2C2C2C),
                                thumbColor: color,
                                overlayColor: color.withValues(alpha: 0.2),
                                trackHeight: 4,
                              ),
                              child: Slider(
                                value: pct,
                                min: 0,
                                max: 100,
                                divisions: 20,
                                onChanged: (v) =>
                                    _onDistributionChanged(index, v),
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: () => _onDistributionChanged(index, pct + 5),
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: const Color(0xFF2C2C2C),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                LucideIcons.plus,
                                size: 14,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 44,
                            child: Text(
                              '${pct.round()}%',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                                fontFamily: 'Space Grotesk',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'R\$ ${dist!.budget.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: color,
                            ),
                          ),
                          Text(
                            '~${(pct * 50).round()} impressões/dia',
                            style: const TextStyle(
                              fontSize: 11,
                              color: pixGreen,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        _rateLineFor(context, placement, dist),
                        style: const TextStyle(
                          fontSize: 10,
                          color: Color(0xFFB0B0B0),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }),

            // Distribution bar with colored segments
            if (_distribution.isNotEmpty && included == null) ...[
              const SizedBox(height: 8),
              Container(
                height: 40,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: const Color(0xFF0A0A0A),
                ),
                clipBehavior: Clip.antiAlias,
                child: Row(
                  children: _distribution.map((d) {
                    return Expanded(
                      flex: d.percentage.round().clamp(1, 100),
                      child: Container(
                        color: _placementColor(d.placement),
                        child: Center(
                          child: Text(
                            '${d.percentage.round()}%',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.black,
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],

            if (!isValid) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: errorRed.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: errorRed.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      LucideIcons.triangle_alert,
                      size: 16,
                      color: errorRed,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Distribuição inválida: ${(100 - totalPct).toStringAsFixed(0)}% restante. Ajuste os valores para totalizar 100%.',
                        style: const TextStyle(fontSize: 11, color: errorRed),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        final even = 100.0 / _distribution.length;
                        setState(() {
                          _distribution = _distribution.map((d) {
                            return PlacementDistribution(
                              placement: d.placement,
                              percentage: even,
                              budget: _totalBudget * even / 100,
                            );
                          }).toList();
                        });
                      },
                      child: const Text(
                        'Ajustar',
                        style: TextStyle(color: barzGold, fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 100),
          ],
        ),
      ),
    );
  }

  // STEP 3: CREATIVE & DETAILS - "Passo 3 de 5 - Criativo"
  Widget _buildStep3Creative() {
    final hasBanner = _distribution.any(
      (d) => d.placement == CampaignPlacement.banner,
    );

    return ResponsiveCenterContainer(
      maxWidthPercentage: 0.5,
      minWidth: 320,
      maxWidth: 720,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Banner card - matching Lovable design
            if (hasBanner) ...[
              Text(
                'Imagem do Banner',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8,
                  color: dobarColors.labelSecondary,
                ),
              ),
              const SizedBox(height: 8),
              GestureDetector(
                onTap: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Upload de imagem (simulado)'),
                      backgroundColor: barzGold,
                    ),
                  );
                },
                child: Container(
                  width: double.infinity,
                  height: 200,
                  decoration: BoxDecoration(
                    color: const Color(0xFF121212),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: const Color(0xFF2C2C2C),
                      width: 1,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: barzGold.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          LucideIcons.image,
                          size: 28,
                          color: barzGold.withValues(alpha: 0.6),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Adicionar imagem do banner',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFFB0B0B0),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Recomendado: 1200x628px',
                        style: TextStyle(
                          fontSize: 11,
                          color: dobarColors.labelSecondary.withValues(
                            alpha: 0.6,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],

            // Tagline
            Text(
              'Chamada / Call-to-Action',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
                color: dobarColors.labelSecondary,
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _taglineController,
              maxLength: 60,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Crie uma chamada irresistível',
                hintStyle: TextStyle(
                  color: dobarColors.labelSecondary.withValues(alpha: 0.5),
                ),
                filled: true,
                fillColor: const Color(0xFF121212),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: barzGold, width: 1.5),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                counterStyle: TextStyle(
                  color: _taglineController.text.length > 55
                      ? errorRed
                      : barzGold,
                  fontSize: 11,
                ),
              ),
            ),

            const SizedBox(height: 16),

            // CTA options
            Text(
              'Botão de Ação',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
                color: dobarColors.labelSecondary,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: CtaOption.options.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final cta = CtaOption.options[index];
                  final isSelected = _selectedCta == cta.value;
                  return GestureDetector(
                    onTap: () => setState(() => _selectedCta = cta.value),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isSelected
                              ? barzGold
                              : const Color(0xFF2C2C2C),
                          width: isSelected ? 1.5 : 1,
                        ),
                        color: isSelected
                            ? barzGold.withValues(alpha: 0.1)
                            : Colors.transparent,
                      ),
                      child: Center(
                        child: Text(
                          cta.label,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: isSelected
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: isSelected
                                ? barzGold
                                : dobarColors.labelSecondary,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

            const SizedBox(height: 24),

            // Preview card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF121212),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF2C2C2C)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(LucideIcons.eye, size: 14, color: barzGold),
                      const SizedBox(width: 6),
                      Text(
                        'Pré-visualização',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: dobarColors.labelSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFFFFDF73),
                                    Color(0xFFFFC000),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(
                                LucideIcons.beer,
                                size: 20,
                                color: Colors.black,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _barName.isEmpty ? 'Meu Bar' : _barName,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                ),
                                Text(
                                  'Patrocinado',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: dobarColors.labelSecondary
                                        .withValues(alpha: 0.6),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _taglineController.text.isEmpty
                              ? 'Sua chamada aparecerá aqui'
                              : _taglineController.text,
                          style: TextStyle(
                            fontSize: 13,
                            color: dobarColors.labelSecondary,
                            fontStyle: _taglineController.text.isEmpty
                                ? FontStyle.italic
                                : FontStyle.normal,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFFFFDF73), Color(0xFFFFC000)],
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              CtaOption.options
                                  .firstWhere((o) => o.value == _selectedCta)
                                  .label,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Colors.black,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 24),

            // Happy hour toggle
            GestureDetector(
              onTap: () =>
                  setState(() => _promoteHappyHour = !_promoteHappyHour),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF121212),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _promoteHappyHour
                        ? barzGold.withValues(alpha: 0.3)
                        : const Color(0xFF2C2C2C),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      LucideIcons.clock,
                      size: 18,
                      color: _promoteHappyHour
                          ? barzGold
                          : dobarColors.labelSecondary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Promover Happy Hour',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            'Destaque seu happy hour nos resultados',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFFB0B0B0),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      _promoteHappyHour
                          ? LucideIcons.circle_check
                          : LucideIcons.circle,
                      size: 22,
                      color: _promoteHappyHour
                          ? pixGreen
                          : dobarColors.labelSecondary,
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 100),
          ],
        ),
      ),
    );
  }

  // STEP 4: TARGETING - "Passo 4 de 5 - Segmentação"
  Widget _buildStep4Targeting() {
    return ResponsiveCenterContainer(
      maxWidthPercentage: 0.5,
      minWidth: 320,
      maxWidth: 720,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(LucideIcons.map_pin, size: 16, color: barzGold),
                const SizedBox(width: 8),
                Text(
                  'Alcance geográfico',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: dobarColors.labelPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF121212),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF2C2C2C)),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Raio de alcance',
                        style: TextStyle(fontSize: 13, color: Colors.white),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: barzGold.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${_radiusKm.clamp(1, _maxRadiusKm).round()} km',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: barzGold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: barzGold,
                      inactiveTrackColor: const Color(0xFF2C2C2C),
                      thumbColor: barzGold,
                      overlayColor: barzGold.withValues(alpha: 0.2),
                      trackHeight: 4,
                    ),
                    child: Slider(
                      value: _radiusKm.clamp(1, _maxRadiusKm).toDouble(),
                      min: 1,
                      max: _maxRadiusKm,
                      divisions: _maxRadiusKm.round() - 1,
                      label: '${_radiusKm.clamp(1, _maxRadiusKm).round()} km',
                      onChanged: (v) => setState(() => _radiusKm = v),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        '1 km',
                        style: TextStyle(fontSize: 10, color: Colors.white38),
                      ),
                      Text(
                        '${_maxRadiusKm.round()} km',
                        style: const TextStyle(
                          fontSize: 10,
                          color: Colors.white38,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 24),

            Row(
              children: [
                const Icon(LucideIcons.users, size: 16, color: barzGold),
                const SizedBox(width: 8),
                Text(
                  'Faixa etária',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: dobarColors.labelPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF121212),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF2C2C2C)),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${_ageMin.round()} — ${_ageMax.round()} anos',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  RangeSlider(
                    values: RangeValues(_ageMin, _ageMax),
                    min: 18,
                    max: 65,
                    divisions: 47,
                    activeColor: barzGold,
                    inactiveColor: const Color(0xFF2C2C2C),
                    labels: RangeLabels(
                      '${_ageMin.round()}',
                      '${_ageMax.round()}',
                    ),
                    onChanged: (values) => setState(() {
                      _ageMin = values.start;
                      _ageMax = values.end;
                    }),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        '18',
                        style: TextStyle(fontSize: 10, color: Colors.white38),
                      ),
                      const Text(
                        '65+',
                        style: TextStyle(fontSize: 10, color: Colors.white38),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 24),

            _buildToggleOption(
              icon: LucideIcons.clock,
              title: 'Apenas em horários de pico',
              subtitle:
                  'Exibir campanha apenas em horários de maior movimento (sextas e sábados à noite, happy hour)',
              value: _peakHoursOnly,
              onChanged: (v) => setState(() => _peakHoursOnly = v),
            ),
            if (_peakHoursOnly) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF121212),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _DaySchedule(day: 'Sex', hours: '18h-02h'),
                    _DaySchedule(day: 'Sáb', hours: '18h-03h'),
                    _DaySchedule(day: 'Dom', hours: '16h-22h'),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 24),

            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF121212),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _budgetOptimizerEnabled
                      ? barzGold.withValues(alpha: 0.3)
                      : const Color(0xFF2C2C2C),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: barzGold.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          LucideIcons.zap,
                          size: 16,
                          color: barzGold,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Otimizador de Orçamento',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              'Nosso sistema ajusta automaticamente os lances para maximizar resultados',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFFB0B0B0),
                              ),
                            ),
                          ],
                        ),
                      ),
                      GestureDetector(
                        onTap: () => setState(
                          () => _budgetOptimizerEnabled =
                              !_budgetOptimizerEnabled,
                        ),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          width: 44,
                          height: 24,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            color: _budgetOptimizerEnabled
                                ? pixGreen
                                : const Color(0xFF2C2C2C),
                          ),
                          child: AnimatedAlign(
                            duration: const Duration(milliseconds: 200),
                            alignment: _budgetOptimizerEnabled
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.all(2),
                              width: 20,
                              height: 20,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_budgetOptimizerEnabled) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(
                          LucideIcons.circle_check,
                          size: 12,
                          color: Color(0xFF00B37E),
                        ),
                        const SizedBox(width: 6),
                        const Text(
                          'Recomendado para melhores resultados',
                          style: TextStyle(
                            fontSize: 11,
                            color: Color(0xFF00B37E),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(height: 100),
          ],
        ),
      ),
    );
  }

  Widget _buildToggleOption({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return GestureDetector(
      onTap: () => onChanged(!value),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF121212),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: value
                ? barzGold.withValues(alpha: 0.3)
                : const Color(0xFF2C2C2C),
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: value ? barzGold : dobarColors.labelSecondary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 10,
                      color: Color(0xFFB0B0B0),
                    ),
                  ),
                ],
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 44,
              height: 24,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: value ? barzGold : const Color(0xFF2C2C2C),
              ),
              child: AnimatedAlign(
                duration: const Duration(milliseconds: 200),
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.all(2),
                  width: 20,
                  height: 20,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // STEP 5: REVIEW & LAUNCH
  Widget _buildStep5Review() {
    final ep = _estimatedPerformance;
    final included = _included;

    return ResponsiveCenterContainer(
      maxWidthPercentage: 0.5,
      minWidth: 320,
      maxWidth: 720,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            // Campaign summary card
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF121212),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF2C2C2C)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _nameController.text,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                                fontFamily: 'Space Grotesk',
                              ),
                            ),
                            const SizedBox(height: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(
                                  0xFF7C3AED,
                                ).withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'Rascunho',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFFA78BFA),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        LucideIcons.receipt,
                        size: 20,
                        color: barzGold,
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),
                  const Divider(color: Color(0xFF2C2C2C)),
                  const SizedBox(height: 16),

                  _buildReviewRow(
                    icon: _goalIcon(_selectedGoal),
                    label: 'Objetivo',
                    value: _goalLabel(_selectedGoal),
                  ),
                  const SizedBox(height: 12),

                  _buildReviewRow(
                    icon: LucideIcons.calendar,
                    label: 'Duração',
                    value: _effectiveEndDate != null
                        ? '${DateFormat('d MMM').format(_startDate)} a ${DateFormat('d MMM yyyy').format(_effectiveEndDate!)} ($_campaignDays dias)'
                        : '${DateFormat('d MMM yyyy').format(_startDate)} (em aberto)',
                  ),
                  const SizedBox(height: 16),

                  Text(
                    'Investimento',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: dobarColors.labelSecondary,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    included == null
                        ? 'R\$ ${_totalBudget.toStringAsFixed(2)}'
                        : AppLocalizations.of(context)!.plans_included_in_pro,
                    style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                      color: barzGold,
                      fontFamily: 'Space Grotesk',
                    ),
                  ),
                  const SizedBox(height: 12),

                  ..._distribution.map(
                    (d) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Icon(
                            _placementIcon(d.placement),
                            size: 14,
                            color: _placementColor(d.placement),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              d.placement.label,
                              style: const TextStyle(
                                fontSize: 13,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          Text(
                            '${d.percentage.round()}%',
                            style: const TextStyle(
                              fontSize: 13,
                              color: Colors.white70,
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (included == null)
                            Text(
                              'R\$ ${d.budget.toStringAsFixed(2)}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: barzGold,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),

                  const Divider(color: Color(0xFF2C2C2C)),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Investimento Total',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          included == null
                              ? 'R\$ ${_totalBudget.toStringAsFixed(2)}'
                              : 'R\$ 0,00',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: barzGold,
                            fontFamily: 'Space Grotesk',
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  if (_taglineController.text.isNotEmpty) ...[
                    _buildReviewRow(
                      icon: LucideIcons.message_square,
                      label: 'Chamada',
                      value: _taglineController.text,
                    ),
                    const SizedBox(height: 8),
                  ],

                  _buildReviewRow(
                    icon: LucideIcons.map_pin,
                    label: 'Alcance',
                    value:
                        '${_radiusKm.clamp(1, _maxRadiusKm).round()} km · ${_ageMin.round()}-${_ageMax.round()} anos',
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            if (included == null)
              // Performance card
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: const Color(0xFF121212),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFF2C2C2C)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          LucideIcons.trending_up,
                          size: 16,
                          color: barzGold,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Performance Estimada',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: dobarColors.labelPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: _buildMetricBox(
                            label: 'Alcance/dia',
                            value: '~${_formatCompact(ep.dailyReach)}',
                            isGold: true,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildMetricBox(
                            label: 'Cliques',
                            value: '~${_formatCompact(ep.estimatedClicks)}',
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildMetricBox(
                            label: 'Impressões',
                            value:
                                '~${_formatCompact(ep.estimatedImpressions)}',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Estimativas baseadas em performance histórica. Resultados reais podem variar.',
                      style: TextStyle(
                        fontSize: 10,
                        color: dobarColors.labelSecondary.withValues(
                          alpha: 0.6,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            const SizedBox(height: 100),
          ],
        ),
      ),
    );
  }

  Widget _buildReviewRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 14, color: barzGold),
        const SizedBox(width: 8),
        SizedBox(
          width: 60,
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: dobarColors.labelSecondary),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 12, color: Colors.white70),
          ),
        ),
      ],
    );
  }

  Widget _buildMetricBox({
    required String label,
    required String value,
    bool isGold = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0A0A),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 9, color: dobarColors.labelSecondary),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: isGold ? barzGold : Colors.white,
              fontFamily: 'Space Grotesk',
            ),
          ),
        ],
      ),
    );
  }

  // FOOTER
  Widget _buildFooter(DobarColors dobar) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0A0A),
        border: const Border(
          top: BorderSide(color: Color(0xFF2C2C2C), width: 1),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            if (_currentStep == 4)
              Expanded(
                child: TextButton(
                  onPressed: _isLaunching ? null : _saveDraft,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: Color(0xFF2C2C2C)),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        LucideIcons.save,
                        size: 16,
                        color: Colors.white70,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Salvar Rascunho',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: dobar.labelSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              Expanded(
                child: TextButton(
                  onPressed: _currentStep > 0
                      ? () => _goToStep(_currentStep - 1)
                      : null,
                  child: Text(
                    'Voltar',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: _currentStep > 0
                          ? dobar.labelSecondary
                          : dobar.labelSecondary.withValues(alpha: 0.3),
                    ),
                  ),
                ),
              ),

            if (_currentStep == 4) const SizedBox(width: 12),

            Expanded(
              flex: 2,
              child: GestureDetector(
                onTap: _isLaunching
                    ? null
                    : () {
                        if (_currentStep == 4) {
                          _launchCampaign();
                        } else {
                          _goToStep(_currentStep + 1);
                        }
                      },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  height: 56,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    gradient: _isLaunching
                        ? null
                        : const LinearGradient(
                            colors: [Color(0xFFFFDF73), Color(0xFFFFC000)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                    color: _isLaunching ? dobar.surfaceElevated : null,
                    boxShadow: _isLaunching
                        ? null
                        : [
                            BoxShadow(
                              color: barzGold.withValues(alpha: 0.35),
                              blurRadius: 24,
                              spreadRadius: -4,
                              offset: const Offset(0, 4),
                            ),
                          ],
                  ),
                  child: Center(
                    child: _isLaunching
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.black,
                            ),
                          )
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_currentStep == 4)
                                const Icon(
                                  LucideIcons.rocket,
                                  size: 18,
                                  color: Colors.black,
                                )
                              else
                                const Icon(
                                  LucideIcons.chevron_right,
                                  size: 18,
                                  color: Colors.black,
                                ),
                              const SizedBox(width: 8),
                              Text(
                                _continueLabel,
                                style: const TextStyle(
                                  color: Colors.black,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  fontFamily: 'Space Grotesk',
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // HELPERS
  Widget _buildDateField({
    required String label,
    required DateTime? date,
    String placeholder = '',
    required VoidCallback onTap,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.8,
            color: dobarColors.labelSecondary,
          ),
        ),
        const SizedBox(height: 8),
        GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              color: const Color(0xFF121212),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    date != null
                        ? DateFormat('MMM d, yyyy').format(date)
                        : placeholder,
                    style: TextStyle(
                      color: date != null
                          ? Colors.white
                          : dobarColors.labelSecondary.withValues(alpha: 0.6),
                      fontSize: 13,
                      fontWeight: date != null
                          ? FontWeight.w500
                          : FontWeight.normal,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Icon(LucideIcons.calendar, size: 16, color: barzGold),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static IconData _placementIcon(CampaignPlacement p) {
    return switch (p) {
      CampaignPlacement.featured => LucideIcons.star,
      CampaignPlacement.search => LucideIcons.search,
      CampaignPlacement.mapPin => LucideIcons.map_pin,
      CampaignPlacement.promo => LucideIcons.flame,
      CampaignPlacement.banner => LucideIcons.image,
      CampaignPlacement.pushNotification => LucideIcons.bell,
    };
  }

  static IconData _goalIcon(CampaignGoal g) {
    return switch (g) {
      CampaignGoal.discovery => LucideIcons.compass,
      CampaignGoal.footTraffic => LucideIcons.users,
      CampaignGoal.promotion => LucideIcons.tag,
      CampaignGoal.fullPresence => LucideIcons.sparkles,
    };
  }

  static String _goalLabel(CampaignGoal g) {
    return switch (g) {
      CampaignGoal.discovery => 'Ser Descoberto',
      CampaignGoal.footTraffic => 'Atrair Mais Clientes',
      CampaignGoal.promotion => 'Promover Oferta Especial',
      CampaignGoal.fullPresence => 'Presença Total',
    };
  }

  static String _formatCompact(int number) {
    if (number >= 1000000) {
      return '${(number / 1000000).toStringAsFixed(1)}M';
    } else if (number >= 1000) {
      return '${(number / 1000).toStringAsFixed(number >= 10000 ? 0 : 1)}k';
    }
    return number.toString();
  }
}

class _GoalCardData {
  final CampaignGoal goal;
  final IconData icon;
  final String title;
  final String subtitle;

  const _GoalCardData({
    required this.goal,
    required this.icon,
    required this.title,
    required this.subtitle,
  });
}

class _DaySchedule extends StatelessWidget {
  final String day;
  final String hours;

  const _DaySchedule({required this.day, required this.hours});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          day,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          hours,
          style: const TextStyle(fontSize: 10, color: Color(0xFFB0B0B0)),
        ),
      ],
    );
  }
}

/// Launch success celebration dialog.
class _LaunchSuccessDialog extends StatefulWidget {
  final String name;
  final String title;
  final double? budget;
  final int days;
  final EstimatedPerformance estimatedPerformance;
  final VoidCallback onViewCampaign;
  final VoidCallback onCreateAnother;
  final VoidCallback onClose;

  const _LaunchSuccessDialog({
    required this.name,
    required this.title,
    required this.budget,
    required this.days,
    required this.estimatedPerformance,
    required this.onViewCampaign,
    required this.onCreateAnother,
    required this.onClose,
  });

  @override
  State<_LaunchSuccessDialog> createState() => _LaunchSuccessDialogState();
}

class _LaunchSuccessDialogState extends State<_LaunchSuccessDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _confettiController;
  late final Animation<double> _scaleAnim;

  @override
  void initState() {
    super.initState();
    _confettiController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..forward();
    _scaleAnim = CurvedAnimation(
      parent: _confettiController,
      curve: Curves.elasticOut,
    );
  }

  @override
  void dispose() {
    _confettiController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Center(
        child: ScaleTransition(
          scale: _scaleAnim,
          child: Container(
            margin: const EdgeInsets.all(24),
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: barzDarkCard,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: barzGold.withValues(alpha: 0.3)),
              boxShadow: [
                BoxShadow(
                  color: barzGold.withValues(alpha: 0.3),
                  blurRadius: 60,
                  offset: const Offset(0, 20),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      colors: [Color(0xFFFFDF73), Color(0xFFFFC000)],
                    ),
                  ),
                  child: const Icon(
                    LucideIcons.check,
                    size: 40,
                    color: Colors.black,
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    fontFamily: 'Space Grotesk',
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.name,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFFB0B0B0),
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 4),
                Text(
                  '${widget.budget == null ? AppLocalizations.of(context)!.plans_included_in_pro : 'R\$ ${widget.budget!.toStringAsFixed(2)}'} · ${widget.days} dias',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: barzGold,
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: widget.onViewCampaign,
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFFFFDF73), Color(0xFFFFC000)],
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Center(
                            child: Text(
                              'Ver Campanha',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Colors.black,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: widget.onCreateAnother,
                  child: const Text(
                    'Criar Outra',
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _IncludedCampaignNotice extends StatelessWidget {
  final ProCampaignAllowance allowance;

  const _IncludedCampaignNotice({required this.allowance});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(BarzSpacing.lg),
    decoration: BoxDecoration(
      color: barzGold.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(BarzRadii.lg),
      border: Border.all(color: barzGold.withValues(alpha: 0.3)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ProBadge(),
        const SizedBox(height: BarzSpacing.sm),
        Text(
          AppLocalizations.of(context)!.plans_included_wizard(
            '${allowance.remaining}',
            '${allowance.radiusKm}',
            '${allowance.runDays}',
          ),
          style: barzTextTheme.bodyMedium!.copyWith(color: Colors.white),
        ),
      ],
    ),
  );
}
