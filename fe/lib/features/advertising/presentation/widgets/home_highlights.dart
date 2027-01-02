import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/router/app_routes.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/advertising/domain/models/models.dart';
import 'package:barz/features/advertising/domain/repositories/advertising_repository.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:intl/intl.dart';
import 'ad_tracking_service.dart';
import 'plans/plan_formatting.dart';
import 'visible_impression.dart';

class HomeHighlights extends StatefulWidget {
  final double latitude;
  final double longitude;
  final AdTrackingService? tracking;

  /// Bump to fetch again at the same location, e.g. on pull-to-refresh.
  final int refreshToken;

  const HomeHighlights({
    super.key,
    required this.latitude,
    required this.longitude,
    this.refreshToken = 0,
    this.tracking,
  });

  @override
  State<HomeHighlights> createState() => _HomeHighlightsState();
}

class _HomeHighlightsState extends State<HomeHighlights> {
  late final AdTrackingService _tracking =
      widget.tracking ?? AdTrackingService();
  List<FeaturedAd> _ads = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(HomeHighlights old) {
    super.didUpdateWidget(old);
    if (old.latitude != widget.latitude || old.longitude != widget.longitude) {
      _ads = const [];
      _load();
    } else if (old.refreshToken != widget.refreshToken) {
      _load();
    }
  }

  Future<void> _load() async {
    final (latitude, longitude) = (widget.latitude, widget.longitude);
    List<FeaturedAd> ads;
    try {
      ads = await getItInjector<AdvertisingRepository>().getFeaturedAds(
        latitude: latitude,
        longitude: longitude,
        limit: 10,
      );
    } catch (_) {
      return;
    }
    if (!mounted ||
        latitude != widget.latitude ||
        longitude != widget.longitude) {
      return;
    }
    setState(() => _ads = ads);
  }

  void _open(FeaturedAd ad) {
    _tracking.trackClick(ad.campaignId, AdPlacement.home);
    AppRoute.pushBar(context, ad.barId);
  }

  @override
  Widget build(BuildContext context) {
    if (_ads.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: BarzSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: BarzSpacing.lg),
            child: Text(
              l10n.home_highlights,
              style: barzTextTheme.titleLarge!.copyWith(
                color: colors.labelPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: BarzSpacing.md),
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(96),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: BarzSpacing.lg),
              itemCount: _ads.length,
              separatorBuilder: (_, _) => const SizedBox(width: BarzSpacing.md),
              itemBuilder: (context, index) {
                final ad = _ads[index];
                return VisibleImpression(
                  key: ValueKey(ad.campaignId),
                  onVisible: () => _tracking.trackImpression(
                    ad.campaignId,
                    AdPlacement.home,
                  ),
                  child: _HighlightCard(ad: ad, onTap: () => _open(ad)),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _HighlightCard extends StatelessWidget {
  final FeaturedAd ad;
  final VoidCallback onTap;

  const _HighlightCard({required this.ad, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    final category = ad.category;
    final distance = formatDistance(context, ad.distanceKm);
    return SizedBox(
      width: 240,
      child: Material(
        color: colors.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BarzRadii.lg),
          side: BorderSide(color: context.goldInk),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(BarzRadii.lg),
          child: Padding(
            padding: const EdgeInsets.all(BarzSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Icon(
                      LucideIcons.sparkles,
                      size: 14,
                      color: context.goldInk,
                    ),
                    const SizedBox(width: BarzSpacing.xs),
                    Expanded(
                      child: Text(
                        category == null
                            ? l10n.home_highlight_label
                            : '${l10n.home_highlight_label}: ${l10n.planCategory(category)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: barzTextTheme.labelMedium!.copyWith(
                          color: context.goldInk,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: BarzSpacing.xxs),
                Text(
                  ad.barName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: barzTextTheme.titleSmall!.copyWith(
                    color: colors.labelPrimary,
                  ),
                ),
                Text(
                  ad.tagline.isEmpty ? distance : '$distance, ${ad.tagline}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: barzTextTheme.bodySmall!.copyWith(
                    color: colors.labelSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String formatDistance(BuildContext context, double km) =>
      '${NumberFormat.decimalPatternDigits(locale: Localizations.localeOf(context).toLanguageTag(), decimalDigits: 1).format(km)} km';
}
