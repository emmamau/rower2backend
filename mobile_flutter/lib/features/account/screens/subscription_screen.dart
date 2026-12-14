import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/app_config.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/orientation_helper.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/widgets/login_modal.dart';

/// Écran des offres d'abonnement Rower Race reproduisant exactement les 3 offres du frontweb.
class SubscriptionScreen extends ConsumerStatefulWidget {
  const SubscriptionScreen({super.key});

  @override
  ConsumerState<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends ConsumerState<SubscriptionScreen>
    with WidgetsBindingObserver {
  bool _isLoadingTiers = true;
  bool _isSubmitting = false;
  bool _awaitingExternalCheckout = false;
  String? _tierBeforeCheckout;
  String? _errorMessage;
  String? _successMessage;
  List<Map<String, dynamic>> _tiers = [];
  Map<String, dynamic>? _subscriptionStatus;

  @override
  void initState() {
    super.initState();
    OrientationHelper.enterFlexibleModal();
    WidgetsBinding.instance.addObserver(this);
    _loadData();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    OrientationHelper.exitFlexibleModal();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingExternalCheckout) {
      _awaitingExternalCheckout = false;
      _refreshAfterExternalReturn();
    }
  }

  Future<void> _refreshAfterExternalReturn() async {
    await ref.read(authControllerProvider.notifier).refreshProfile();
    await _loadData(silent: true);
    if (!mounted) return;
    final newTier = _currentNormalizedTier;
    if (_tierBeforeCheckout != null && newTier != _tierBeforeCheckout && newTier != 'free') {
      final i18n = ref.read(i18nProvider.notifier);
      setState(() {
        _successMessage = i18n.t('acct_sub_activated');
      });
    }
    _tierBeforeCheckout = null;
  }

