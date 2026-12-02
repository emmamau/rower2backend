import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/utils/web_launcher.dart';
import '../../../core/widgets/rower_race_logo.dart';
import '../../account/screens/account_screen.dart';
import '../../account/screens/subscription_screen.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../../auth/widgets/kayak_customizer_modal.dart';
import '../../auth/widgets/login_modal.dart';
import '../../auth/widgets/claim_code_modal.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../../ble/widgets/ble_scanner_sheet.dart';
import '../../race/controllers/race_controller.dart';
import '../../race/screens/race_screen.dart';
import '../../race/services/offline_history_service.dart';
import '../../race/widgets/offline_history_sheet.dart';
import '../../private_rooms/screens/private_room_manager_screen.dart';

/// Écran d'accueil mobile épuré offrant 3 accès directs et l'état en direct du rameur BLE.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _isJoiningPublic = false;

  void _showBleScanner() {
    BleScannerSheet.show(context);
  }

  Future<bool> _ensureAuthenticated() async {
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user != null) return true;
    await LoginModal.show(context);
    if (!mounted) return false;
    return ref.read(authControllerProvider).valueOrNull != null;
  }

  Future<bool> _ensureBleConnected() async {
    final bleService = ref.read(bleFtmsServiceProvider);
    if (bleService.currentStatus == BleConnectionStatus.connected) return true;
    await BleScannerSheet.show(context);
    if (!mounted) return false;
    return bleService.currentStatus == BleConnectionStatus.connected;
  }

  Future<void> _openCreatePrivateRoom() async {
    if (!await _ensureAuthenticated()) return;
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const PrivateRoomManagerScreen(initialTabIndex: 0),
      ),
    );
  }

  Future<void> _showPrivateRoomPin() async {
    if (!await _ensureAuthenticated()) return;
    if (!await _ensureBleConnected()) return;
    if (!mounted) return;

    final result = await ClaimCodeModal.show(context);
    if (result != null && mounted) {
      ref.read(raceControllerProvider.notifier).setupFromPrivateRoom(result);
      final roomId = result['raceId']?.toString() ?? result['id']?.toString() ?? 'salon';
      final target = result['targetDistance'] is num
          ? (result['targetDistance'] as num).toDouble()
          : 2000.0;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => RaceScreen(
            mode: RaceEntryMode.privateRoom,
            roomId: roomId,
            targetDistance: target,
          ),
        ),
      );
    }
  }

  Future<void> _joinPublicRace() async {
    if (_isJoiningPublic) return;
    if (!await _ensureAuthenticated()) return;
    if (!mounted) return;

    setState(() => _isJoiningPublic = true);
    try {
      await ref.read(raceControllerProvider.notifier).joinPublicRace();
      if (!mounted) return;
      final raceState = ref.read(raceControllerProvider);
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => RaceScreen(
            mode: RaceEntryMode.publicRace,
            roomId: raceState.raceId,
            targetDistance: raceState.targetDistance.toDouble(),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      String msg = e.toString().replaceAll('Exception:', '').trim();
      if (e is DioException) {
        final data = e.response?.data;
        if (data is Map && (data['message'] ?? data['error']) != null) {
          msg = (data['message'] ?? data['error']).toString();
        } else {
          msg = ref.read(i18nProvider) == 'fr'
              ? 'Impossible de rejoindre la course publique.'
              : 'Unable to join public race.';
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) setState(() => _isJoiningPublic = false);
    }
  }

  Future<void> _joinOfflineCockpit() async {
    if (!await _ensureBleConnected()) return;
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => const RaceScreen(
          mode: RaceEntryMode.offlineSolo,
          roomId: 'offline_solo',
          targetDistance: 0.0,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authControllerProvider);
    final bleStatusAsync = ref.watch(bleConnectionStatusProvider);
    final bleDeviceName = ref.watch(connectedDeviceNameProvider);
    final currentLang = ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);

    final isBleConnected = bleStatusAsync.valueOrNull == BleConnectionStatus.connected;

    return Scaffold(
      backgroundColor: const Color(0xFF0F141E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF141A28),
        elevation: 0,
        title: const RowerRaceLogo(size: 32, fontSize: 18),
        actions: [
          // Sélecteur de langue (FR / EN)
          IconButton(
            tooltip: i18n.t('language'),
            icon: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white24),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                currentLang.toUpperCase(),
                style: const TextStyle(
                  color: Colors.cyanAccent,
                  fontWeight: FontWeight.bold,
                  fontSize: 11,
                ),
              ),
            ),
            onPressed: () {
              final nextLang = currentLang == 'fr' ? 'en' : 'fr';
              ref.read(i18nProvider.notifier).setLanguage(nextLang);
            },
          ),
          // Bouton BLE Status
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: InkWell(
              onTap: _showBleScanner,
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isBleConnected
                      ? Colors.greenAccent.withOpacity(0.15)
                      : Colors.redAccent.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isBleConnected ? Colors.greenAccent : Colors.redAccent,
                    width: 1.2,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isBleConnected ? Icons.bluetooth_connected : Icons.bluetooth_disabled,
                      color: isBleConnected ? Colors.greenAccent : Colors.redAccent,
                      size: 16,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isBleConnected
                          ? (bleDeviceName ?? (currentLang == 'fr' ? 'Rameur' : 'Rower'))
                          : i18n.t('ble_disconnected'),
                      style: TextStyle(
                        color: isBleConnected ? Colors.greenAccent : Colors.redAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Bannière Utilisateur minimale (Pseudo + Connexion/Déconnexion)
              _buildUserBanner(context, authState),
              const SizedBox(height: 24),

              // Avertissement BLE si non connecté
              if (!isBleConnected) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.amber.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.amberAccent.withOpacity(0.4)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline, color: Colors.amberAccent, size: 24),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          currentLang == 'fr'
                              ? 'Connectez votre rameur Bluetooth FTMS pour démarrer une régate ou une séance.'
                              : 'Connect your Bluetooth FTMS rower to start a regatta or workout.',
                          style: TextStyle(color: Colors.amber.shade100, fontSize: 13),
                        ),
                      ),
                      TextButton(
                        onPressed: _showBleScanner,
                        child: Text(
                          currentLang == 'fr' ? 'SCANNER' : 'SCAN',
                          style: const TextStyle(
                            color: Colors.cyanAccent,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
              ],

              Text(
                currentLang == 'fr' ? 'MODES DE COURSE' : 'RACE MODES',
                style: const TextStyle(
                  color: Colors.white54,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 12),

              // Carte 1 : Course Publique
              _ActionCard(
                title: currentLang == 'fr' ? 'COURSE PUBLIQUE' : 'PUBLIC RACE',
                subtitle: currentLang == 'fr'
                    ? 'Rejoignez la prochaine régate publique multijoueur en direct (lignes d\'eau & cockpit).'
                    : 'Join the next live multiplayer public regatta (lanes & cockpit).',
                icon: Icons.flash_on,
                accentColor: Colors.cyanAccent,
                isLoading: _isJoiningPublic,
                onTap: _joinPublicRace,
              ),
              const SizedBox(height: 14),

              // Carte 2 : Rejoindre un Salon Privé (Code PIN)
              _ActionCard(
                title: currentLang == 'fr'
                    ? 'REJOINDRE UN SALON PRIVÉ (CODE PIN)'
                    : 'JOIN PRIVATE ROOM (PIN CODE)',
                subtitle: currentLang == 'fr'
                    ? 'Saisissez le code PIN d\'un salon existant pour rejoindre la régate.'
                    : 'Enter the PIN code of an existing room to join the regatta.',
                icon: Icons.vpn_key,
                accentColor: Colors.purpleAccent,
                onTap: _showPrivateRoomPin,
              ),
              const SizedBox(height: 14),

              // Carte 3 : Créer un Salon Privé (Solo, Duel Bot, Duel 1v1, Multi)
              _ActionCard(
                title: currentLang == 'fr'
                    ? 'CRÉER UN SALON PRIVÉ'
                    : 'CREATE PRIVATE ROOM',
                subtitle: currentLang == 'fr'
                    ? 'Solo, Duel Bot, Duel 1v1 ou Multi-joueurs : créez, planifiez et partagez votre régate.'
                    : 'Solo, Bot Duel, 1v1 Duel or Multi-player: create, schedule and share your regatta.',
                icon: Icons.add_circle_outline,
                accentColor: Colors.tealAccent,
                onTap: _openCreatePrivateRoom,
              ),
              const SizedBox(height: 14),

              // Carte 3 : Mode Hors-Ligne (Cockpit)
              _ActionCard(
                title: currentLang == 'fr' ? 'MODE HORS-LIGNE (COCKPIT)' : 'OFFLINE MODE (COCKPIT)',
                subtitle: currentLang == 'fr'
                    ? '100% local sans compte ni réseau : Watts, SPM, Allure /500m et distance libre.'
                    : '100% local, no account or network needed: Watts, SPM, 500m pace, and open distance.',
                icon: Icons.speed,
                accentColor: Colors.amberAccent,
                onTap: _joinOfflineCockpit,
              ),
              const SizedBox(height: 10),
              // Accès rapide à l'historique des séances hors-ligne
              Consumer(
                builder: (ctx, ref, _) {
                  final count = ref.watch(offlineHistoryProvider).length;
                  return OutlinedButton.icon(
                    onPressed: () => showOfflineHistorySheet(context),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.amberAccent,
                      side: BorderSide(color: Colors.amberAccent.withOpacity(0.4)),
                      backgroundColor: const Color(0xFF141A28),
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.history, size: 18),
                    label: Text(
                      currentLang == 'fr'
                          ? 'HISTORIQUE HORS-LIGNE ($count)'
                          : 'OFFLINE HISTORY ($count)',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 24),

              Text(
                currentLang == 'fr' ? 'COMPTE, SALONS & STATS' : 'ACCOUNT, ROOMS & STATS',
                style: const TextStyle(
                  color: Colors.white54,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 12),

              // Carte 4 : Abonnement & Offres (3 offres identiques au frontweb)
              _ActionCard(
                title: currentLang == 'fr'
                    ? 'ABONNEMENT & OFFRES'
                    : 'SUBSCRIPTION & PLANS',
                subtitle: _subscriptionCardSubtitle(
                  authState.valueOrNull,
                  currentLang == 'fr',
                ),
                icon: Icons.workspace_premium,
                accentColor: Colors.amberAccent,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
                ),
              ),
              const SizedBox(height: 14),

              // Carte 5 : Plateforme Web (Compte, Salon privé, Statistiques, Classements)
              _ActionCard(
                title: currentLang == 'fr'
                    ? 'PLATEFORME WEB (ROWERRACE.COM)'
                    : 'WEB PLATFORM (ROWERRACE.COM)',
                subtitle: currentLang == 'fr'
                    ? 'Créer un compte, créer un salon privé, consulter vos statistiques et les classements.'
                    : 'Create an account, create a private room, view your stats and leaderboards.',
                icon: Icons.language,
                accentColor: Colors.greenAccent,
                trailingIcon: Icons.open_in_new,
                onTap: () => openWebPlatform(context, lang: currentLang),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _subscriptionCardSubtitle(UserProfile? user, bool isFr) {
    if (user == null) {
      return isFr
          ? 'Découverte (0 €), Compétiteur (5,99 €/m) et Club / Élite (8,99 €/m).'
          : 'Discovery (€0), Competitor (€5.99/mo) and Club / Elite (€8.99/mo).';
    }
    final tier = user.subscriptionTier.toLowerCase().trim();
    if (tier == 'club_elite' || tier == 'premium' || tier == 'pro' || tier == 'elite_pro') {
      return isFr
          ? 'Offre actuelle : Club / Élite (8,99 €/m) • Gérer ou comparer les offres.'
          : 'Current plan: Club / Elite (€8.99/mo) • Manage or compare plans.';
    }
    if (tier == 'competitor' || tier == 'intermediate' || tier == 'standard' || tier == 'club') {
      return isFr
          ? 'Offre actuelle : Compétiteur (5,99 €/m) • Changer ou gérer votre offre.'
          : 'Current plan: Competitor (€5.99/mo) • Change or manage your plan.';
    }
    return isFr
        ? 'Offre actuelle : Découverte (0 €) • Passez à Compétiteur ou Club / Élite.'
        : 'Current plan: Discovery (€0) • Upgrade to Competitor or Club / Elite.';
  }

  Widget _buildUserBanner(BuildContext context, AsyncValue<UserProfile?> authAsync) {
    final currentLang = ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final user = authAsync.valueOrNull;
    final isLoggedIn = user != null;
    final displayName = user?.displayPseudo ??
        (currentLang == 'fr' ? 'Non connecté' : 'Not logged in');

    return Material(
      color: const Color(0xFF141A28),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: isLoggedIn
            ? () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AccountScreen()),
                )
            : () => LoginModal.show(context),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isLoggedIn ? Colors.cyanAccent.withOpacity(0.25) : Colors.white10,
            ),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: (isLoggedIn ? Colors.cyanAccent : Colors.grey).withOpacity(0.2),
                child: Icon(
                  isLoggedIn ? Icons.person : Icons.person_outline,
                  color: isLoggedIn ? Colors.cyanAccent : Colors.white54,
                  size: 26,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isLoggedIn
                          ? (currentLang == 'fr'
                              ? 'Mon compte • Duels, Kayak, Stats'
                              : 'My account • Duels, Kayak, Stats')
                          : (currentLang == 'fr'
                              ? 'Connexion requise pour les courses en ligne'
                              : 'Login required for online races'),
                      style: TextStyle(
                        color: isLoggedIn ? Colors.cyanAccent.withOpacity(0.85) : Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (isLoggedIn) ...[
                IconButton(
                  tooltip: currentLang == 'fr' ? 'Personnaliser mon kayak' : 'Customize my kayak',
                  onPressed: () => KayakCustomizerModal.show(context),
                  icon: const Icon(Icons.kayaking, color: Colors.cyanAccent),
                ),
                const Icon(Icons.chevron_right, color: Colors.white54),
              ] else
                OutlinedButton(
                  onPressed: () => LoginModal.show(context),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.cyanAccent),
                    foregroundColor: Colors.cyanAccent,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: Text(
                    i18n.t('login').toUpperCase(),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accentColor;
  final VoidCallback onTap;
  final bool isLoading;
  final IconData trailingIcon;

  const _ActionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
    required this.onTap,
    this.isLoading = false,
    this.trailingIcon = Icons.arrow_forward_ios,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: isLoading ? null : onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFF141A28),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: accentColor.withOpacity(0.3), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: accentColor.withOpacity(0.04),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: accentColor.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: accentColor, size: 28),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (isLoading)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: accentColor),
              )
            else
              Icon(trailingIcon, color: Colors.white38, size: 16),
          ],
        ),
      ),
    );
  }
}
