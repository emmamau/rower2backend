import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../../auth/widgets/kayak_customizer_modal.dart';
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
    final isFr = ref.watch(i18nProvider) == 'fr';
    final authState = ref.watch(authControllerProvider);
    final user = authState.valueOrNull;
    final regattaPrefs = ref.watch(regattaPreferencesProvider);

    if (user == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          title: Text(isFr ? 'Mon Compte' : 'My Account'),
        ),
        body: Center(
          child: Text(
            isFr ? 'Vous n\'êtes pas connecté.' : 'You are not logged in.',
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      );
    }

    final duelPrefs = user.duelPreferences;
    final String duelStatusText;
    final Color duelStatusColor;
    if (!duelPrefs.acceptsDuels) {
      duelStatusText = isFr ? 'Défis désactivés' : 'Challenges disabled';
      duelStatusColor = Colors.redAccent;
    } else if (duelPrefs.isAbsent) {
      duelStatusText = isFr ? 'Absent' : 'Away';
      duelStatusColor = Colors.orangeAccent;
    } else {
      duelStatusText = isFr
          ? 'Disponible (${duelPrefs.availableWindows.length} plage${duelPrefs.availableWindows.length > 1 ? 's' : ''})'
          : 'Available (${duelPrefs.availableWindows.length} window${duelPrefs.availableWindows.length > 1 ? 's' : ''})';
      duelStatusColor = Colors.greenAccent;
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        title: Text(
          isFr ? 'Mon Compte' : 'My Account',
          style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.5),
        ),
        actions: [
          IconButton(
            tooltip: isFr ? 'Actualiser' : 'Refresh',
            onPressed: () => ref.read(authControllerProvider.notifier).refreshProfile(),
            icon: const Icon(Icons.refresh, color: AppColors.cyan),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(authControllerProvider.notifier).refreshProfile(),
        color: AppColors.cyan,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            _buildHeaderCard(user, isFr),
            const SizedBox(height: 20),

            _sectionLabel(isFr ? 'CONFIGURATION' : 'CONFIGURATION'),
            const SizedBox(height: 10),

            _AccountMenuTile(
              icon: Icons.workspace_premium,
              accentColor: Colors.amberAccent,
              title: isFr ? 'Mon abonnement' : 'My subscription',
              subtitle: _subscriptionTierLabel(user, isFr),
              subtitleColor: user.isSubscriber ? Colors.greenAccent : Colors.white60,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
              ),
            ),
            const SizedBox(height: 10),

            _AccountMenuTile(
              icon: Icons.sports_mma,
              accentColor: Colors.orangeAccent,
              title: isFr ? 'Disponibilité pour les duels' : 'Duel availability',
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
              title: isFr ? 'Configuration de mon kayak' : 'Kayak customization',
              subtitle: isFr
                  ? 'Couleurs de coque, pale, motif et aura'
                  : 'Hull, blade colors, pattern & glow',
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
              title: isFr ? 'Lignes d\'eau & Régate' : 'Water lanes & Regatta',
              subtitle: regattaPrefs.showAllLanes
                  ? (isFr ? 'Toutes les lignes affichées' : 'Showing all lanes')
                  : (isFr ? 'Lignes autour de moi (actifs)' : 'Lanes around me (active)'),
              onTap: () => showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => const RegattaSettingsSheet(),
              ),
            ),

            const SizedBox(height: 24),
            _sectionLabel(isFr ? 'PERFORMANCES' : 'PERFORMANCE'),
            const SizedBox(height: 10),

            _AccountMenuTile(
              icon: Icons.leaderboard,
              accentColor: Colors.amberAccent,
              title: isFr ? 'Mon classement' : 'My ranking',
              subtitle: isFr
                  ? '${user.league.badgeEmoji} Ligue ${user.league.displayName} • ${user.leaguePoints} pts'
                  : '${user.league.badgeEmoji} ${user.league.displayName} League • ${user.leaguePoints} pts',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const LeaderboardScreen()),
              ),
            ),
            const SizedBox(height: 10),

            _AccountMenuTile(
              icon: Icons.bar_chart,
              accentColor: Colors.greenAccent,
              title: isFr ? 'Mes statistiques' : 'My statistics',
              subtitle: isFr
                  ? '${user.totalRaces} course${user.totalRaces > 1 ? 's' : ''} • ${user.totalWins} victoire${user.totalWins > 1 ? 's' : ''}'
                  : '${user.totalRaces} race${user.totalRaces > 1 ? 's' : ''} • ${user.totalWins} win${user.totalWins > 1 ? 's' : ''}',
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
                side: const BorderSide(color: Colors.redAccent),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.logout, size: 18),
              label: Text(
                isFr ? 'SE DÉCONNECTER' : 'LOG OUT',
                style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.8),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _subscriptionTierLabel(UserProfile user, bool isFr) {
    final tier = user.subscriptionTier.toLowerCase().trim();
    if (tier == 'club_elite' || tier == 'premium' || tier == 'pro' || tier == 'elite_pro') {
      return isFr ? 'Club / Élite (8,99 €/m)' : 'Club / Elite (€8.99/mo)';
    }
    if (tier == 'competitor' || tier == 'intermediate' || tier == 'standard' || tier == 'club') {
      return isFr ? 'Compétiteur (5,99 €/m)' : 'Competitor (€5.99/mo)';
    }
    return isFr ? 'Découverte (Gratuit)' : 'Discovery (Free)';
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

  Widget _buildHeaderCard(UserProfile user, bool isFr) {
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
                              ? (isFr ? 'Abonné' : 'Subscriber')
                              : (isFr ? 'Gratuit' : 'Free'),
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
              _MiniStat(label: isFr ? 'Points' : 'Points', value: '${user.leaguePoints}'),
              _MiniStat(label: isFr ? 'Courses' : 'Races', value: '${user.totalRaces}'),
              _MiniStat(label: isFr ? 'Victoires' : 'Wins', value: '${user.totalWins}'),
              _MiniStat(label: 'Duels', value: '${user.duelsWon}V-${user.duelsLost}D'),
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