  Future<void> _loadData({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _isLoadingTiers = true;
        _errorMessage = null;
      });
    }

    final api = ref.read(apiClientProvider);
    final user = ref.read(authControllerProvider).valueOrNull;

    try {
      final tiersRes = await api.getSubscriptionTiers();
      if (tiersRes.data is Map && tiersRes.data['tiers'] is List) {
        _tiers = (tiersRes.data['tiers'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {
      // On garde les valeurs par défaut si indisponible hors-ligne
    }

    if (user != null) {
      try {
        final statusRes = await api.getUserSubscriptionStatus(user.id);
        if (statusRes.data is Map) {
          _subscriptionStatus = Map<String, dynamic>.from(statusRes.data as Map);
        }
      } catch (_) {}
    } else {
      _subscriptionStatus = null;
    }

    if (mounted) {
      setState(() {
        _isLoadingTiers = false;
      });
    }
  }

  String _normalizeTier(String? rawTier) {
    final clean = (rawTier ?? '').toLowerCase().trim();
    if (clean == 'competitor' ||
        clean == 'intermediate' ||
        clean == 'standard' ||
        clean == 'club') {
      return 'competitor';
    }
    if (clean == 'club_elite' ||
        clean == 'premium' ||
        clean == 'pro' ||
        clean == 'elite_pro') {
      return 'club_elite';
    }
    return 'free';
  }

  String get _currentNormalizedTier {
    final statusTier = _subscriptionStatus?['tier']?.toString();
    if (statusTier != null && statusTier.isNotEmpty) {
      return _normalizeTier(statusTier);
    }
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) return 'free';
    return _normalizeTier(user.subscriptionTier);
  }

  bool _isCurrentTier(String tierId) {
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) return false;
    if (_subscriptionStatus?['isTrialActive'] == true || user.isTrialActive) {
      return false;
    }
    return _currentNormalizedTier == _normalizeTier(tierId);
  }

  Map<String, dynamic>? _findTier(String tierId) {
    final clean = _normalizeTier(tierId);
    for (final t in _tiers) {
      final code = (t['code'] ?? t['id'] ?? '').toString().toLowerCase().trim();
      if (_normalizeTier(code) == clean) {
        return t;
      }
    }
    return null;
  }

  bool _isTierActive(String tierId) {
    final clean = _normalizeTier(tierId);
    if (clean == 'free') return true;
    final tier = _findTier(clean);
    if (tier == null) return true;
    return (tier['isPaidEnabled'] ?? tier['isActive']) != false;
  }

  bool get _hasPaidTierActive =>
      _isTierActive('competitor') || _isTierActive('club_elite');

  bool get _canOpenStripePortal {
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) return false;
    final hasStripeCustomer =
        (_subscriptionStatus?['stripeCustomerId']?.toString().isNotEmpty ?? false);
    final isPaid = _currentNormalizedTier != 'free';
    return isPaid && hasStripeCustomer;
  }

  Future<void> _subscribeToTier(String tierId) async {
    if (_isSubmitting) return;
    final i18n = ref.read(i18nProvider.notifier);

    var user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) {
      await LoginModal.show(context);
      if (!mounted) return;
      user = ref.read(authControllerProvider).valueOrNull;
      if (user == null) return;
      await _loadData(silent: true);
      if (!mounted) return;
    }

    final normalizedTier = _normalizeTier(tierId);
    if (!_isTierActive(normalizedTier)) {
      setState(() {
        _errorMessage = i18n.t('acct_sub_tier_disabled_err');
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
      _successMessage = null;
    });

    try {
      final api = ref.read(apiClientProvider);
      final webBase = AppConfig.webBaseUrl;
      final returnUrl =
          '$webBase/?subscription=success&tier=${Uri.encodeComponent(normalizedTier)}&session_id={CHECKOUT_SESSION_ID}';
      final cancelUrl = '$webBase/?subscription=canceled';

      final res = await api.createSubscriptionCheckout(
        userId: user.id,
        tier: normalizedTier,
        returnUrl: returnUrl,
        cancelUrl: cancelUrl,
      );

      final data = res.data is Map ? Map<String, dynamic>.from(res.data as Map) : {};
      final checkoutUrl = data['checkoutUrl']?.toString();

      if (checkoutUrl != null && checkoutUrl.isNotEmpty) {
        _tierBeforeCheckout = _currentNormalizedTier;
        _awaitingExternalCheckout = true;
        final launched = await launchUrl(
          Uri.parse(checkoutUrl),
          mode: LaunchMode.externalApplication,
        );
        if (!launched && mounted) {
          _awaitingExternalCheckout = false;
          setState(() {
            _errorMessage = i18n.t('acct_sub_stripe_open_err');
          });
        }
      } else if (data['success'] == true) {
        await ref.read(authControllerProvider.notifier).refreshProfile();
        await _loadData(silent: true);
        if (mounted) {
          setState(() {
            _successMessage = data['message']?.toString() ??
                i18n.t('acct_sub_updated');
          });
        }
      }
    } catch (e) {
      String msg = i18n.t('acct_sub_checkout_err');
      if (e is DioException && e.response?.data is Map) {
        final errMap = e.response!.data as Map;
        if (errMap['message'] != null) {
          msg = errMap['message'].toString();
        }
      }
      if (mounted) {
        setState(() => _errorMessage = msg);
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _openStripePortal() async {
    if (_isSubmitting) return;
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) return;
    final i18n = ref.read(i18nProvider.notifier);

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
      _successMessage = null;
    });

    try {
      final api = ref.read(apiClientProvider);
      final res = await api.createStripePortalSession(
        userId: user.id,
        returnUrl: '${AppConfig.webBaseUrl}/',
      );
      final data = res.data is Map ? Map<String, dynamic>.from(res.data as Map) : {};
      final portalUrl = data['url']?.toString();
      if (portalUrl != null && portalUrl.isNotEmpty) {
        _tierBeforeCheckout = _currentNormalizedTier;
        _awaitingExternalCheckout = true;
        final launched = await launchUrl(
          Uri.parse(portalUrl),
          mode: LaunchMode.externalApplication,
        );
        if (!launched && mounted) {
          _awaitingExternalCheckout = false;
          setState(() {
            _errorMessage = i18n.t('acct_sub_portal_open_err');
          });
        }
      }
    } catch (e) {
      String msg = i18n.t('acct_sub_portal_err');
      if (e is DioException && e.response?.data is Map && e.response!.data['message'] != null) {
        msg = e.response!.data['message'].toString();
      }
      if (mounted) {
        setState(() => _errorMessage = msg);
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final user = ref.watch(authControllerProvider).valueOrNull;

    final freeFeatures = [
      i18n.t('acct_sub_free_f1'),
      i18n.t('acct_sub_free_f2'),
      i18n.t('acct_sub_free_f3'),
      i18n.t('acct_sub_free_f4'),
      i18n.t('acct_sub_free_f5'),
      i18n.t('acct_sub_free_f_3d'),
      i18n.t('acct_sub_free_f6'),
      i18n.t('acct_sub_free_f7'),
    ];

    final competitorFeatures = [
      i18n.t('acct_sub_comp_f_3d'),
      i18n.t('acct_sub_comp_f1'),
      i18n.t('acct_sub_comp_f2'),
      i18n.t('acct_sub_comp_f3'),
      i18n.t('acct_sub_comp_f4'),
      i18n.t('acct_sub_comp_f5'),
      i18n.t('acct_sub_comp_f_coach'),
      i18n.t('acct_sub_comp_f6'),
      i18n.t('acct_sub_comp_f7'),
    ];

    final eliteFeatures = [
      i18n.t('acct_sub_elite_f_3d'),
      i18n.t('acct_sub_elite_f1'),
      i18n.t('acct_sub_elite_f2'),
      i18n.t('acct_sub_elite_f3'),
      i18n.t('acct_sub_elite_f4'),
      i18n.t('acct_sub_elite_f5'),
      i18n.t('acct_sub_elite_f6'),
      i18n.t('acct_sub_elite_f7'),
      i18n.t('acct_sub_elite_f8'),
    ];

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        title: Text(
          i18n.t('acct_sub_title'),
          style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.5),
        ),
        actions: [
          IconButton(
            tooltip: i18n.t('acct_sub_refresh'),
            onPressed: () async {
              await ref.read(authControllerProvider.notifier).refreshProfile();
              await _loadData();
            },
            icon: const Icon(Icons.refresh, color: AppColors.cyan),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await ref.read(authControllerProvider.notifier).refreshProfile();
          await _loadData(silent: true);
        },
        color: AppColors.cyan,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            36 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    i18n.t('acct_sub_header'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                if (_hasPaidTierActive)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.green.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppColors.green.withOpacity(0.45)),
                    ),
                    child: Text(
                      i18n.t('acct_sub_secure_payments'),
                      style: const TextStyle(
                        color: AppColors.green,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              i18n.t('acct_sub_subtitle'),
              style: const TextStyle(color: AppColors.textMuted, fontSize: 13),
            ),

            if (user == null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.cyan.withOpacity(0.35)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.person_outline, color: AppColors.cyan, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        i18n.t('acct_sub_signin_hint'),
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            if (_isLoadingTiers) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(
                color: AppColors.cyan,
                backgroundColor: AppColors.surface,
              ),
            ],

            if (_successMessage != null) ...[
              const SizedBox(height: 14),
              _FeedbackBanner(
                message: _successMessage!,
                isError: false,
              ),
            ],

            if (_errorMessage != null) ...[
              const SizedBox(height: 14),
              _FeedbackBanner(
                message: _errorMessage!,
                isError: true,
              ),
            ],

            const SizedBox(height: 18),

            // 1. Offre Découverte (0 €)
            _PricingTierCard(
              title: i18n.t('acct_sub_free_title'),
              price: '0 €',
              period: i18n.t('acct_sub_per_month'),
              features: freeFeatures,
              accentColor: Colors.white70,
              isCurrent: _isCurrentTier('free'),
              isEnabled: _isTierActive('free'),
              isSubmitting: _isSubmitting,
              buttonLabel: _isCurrentTier('free')
                  ? i18n.t('acct_sub_current_plan')
                  : (!_isTierActive('free')
                      ? i18n.t('acct_sub_plan_disabled')
                      : i18n.t('acct_sub_select')),
              onPressed: () => _subscribeToTier('free'),
            ),

            const SizedBox(height: 16),

            // 2. Offre Compétiteur (5,99 €) - Recommandée
            _PricingTierCard(
              title: i18n.t('acct_sub_comp_title'),
              price: '5,99 €',
              period: i18n.t('acct_sub_per_month'),
              features: competitorFeatures,
              accentColor: AppColors.cyan,
              badgeText: i18n.t('acct_sub_recommended'),
              isCurrent: _isCurrentTier('competitor'),
              isEnabled: _isTierActive('competitor'),
              isSubmitting: _isSubmitting,
              buttonLabel: _isCurrentTier('competitor')
                  ? i18n.t('acct_sub_current_plan')
                  : (!_isTierActive('competitor')
                      ? i18n.t('acct_sub_plan_disabled')
                      : i18n.t('acct_sub_choose_comp')),
              onPressed: () => _subscribeToTier('intermediate'),
            ),

            const SizedBox(height: 16),

            // 3. Offre Club / Élite (8,99 €)
            _PricingTierCard(
              title: i18n.t('acct_sub_elite_title'),
              price: '8,99 €',
              period: i18n.t('acct_sub_per_month'),
              features: eliteFeatures,
              accentColor: Colors.amberAccent,
              isCurrent: _isCurrentTier('club_elite'),
              isEnabled: _isTierActive('club_elite'),
              isSubmitting: _isSubmitting,
              buttonLabel: _isCurrentTier('club_elite')
                  ? i18n.t('acct_sub_current_plan')
                  : (!_isTierActive('club_elite')
                      ? i18n.t('acct_sub_plan_disabled')
                      : i18n.t('acct_sub_choose_elite')),
              onPressed: () => _subscribeToTier('premium'),
            ),

            if (_canOpenStripePortal) ...[
              const SizedBox(height: 22),
              OutlinedButton.icon(
                onPressed: _isSubmitting ? null : _openStripePortal,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.cyan,
                  backgroundColor: AppColors.cyan.withOpacity(0.16),
                  side: const BorderSide(color: AppColors.cyan, width: 1.5),
                  minimumSize: const Size.fromHeight(52),
                  padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.manage_accounts_outlined, size: 20),
                label: Text(
                  i18n.t('acct_sub_manage_portal'),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PricingTierCard extends StatelessWidget {
  final String title;
  final String price;
  final String period;
  final List<String> features;
  final Color accentColor;
  final String? badgeText;
  final bool isCurrent;
  final bool isEnabled;
  final bool isSubmitting;
  final String buttonLabel;
  final VoidCallback onPressed;

  const _PricingTierCard({
    required this.title,
    required this.price,
    required this.period,
    required this.features,
    required this.accentColor,
    this.badgeText,
    required this.isCurrent,
    required this.isEnabled,
    required this.isSubmitting,
    required this.buttonLabel,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = isCurrent
        ? AppColors.green
        : (badgeText != null ? accentColor : accentColor.withOpacity(0.35));

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: borderColor.withOpacity(isCurrent || badgeText != null ? 0.9 : 0.4),
          width: isCurrent || badgeText != null ? 1.8 : 1.1,
        ),
        boxShadow: [
          if (badgeText != null)
            BoxShadow(
              color: accentColor.withOpacity(0.12),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (badgeText != null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: accentColor.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: accentColor.withOpacity(0.6)),
                        ),
                        child: Text(
                          badgeText!,
                          style: TextStyle(
                            color: accentColor,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    price,
                    style: TextStyle(
                      color: accentColor,
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  Text(
                    period,
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(color: Colors.white10, height: 1),
          const SizedBox(height: 14),
          ...features.map(
            (feat) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check, color: accentColor, size: 17),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      feat,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: (isSubmitting || isCurrent || !isEnabled) ? null : onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: isCurrent
                  ? AppColors.green.withOpacity(0.22)
                  : accentColor,
              foregroundColor: isCurrent ? AppColors.green : AppColors.background,
              disabledBackgroundColor: isCurrent
                  ? AppColors.green.withOpacity(0.2)
                  : Colors.white12,
              disabledForegroundColor: isCurrent ? AppColors.green : Colors.white60,
              minimumSize: const Size.fromHeight(50),
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: isCurrent
                    ? const BorderSide(color: AppColors.green, width: 1.5)
                    : BorderSide.none,
              ),
            ),
            child: isSubmitting
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    buttonLabel,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 14,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _FeedbackBanner extends StatelessWidget {
  final String message;
  final bool isError;

  const _FeedbackBanner({required this.message, required this.isError});

  @override
  Widget build(BuildContext context) {
    final color = isError ? Colors.redAccent : AppColors.green;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.6)),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.check_circle_outline,
            color: color,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
