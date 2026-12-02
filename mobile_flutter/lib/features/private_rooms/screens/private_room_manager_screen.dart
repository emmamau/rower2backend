import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../../ble/widgets/ble_scanner_sheet.dart';
import '../../race/controllers/race_controller.dart';
import '../../race/screens/race_screen.dart';
import '../models/private_room_models.dart';
import '../widgets/create_room_tab.dart';
import '../widgets/my_rooms_duels_tabs.dart';
import '../widgets/share_manage_room_tab.dart';

class PrivateRoomManagerScreen extends ConsumerStatefulWidget {
  final int initialTabIndex;

  const PrivateRoomManagerScreen({
    super.key,
    this.initialTabIndex = 0,
  });

  @override
  ConsumerState<PrivateRoomManagerScreen> createState() => _PrivateRoomManagerScreenState();
}

class _PrivateRoomManagerScreenState extends ConsumerState<PrivateRoomManagerScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  RoomCreationQuotaInfo _quota = const RoomCreationQuotaInfo();
  bool _isLoadingQuota = false;

  PrivateRoomSummary? _activeRoom;
  List<PrivateRoomSummary> _myRooms = [];
  bool _isLoadingRooms = false;

  List<DuelChallengeModel> _duels = [];
  bool _isLoadingDuels = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 3),
    );
    final initialUser = ref.read(authControllerProvider).valueOrNull;
    if (initialUser != null) {
      _quota = RoomCreationQuotaInfo.fromJson({
        'isUserAdmin': initialUser.isAdmin,
        'tier': initialUser.isAdmin
            ? 'admin'
            : (initialUser.isSubscriber && (initialUser.subscriptionTier.isEmpty || initialUser.subscriptionTier == 'free')
                ? 'competitor'
                : initialUser.subscriptionTier),
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshAll();
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _refreshAll() async {
    await Future.wait([
      _loadQuota(),
      _loadMyRooms(),
      _loadMyDuels(),
    ]);
  }

  Future<void> _loadQuota() async {
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) return;
    setState(() => _isLoadingQuota = true);
    try {
      final res = await ref.read(apiClientProvider).getRoomCreationLimits(
            hostUserId: user.id,
            deviceToken: user.deviceToken,
          );
      if (mounted && res.data is Map) {
        setState(() {
          _quota = RoomCreationQuotaInfo.fromJson(Map<String, dynamic>.from(res.data as Map));
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isLoadingQuota = false);
    }
  }

  Future<void> _loadMyRooms() async {
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) return;
    setState(() => _isLoadingRooms = true);
    try {
      final res = await ref.read(apiClientProvider).listPrivateRaces(hostUserId: user.id);
      final list = <PrivateRoomSummary>[];
      if (res.data is Map && res.data['races'] is List) {
        for (final item in res.data['races'] as List) {
          if (item is Map) {
            list.add(PrivateRoomSummary.fromJson(Map<String, dynamic>.from(item)));
          }
        }
      }
      if (mounted) {
        setState(() => _myRooms = list);
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isLoadingRooms = false);
    }
  }

  Future<void> _loadMyDuels() async {
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) return;
    setState(() => _isLoadingDuels = true);
    try {
      final res = await ref.read(apiClientProvider).getMyDuelChallenges(user.id);
      final list = <DuelChallengeModel>[];
      if (res.data is Map) {
        final data = res.data as Map;
        for (final key in ['received', 'sent', 'history', 'challenges']) {
          if (data[key] is List) {
            for (final item in data[key] as List) {
              if (item is Map) {
                final model = DuelChallengeModel.fromJson(Map<String, dynamic>.from(item));
                if (!list.any((e) => e.id == model.id)) {
                  list.add(model);
                }
              }
            }
          }
        }
      }
      if (mounted) {
        setState(() => _duels = list);
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isLoadingDuels = false);
    }
  }

  Future<bool> _ensureBleConnected() async {
    final bleService = ref.read(bleFtmsServiceProvider);
    if (bleService.currentStatus == BleConnectionStatus.connected) return true;
    await BleScannerSheet.show(context);
    if (!mounted) return false;
    return bleService.currentStatus == BleConnectionStatus.connected;
  }

  Future<void> _enterRoom(PrivateRoomSummary room, UserProfile user) async {
    if (!await _ensureBleConnected()) return;
    if (!mounted) return;

    final isFr = ref.read(i18nProvider) == 'fr';
    try {
      final devToken = await ref.read(authControllerProvider.notifier).ensureDeviceToken(
            guestName: user.displayPseudo,
          );
      final codeOrPin = room.code.isNotEmpty
          ? room.code
          : (room.pinCode.isNotEmpty ? room.pinCode : room.id);

      final res = await ref.read(apiClientProvider).joinRoom(
            code: codeOrPin,
            userId: user.id,
            userName: user.displayPseudo,
            deviceToken: devToken.isNotEmpty ? devToken : user.deviceToken,
            ready: false,
          );

      if (!mounted) return;
      final payload = res.data is Map
          ? Map<String, dynamic>.from(res.data as Map)
          : Map<String, dynamic>.from(room.rawJson);
      payload['userId'] = payload['userId'] ?? user.id;

      ref.read(raceControllerProvider.notifier).setupFromPrivateRoom(payload);
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => RaceScreen(
            mode: RaceEntryMode.privateRoom,
            roomId: room.id.isNotEmpty ? room.id : codeOrPin,
            targetDistance: room.targetDistance.toDouble(),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isFr ? 'Impossible d\'entrer dans le salon : $e' : 'Unable to enter room: $e',
          ),
          backgroundColor: AppColors.red,
        ),
      );
    }
  }

  Future<void> _enterDuelChallenge(DuelChallengeModel duel, UserProfile user) async {
    final identifier = duel.roomCode ?? duel.pinCode ?? duel.raceId;
    if (identifier == null || identifier.isEmpty) return;
    if (!await _ensureBleConnected()) return;
    if (!mounted) return;

    try {
      final devToken = await ref.read(authControllerProvider.notifier).ensureDeviceToken(
            guestName: user.displayPseudo,
          );
      final res = await ref.read(apiClientProvider).joinRoom(
            code: identifier,
            userId: user.id,
            userName: user.displayPseudo,
            deviceToken: devToken.isNotEmpty ? devToken : user.deviceToken,
            ready: false,
          );
      if (!mounted) return;
      if (res.data is Map) {
        final payload = Map<String, dynamic>.from(res.data as Map);
        payload['userId'] = payload['userId'] ?? user.id;
        ref.read(raceControllerProvider.notifier).setupFromPrivateRoom(payload);
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => RaceScreen(
              mode: RaceEntryMode.privateRoom,
              roomId: duel.raceId ?? identifier,
              targetDistance: duel.targetDistance.toDouble(),
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString()), backgroundColor: AppColors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFr = ref.watch(i18nProvider) == 'fr';
    final user = ref.watch(authControllerProvider).valueOrNull;

    if (user == null) {
      return Scaffold(
        backgroundColor: const Color(0xFF0F141E),
        appBar: AppBar(
          backgroundColor: const Color(0xFF141A28),
          title: Text(isFr ? 'SALONS PRIVÉS' : 'PRIVATE ROOMS'),
        ),
        body: Center(
          child: Text(
            isFr ? 'Veuillez vous connecter.' : 'Please log in.',
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFF0F141E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF141A28),
        title: Text(isFr ? 'SALONS PRIVÉS' : 'PRIVATE ROOMS'),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          indicatorColor: AppColors.cyan,
          labelColor: AppColors.cyan,
          unselectedLabelColor: Colors.white60,
          tabs: [
            Tab(icon: const Icon(Icons.add_circle_outline, size: 18), text: isFr ? 'Créer' : 'Create'),
            Tab(icon: const Icon(Icons.share, size: 18), text: isFr ? 'Partager' : 'Share'),
            Tab(
              icon: const Icon(Icons.list_alt, size: 18),
              text: isFr ? 'Mes Salons (${_myRooms.length})' : 'My Rooms (${_myRooms.length})',
            ),
            Tab(
              icon: const Icon(Icons.sports_mma, size: 18),
              text: 'Duels (${_duels.length})',
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          CreateRoomTab(
            user: user,
            quota: _quota,
            isLoadingQuota: _isLoadingQuota,
            onRefreshQuota: _loadQuota,
            onRoomCreated: (room) {
              setState(() => _activeRoom = room);
              _loadQuota();
              _loadMyRooms();
              if (room.isSolo || room.isBotDuel) {
                _enterRoom(room, user);
              } else {
                _tabController.animateTo(1);
              }
            },
            onDuelCreated: (msg) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(msg), backgroundColor: AppColors.green),
              );
              _loadMyDuels();
              _tabController.animateTo(3);
            },
          ),
          ShareManageRoomTab(
            user: user,
            activeRoom: _activeRoom,
            onRoomUpdated: (updated) {
              setState(() => _activeRoom = updated);
              _loadMyRooms();
            },
            onRoomClosed: () {
              setState(() => _activeRoom = null);
              _loadQuota();
              _loadMyRooms();
              _tabController.animateTo(2);
            },
            onJoinRegatta: (room) => _enterRoom(room, user),
          ),
          MyRoomsTab(
            user: user,
            rooms: _myRooms,
            isLoading: _isLoadingRooms,
            onRefresh: _loadMyRooms,
            onSelectRoom: (room) {
              setState(() => _activeRoom = room);
              _tabController.animateTo(1);
            },
            onEnterRoom: (room) => _enterRoom(room, user),
          ),
          DuelsTab(
            user: user,
            challenges: _duels,
            isLoading: _isLoadingDuels,
            onRefresh: _loadMyDuels,
            onEnterDuel: (c) => _enterDuelChallenge(c, user),
          ),
        ],
      ),
    );
  }
}
