import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/app_config.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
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
    WidgetsBinding.instance.addObserver(this);
    _loadData();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
      final isFr = ref.read(i18nProvider) == 'fr';
      setState(() {
        _successMessage = isFr
            ? 'Abonnement activé avec succès !'
            : 'Subscription activated successfully!';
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
    final isFr = ref.read(i18nProvider) == 'fr';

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
        _errorMessage = isFr
            ? 'Cette offre d\'abonnement est actuellement désactivée par l\'administrateur.'
            : 'This subscription plan is currently disabled by the administrator.';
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
            _errorMessage = isFr
                ? 'Impossible d\'ouvrir la page de paiement Stripe.'
                : 'Unable to open Stripe checkout page.';
          });
        }
      } else if (data['success'] == true) {
        await ref.read(authControllerProvider.notifier).refreshProfile();
        await _loadData(silent: true);
        if (mounted) {
          setState(() {
            _successMessage = data['message']?.toString() ??
                (isFr
                    ? 'Abonnement mis à jour avec succès !'
                    : 'Subscription updated successfully!');
          });
        }
      }
    } catch (e) {
      String msg = isFr
          ? 'Erreur lors de l\'accès au paiement sécurisé.'
          : 'Error accessing secure checkout.';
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
    final isFr = ref.read(i18nProvider) == 'fr';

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
            _errorMessage = isFr
                ? 'Impossible d\'ouvrir le portail client Stripe.'
                : 'Unable to open Stripe customer portal.';
          });
        }
      }
    } catch (e) {
      String msg = isFr
          ? 'Erreur lors de l\'ouverture du portail Stripe.'
          : 'Error opening Stripe portal.';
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
    final isFr = ref.watch(i18nProvider) == 'fr';
    final user = ref.watch(authControllerProvider).valueOrNull;

    final freeFeatures = isFr
        ? const [
            'Courses publiques illimitées (Ligue Bronze)',
            '1 salon privé ouvert à la fois (2 salons max / semaine)',
            'Jusqu\'à 2 joueurs max par salon privé (1 invité)',
            'Courses jusqu\'à 2 000 m (2 km)',
            '1 bot d\'entraînement virtuel (allure fixe)',
            'Historique des courses limité aux 10 derniers jours',
            'Cockpit en direct et classements publics',
          ]
        : const [
            'Unlimited public races (Bronze League)',
            '1 open private room at a time (2 max / week)',
            'Up to 2 players max per private room (1 guest)',
            'Races up to 2,000 m (2 km)',
            '1 virtual training bot (fixed pace)',
            'Race history limited to the last 10 days',
            'Live cockpit and public leaderboards',
          ];

    final competitorFeatures = isFr
        ? const [
            'Accès complet Ligues Argent & Or + défis 1v1 illimités',
            'Jusqu\'à 3 salons privés ouverts à la fois (5 max / semaine)',
            'Jusqu\'à 5 joueurs max par salon privé',
            'Courses jusqu\'à 5 000 m (5 km)',
            'Jusqu\'à 3 bots configurables',
            'Historique et statistiques avancées illimités',
            'Départ manuel ou programmé à l\'heure',
          ]
        : const [
            'Full access to Silver & Gold Leagues + unlimited 1v1 duels',
            'Up to 3 open private rooms at a time (5 max / week)',
            'Up to 5 players max per private room',
            'Races up to 5,000 m (5 km)',
            'Up to 3 configurable bots',
            'Unlimited history and advanced statistics',
            'Manual or scheduled race start',
          ];

    final eliteFeatures = isFr
        ? const [
            'Tout l\'accès Compétiteur (Ligues Argent & Or, défis 1v1)',
            'Jusqu\'à 5 salons privés ouverts à la fois (10 max / semaine)',
            'Jusqu\'à 10 joueurs max par salon privé',
            'Courses longues jusqu\'à 10 000 m (ou marathon)',
            'Jusqu\'à 5 bots configurables avec allure max',
            'Mode Coach : duel contre votre Fantôme (PR) & jusqu\'à 10 plans d\'entraînement guidés',
            'Historique illimité',
            'Support prioritaire & accès anticipé aux nouveautés',
          ]
        : const [
            'All Competitor access (Silver & Gold Leagues, 1v1 duels)',
            'Up to 5 open private rooms at a time (10 max / week)',
            'Up to 10 players max per private room',
            'Long races up to 10,000 m (or marathon)',
            'Up to 5 configurable bots with max pace',
            'Coach Mode: race your Ghost (PR) & up to 10 guided training plans',
            'Unlimited history',
            'Priority support & early access to new features',
          ];

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        title: Text(
          isFr ? 'Offres d\'Abonnement' : 'Subscription Plans',
          style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.5),
        ),
        actions: [
          IconButton(
            tooltip: isFr ? 'Actualiser' : 'Refresh',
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
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    isFr
                        ? '🛶 Offres d\'Abonnement Rower Race'
                        : '🛶 Rower Race Subscription Plans',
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
                      isFr ? 'Paiements sécurisés' : 'Secure payments',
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
              isFr
                  ? 'Choisissez l\'offre qui correspond à votre pratique.'
                  : 'Choose the plan that fits your training.',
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
                        isFr
                            ? 'Connectez-vous lors de votre choix pour associer l\'abonnement à votre compte.'
                            : 'Sign in when selecting a plan to link the subscription to your account.',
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
              title: isFr ? 'Découverte' : 'Discovery',
              price: '0 €',
              period: isFr ? 'par mois' : 'per month',
              features: freeFeatures,
              accentColor: Colors.white70,
              isCurrent: _isCurrentTier('free'),
              isEnabled: _isTierActive('free'),
              isSubmitting: _isSubmitting,
              buttonLabel: _isCurrentTier('free')
                  ? (isFr ? '✓ Votre offre actuelle' : '✓ Your current plan')
                  : (!_isTierActive('free')
                      ? (isFr ? '⚠️ Offre désactivée' : '⚠️ Plan Disabled')
                      : (isFr ? 'Sélectionner' : 'Select')),
              onPressed: () => _subscribeToTier('free'),
            ),

            const SizedBox(height: 16),

            // 2. Offre Compétiteur (5,99 €) - Recommandée
            _PricingTierCard(
              title: isFr ? 'Compétiteur' : 'Competitor',
              price: '5,99 €',
              period: isFr ? 'par mois' : 'per month',
              features: competitorFeatures,
              accentColor: AppColors.cyan,
              badgeText: isFr ? '⭐ Recommandé' : '⭐ Recommended',
              isCurrent: _isCurrentTier('competitor'),
              isEnabled: _isTierActive('competitor'),
              isSubmitting: _isSubmitting,
              buttonLabel: _isCurrentTier('competitor')
                  ? (isFr ? '✓ Votre offre actuelle' : '✓ Your current plan')
                  : (!_isTierActive('competitor')
                      ? (isFr ? '⚠️ Offre désactivée' : '⚠️ Plan Disabled')
                      : (isFr
                          ? 'Choisir l\'Offre Compétiteur (5,99 €/m)'
                          : 'Choose Competitor Plan (€5.99/mo)')),
              onPressed: () => _subscribeToTier('intermediate'),
            ),

            const SizedBox(height: 16),

            // 3. Offre Club / Élite (8,99 €)
            _PricingTierCard(
              title: isFr ? 'Club / Élite' : 'Club / Elite',
              price: '8,99 €',
              period: isFr ? 'par mois' : 'per month',
              features: eliteFeatures,
              accentColor: Colors.amberAccent,
              isCurrent: _isCurrentTier('club_elite'),
              isEnabled: _isTierActive('club_elite'),
              isSubmitting: _isSubmitting,
              buttonLabel: _isCurrentTier('club_elite')
                  ? (isFr ? '✓ Votre offre actuelle' : '✓ Your current plan')
                  : (!_isTierActive('club_elite')
                      ? (isFr ? '⚠️ Offre désactivée' : '⚠️ Plan Disabled')
                      : (isFr
                          ? 'Choisir Club / Élite (8,99 €/m)'
                          : 'Choose Club / Elite (€8.99/mo)')),
              onPressed: () => _subscribeToTier('premium'),
            ),

            if (_canOpenStripePortal) ...[
              const SizedBox(height: 22),
              OutlinedButton.icon(
                onPressed: _isSubmitting ? null : _openStripePortal,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.cyan,
                  side: BorderSide(color: AppColors.cyan.withOpacity(0.5)),
                  padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.manage_accounts_outlined, size: 18),
                label: Text(
                  isFr
                      ? 'GÉRER MON ABONNEMENT (PORTAIL STRIPE)'
                      : 'MANAGE MY SUBSCRIPTION (STRIPE PORTAL)',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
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
                  ? AppColors.green.withOpacity(0.2)
                  : accentColor,
              foregroundColor: isCurrent ? AppColors.green : AppColors.background,
              disabledBackgroundColor: isCurrent
                  ? AppColors.green.withOpacity(0.18)
                  : Colors.white12,
              disabledForegroundColor: isCurrent ? AppColors.green : Colors.white38,
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: isCurrent
                    ? const BorderSide(color: AppColors.green, width: 1.2)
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
                      fontSize: 13,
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
