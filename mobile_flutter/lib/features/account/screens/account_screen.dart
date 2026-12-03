import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/localization/language_selector_sheet.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../../auth/widgets/kayak_customizer_modal.dart';
import '../../legal/screens/legal_terms_screen.dart';
import '../../race/models/regatta_preferences.dart';
import '../../race/widgets/regatta_settings_sheet.dart';
import 'duel_availability_screen.dart';
import 'leaderboard_screen.dart';
import 'statistics_screen.dart';
import 'subscription_screen.dart';

class AccountScreen extends ConsumerStatefulWidget {
  const AccountScreen({super.key});

  @override
  ConsumerState<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends ConsumerState<AccountScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(authControllerProvider.notifier).refreshProfile();
    });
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
          backgroundColor: AppColors.background,
          title: Text(i18n.t('account_my_account')),
        ),
        body: Center(
          child: Text(
            i18n.t('account_not_logged_in'),
            style: const TextStyle(color: Colors.white70),
          ),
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
        backgroundColor: AppColors.background,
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
        onRefresh: () => ref.read(authControllerProvider.notifier).refreshProfile(),
        color: AppColors.cyan,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            32 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            _buildHeaderCard(user, i18n),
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
              icon: Icons.workspace_premium,
              accentColor: Colors.amberAccent,
              title: i18n.t('account_my_subscription'),
              subtitle: _subscriptionTierLabel(user, i18n),
              subtitleColor: user.isSubscriber ? Colors.greenAccent : Colors.white60,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
              ),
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
              icon: Icons.gavel_rounded,
              accentColor: Colors.lightBlueAccent,
              title: i18n.t('MODAL_LEGAL_TITLE'),
              subtitle: i18n.t('legal_card_sub'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const LegalTermsScreen()),
              ),
            ),

            const SizedBox(height: 24),
            _sectionLabel(i18n.t('account_section_perf')),
            const SizedBox(height: 10),

            _AccountMenuTile(
              icon: Icons.leaderboard,
              accentColor: Colors.amberAccent,
              title: i18n.t('account_my_ranking'),
              subtitle: i18n.t('account_league_summary', {
                'emoji': user.league.badgeEmoji,
                'league': user.league.displayName,
                'points': user.leaguePoints,
              }),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const LeaderboardScreen()),
              ),
            ),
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

            const SizedBox(height: 28),
            OutlinedButton.icon(
              onPressed: () async {
                await ref.read(authControllerProvider.notifier).logout();
                if (context.mounted) Navigator.of(context).pop();
              },
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.redAccent,
                backgroundColor: Colors.redAccent.withOpacity(0.16),
                side: const BorderSide(color: Colors.redAccent, width: 1.5),
                minimumSize: const Size.fromHeight(52),
                padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 16),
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
          ],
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
                          label: '${user.league.badgeEmoji} ${user.league.displayName}',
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
              _MiniStat(label: i18n.t('account_stat_duels'), value: '${user.duelsWon}V-${user.duelsLost}D'),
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
