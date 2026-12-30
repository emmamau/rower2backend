import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/localization/language_selector_sheet.dart';
import '../../../core/notifications/notification_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/orientation_helper.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../../auth/widgets/kayak_customizer_modal.dart';
import '../../auth/widgets/login_modal.dart';
import '../../legal/screens/legal_terms_screen.dart';
import '../../friends/services/friends_service.dart';
import '../services/strava_service.dart';
import '../../race/models/regatta_preferences.dart';
import '../../race/widgets/regatta_settings_sheet.dart';
import 'duel_availability_screen.dart';
import 'leaderboard_screen.dart';
import 'statistics_screen.dart';
import 'subscription_screen.dart';

class AccountScreen extends ConsumerStatefulWidget {
  final bool embedded;

  const AccountScreen({super.key, this.embedded = false});

  @override
  ConsumerState<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends ConsumerState<AccountScreen>
    with WidgetsBindingObserver {
  bool _savingFriendPrivacy = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!widget.embedded) {
      OrientationHelper.enterFlexibleModal();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(authControllerProvider.notifier).refreshProfile();
      ref.read(stravaStatusProvider.notifier).refresh();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(stravaStatusProvider.notifier).refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (!widget.embedded) {
      OrientationHelper.exitFlexibleModal();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentLang = ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final langOption = I18nNotifier.optionFor(currentLang);
    final authState = ref.watch(authControllerProvider);
    final user = authState.valueOrNull;
    final regattaPrefs = ref.watch(regattaPreferencesProvider);

    if (user == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: const Color(0xFF141A28),
          automaticallyImplyLeading: !widget.embedded,
          centerTitle: !widget.embedded,
          elevation: 0,
          title: Text(
            i18n.t('account_my_account'),
            style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.5),
          ),
        ),
        body: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.cyan.withOpacity(0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 22,
                        backgroundColor: AppColors.cyan.withOpacity(0.15),
                        child: const Icon(Icons.person_outline, color: AppColors.cyan),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              i18n.t('profile_guest_title'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              i18n.t('profile_guest_sub'),
                              style: const TextStyle(color: Colors.white60, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () => LoginModal.show(context),
                      icon: const Icon(Icons.login, size: 18),
                      label: Text(i18n.t('login')),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _buildSubscriptionHighlightCard(context, null, i18n),
            const SizedBox(height: 12),
            _AccountMenuTile(
              icon: Icons.language,
              accentColor: AppColors.cyan,
              title: i18n.t('language'),
              subtitle: '${langOption.flag} ${langOption.label}',
              subtitleColor: AppColors.cyan,
              onTap: () => showLanguagePickerSheet(context, ref),
            ),
            const SizedBox(height: 20),
            _buildLegalFooter(context, i18n),
          ],
        ),
      );
    }

    final duelPrefs = user.duelPreferences;
    final String duelStatusText;
    final Color duelStatusColor;
    if (!duelPrefs.acceptsDuels) {
      duelStatusText = i18n.t('account_duel_disabled');
      duelStatusColor = Colors.redAccent;
    } else if (duelPrefs.isAbsent) {
      duelStatusText = i18n.t('account_duel_away');
      duelStatusColor = Colors.orangeAccent;
    } else {
      duelStatusText = i18n.t('account_duel_available', {'count': duelPrefs.availableWindows.length});
      duelStatusColor = Colors.greenAccent;
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: widget.embedded ? const Color(0xFF141A28) : AppColors.background,
        automaticallyImplyLeading: !widget.embedded,
        centerTitle: !widget.embedded,
        elevation: 0,
        title: Text(
          i18n.t('account_my_account'),
          style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.5),
        ),
        actions: [
          IconButton(
            tooltip: i18n.t('btn_refresh'),
            onPressed: () => ref.read(authControllerProvider.notifier).refreshProfile(),
            icon: const Icon(Icons.refresh, color: AppColors.cyan),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await ref.read(authControllerProvider.notifier).refreshProfile();
          await ref.read(stravaStatusProvider.notifier).refresh();
        },
        color: AppColors.cyan,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            _buildHeaderCard(user, i18n),
            const SizedBox(height: 16),

            // Carte Abonnement & Offres mise en avant
            _buildSubscriptionHighlightCard(context, user, i18n),
            const SizedBox(height: 20),

            _sectionLabel(i18n.t('account_section_perf')),
            const SizedBox(height: 10),

            _AccountMenuTile(
              icon: Icons.bar_chart,
              accentColor: Colors.greenAccent,
              title: i18n.t('account_my_stats'),
              subtitle: i18n.t('account_stats_summary', {
                'races': user.totalRaces,
                'wins': user.totalWins,
              }),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const StatisticsScreen()),
              ),
            ),
            const SizedBox(height: 10),

            _AccountMenuTile(
              icon: Icons.leaderboard,
              accentColor: Colors.amberAccent,
              title: i18n.t('account_my_ranking'),
              subtitle: i18n.t('account_league_summary', {
                'emoji': user.league.badgeEmoji,
                'league': i18n.t(user.league.i18nKey),
                'points': user.leaguePoints,
              }),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const LeaderboardScreen()),
              ),
            ),

            const SizedBox(height: 20),
            _sectionLabel(i18n.t('account_section_config')),
            const SizedBox(height: 10),

            _AccountMenuTile(
              icon: Icons.language,
              accentColor: AppColors.cyan,
              title: i18n.t('language'),
              subtitle: '${langOption.flag} ${langOption.label}',
              subtitleColor: AppColors.cyan,
              onTap: () => showLanguagePickerSheet(context, ref),
            ),
            const SizedBox(height: 10),

            _AccountMenuTile(
              icon: Icons.sports_mma,
              accentColor: Colors.orangeAccent,
              title: i18n.t('account_duel_availability'),
              subtitle: duelStatusText,
              subtitleColor: duelStatusColor,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const DuelAvailabilityScreen()),
              ),
            ),
            const SizedBox(height: 10),

            _AccountMenuTile(
              icon: Icons.kayaking,
              accentColor: AppColors.cyan,
              title: i18n.t('account_kayak_config'),
              subtitle: i18n.t('account_kayak_config_sub'),
              trailingWidget: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ColorDot(color: user.kayakCustomization.hullColor),
                  const SizedBox(width: 4),
                  _ColorDot(color: user.kayakCustomization.bladeColor),
                  const SizedBox(width: 8),
                  const Icon(Icons.chevron_right, color: Colors.white38),
                ],
              ),
              onTap: () => KayakCustomizerModal.show(context),
            ),
            const SizedBox(height: 10),

            _AccountMenuTile(
              icon: Icons.water,
              accentColor: Colors.lightBlueAccent,
              title: i18n.t('account_water_lanes'),
              subtitle: regattaPrefs.showAllLanes
                  ? i18n.t('account_lanes_all')
                  : i18n.t('account_lanes_around'),
              onTap: () => showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => const RegattaSettingsSheet(),
              ),
            ),
            const SizedBox(height: 10),

            _AccountMenuTile(
              icon: Icons.notifications_active_outlined,
              accentColor: AppColors.cyan,
              title: i18n.t('account_notifications_title'),
              subtitle: ref.watch(notificationsEnabledProvider)
                  ? i18n.t('account_notifications_enabled')
                  : i18n.t('account_notifications_disabled'),
              onTap: () async {
                final current = ref.read(notificationsEnabledProvider);
                await ref
                    .read(notificationsEnabledProvider.notifier)
                    .setEnabled(!current);
              },
            ),
            const SizedBox(height: 10),

            _AccountMenuTile(
              icon: Icons.people_outline,
              accentColor: AppColors.cyan,
              title: currentLang == 'fr'
                  ? 'Autoriser les demandes d\'amitié'
                  : (currentLang == 'nl'
                      ? 'Vriendschapsverzoeken toestaan'
                      : 'Allow friend requests'),
              subtitle: user.allowFriendRequests
                  ? (currentLang == 'fr'
                      ? 'Activé'
                      : (currentLang == 'nl' ? 'Ingeschakeld' : 'Enabled'))
                  : (currentLang == 'fr'
                      ? 'Désactivé'
                      : (currentLang == 'nl' ? 'Uitgeschakeld' : 'Disabled')),
              subtitleColor: user.allowFriendRequests
                  ? Colors.greenAccent
                  : Colors.orangeAccent,
              trailingWidget: Switch(
                value: user.allowFriendRequests,
                activeColor: AppColors.cyan,
                onChanged: _savingFriendPrivacy
                    ? null
                    : (val) async {
                        setState(() => _savingFriendPrivacy = true);
                        try {
                          await ref
                              .read(friendsServiceProvider)
                              .updateFriendPreferences(val);
                          await ref
                              .read(authControllerProvider.notifier)
                              .refreshProfile();
                        } catch (_) {
                        } finally {
                          if (mounted) {
                            setState(() => _savingFriendPrivacy = false);
                          }
                        }
                      },
              ),
              onTap: () {},
            ),

            const StravaAccountCard(),

            const SizedBox(height: 24),
            OutlinedButton.icon(
              onPressed: () async {
                await ref.read(authControllerProvider.notifier).logout();
                if (!widget.embedded && context.mounted) {
                  Navigator.of(context).pop();
                }
              },
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.redAccent,
                backgroundColor: Colors.redAccent.withOpacity(0.16),
                side: const BorderSide(color: Colors.redAccent, width: 1.5),
                minimumSize: const Size.fromHeight(50),
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.logout, size: 20),
              label: Text(
                i18n.t('account_btn_logout'),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                ),
              ),
            ),
            const SizedBox(height: 16),
            _buildLegalFooter(context, i18n),
          ],
        ),
      ),
    );
  }

  Widget _buildSubscriptionHighlightCard(
    BuildContext context,
    UserProfile? user,
    I18nNotifier i18n,
  ) {
    final tierLabel = user != null ? _subscriptionTierLabel(user, i18n) : i18n.t('home_sub_tier_guest');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.amberAccent.withOpacity(0.45), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.amberAccent.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.workspace_premium, color: Colors.amberAccent, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      i18n.t('home_card_subscription_title'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tierLabel,
                      style: TextStyle(
                        color: (user?.isSubscriber ?? false) ? Colors.greenAccent : Colors.amberAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (user != null && user.isTrialActive && user.trialExpiresAt != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        '🎁 ${i18n.t('account_trial_until')} ${user.trialExpiresAt!.day.toString().padLeft(2, '0')}/${user.trialExpiresAt!.month.toString().padLeft(2, '0')}/${user.trialExpiresAt!.year}',
                        style: const TextStyle(
                          color: Colors.amberAccent,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.amberAccent,
                side: BorderSide(color: Colors.amberAccent.withOpacity(0.6)),
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: Text(
                i18n.t('profile_sub_cta'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLegalFooter(BuildContext context, I18nNotifier i18n) {
    return Center(
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const LegalTermsScreen()),
        ),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.gavel_rounded, color: Colors.white38, size: 14),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  i18n.t('MODAL_LEGAL_TITLE'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 12,
                    decoration: TextDecoration.underline,
                    decorationColor: Colors.white38,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _subscriptionTierLabel(UserProfile user, I18nNotifier i18n) {
    final tier = user.subscriptionTier.toLowerCase().trim();
    if (tier == 'club_elite' || tier == 'premium' || tier == 'pro' || tier == 'elite_pro') {
      return i18n.t('account_tier_elite');
    }
    if (tier == 'competitor' || tier == 'intermediate' || tier == 'standard' || tier == 'club') {
      return i18n.t('account_tier_competitor');
    }
    return i18n.t('account_tier_free');
  }

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: const TextStyle(
        color: Colors.white54,
        fontSize: 12,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.4,
      ),
    );
  }

  Widget _buildHeaderCard(UserProfile user, I18nNotifier i18n) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.cyan.withOpacity(0.25)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: AppColors.cyan.withOpacity(0.18),
                child: const Icon(Icons.person, color: AppColors.cyan, size: 30),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.displayPseudo,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    if (user.email.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        user.email,
                        style: const TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        _BadgePill(
                          label: '${user.league.badgeEmoji} ${i18n.t(user.league.i18nKey)}',
                          color: Colors.amberAccent,
                        ),
                        _BadgePill(
                          label: user.isSubscriber
                              ? i18n.t('account_badge_subscriber')
                              : i18n.t('account_badge_free'),
                          color: user.isSubscriber ? Colors.greenAccent : Colors.white54,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(color: Colors.white10, height: 1),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _MiniStat(label: i18n.t('account_stat_points'), value: '${user.leaguePoints}'),
              _MiniStat(label: i18n.t('account_stat_races'), value: '${user.totalRaces}'),
              _MiniStat(label: i18n.t('account_stat_wins'), value: '${user.totalWins}'),
              _MiniStat(
                label: i18n.t('account_stat_duels'),
                value: i18n.t('acct_duel_record', {
                  'won': user.duelsWon,
                  'lost': user.duelsLost,
                }),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BadgePill extends StatelessWidget {
  final String label;
  final Color color;

  const _BadgePill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.4)),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w800),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final String value;

  const _MiniStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(color: Colors.white54, fontSize: 11),
        ),
      ],
    );
  }
}

class _ColorDot extends StatelessWidget {
  final Color color;
  const _ColorDot({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white38, width: 1),
      ),
    );
  }
}

class _AccountMenuTile extends StatelessWidget {
  final IconData icon;
  final Color accentColor;
  final String title;
  final String subtitle;
  final Color? subtitleColor;
  final Widget? trailingWidget;
  final VoidCallback onTap;

  const _AccountMenuTile({
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.subtitle,
    this.subtitleColor,
    this.trailingWidget,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white10),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: accentColor.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: accentColor, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: subtitleColor ?? Colors.white54,
                        fontSize: 12,
                        fontWeight: subtitleColor != null ? FontWeight.w700 : FontWeight.normal,
                      ),
                    ),
                  ],
                ),
              ),
              trailingWidget ?? const Icon(Icons.chevron_right, color: Colors.white38),
            ],
          ),
        ),
      ),
    );
  }
}
