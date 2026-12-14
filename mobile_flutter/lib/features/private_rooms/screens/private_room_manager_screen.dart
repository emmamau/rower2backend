import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/orientation_helper.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../../auth/widgets/claim_code_modal.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../../ble/services/garmin_pairing_service.dart';
import '../../ble/widgets/ble_scanner_sheet.dart';
import '../../ble/widgets/ble_status_button.dart';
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

  List<DuelChallengeModel> _receivedDuels = [];
  List<DuelChallengeModel> _sentDuels = [];
  bool _isLoadingDuels = false;

  @override
  void initState() {
    super.initState();
    OrientationHelper.enterFlexibleModal();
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
    OrientationHelper.exitFlexibleModal();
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
      final res = await ref.read(apiClientProvider).listPrivateRaces(
            userId: user.id,
            activeOnly: true,
          );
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
      final received = <DuelChallengeModel>[];
      final sent = <DuelChallengeModel>[];
      if (res.data is Map) {
        final data = res.data as Map;
        if (data['received'] is List) {
          for (final item in data['received'] as List) {
            if (item is Map) {
              final model = DuelChallengeModel.fromJson(Map<String, dynamic>.from(item));
              if (!received.any((e) => e.id == model.id)) {
                received.add(model);
              }
            }
          }
        }
        if (data['sent'] is List) {
          for (final item in data['sent'] as List) {
            if (item is Map) {
              final model = DuelChallengeModel.fromJson(Map<String, dynamic>.from(item));
              if (!sent.any((e) => e.id == model.id)) {
                sent.add(model);
              }
            }
          }
        }
        // Fallback compatibilité si un endpoint legacy renvoie une liste globale "challenges"
        if (received.isEmpty && sent.isEmpty && data['challenges'] is List) {
          final uid = user.id.trim().toLowerCase();
          final login = user.login.trim().toLowerCase();
          for (final item in data['challenges'] as List) {
            if (item is Map) {
              final model = DuelChallengeModel.fromJson(Map<String, dynamic>.from(item));
              final isChallenger = (model.challengerId.isNotEmpty && model.challengerId.toLowerCase() == uid) ||
                  (model.challengerLogin.isNotEmpty && login.isNotEmpty && model.challengerLogin.toLowerCase() == login);
              final target = isChallenger ? sent : received;
              if (!target.any((e) => e.id == model.id)) {
                target.add(model);
              }
            }
          }
        }
      }
      if (mounted) {
        setState(() {
          _receivedDuels = received;
          _sentDuels = sent;
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isLoadingDuels = false);
    }
  }

  Future<bool> _ensureBleConnected() async {
    final authNotifier = ref.read(authControllerProvider.notifier);
    final user = ref.read(authControllerProvider).valueOrNull;
    final canUseTestMode =
        authNotifier.isAuthenticatedMember && (user?.canUseVirtualRower ?? false);
    final bleService = ref.read(bleFtmsServiceProvider);
    final garminPaired = ref.read(garminPairingProvider).isPaired;
    if (!canUseTestMode && bleService.isVirtualRower) {
      await bleService.disconnect();
    }
    if (bleService.isHardwareReady(allowTestMode: canUseTestMode) || garminPaired) {
      return true;
    }
    final i18n = ref.read(i18nProvider.notifier);
    final confirmed = await BleScannerSheet.show(
      context,
      requireValidationToEnter: true,
      enterButtonLabel: i18n.t('ble_enter_room_cta'),
    );
    if (!mounted) return false;
    return confirmed == true &&
        (bleService.isHardwareReady(allowTestMode: canUseTestMode) ||
            ref.read(garminPairingProvider).isPaired);
  }

  Future<void> _openJoinWithPin(UserProfile user) async {
    final result = await ClaimCodeModal.showWithResult(context);
    if (result == null || !mounted) return;

    await _loadMyRooms();
    await _loadMyDuels();
    if (!mounted) return;

    if (!result.isImmediate || result.openWaitingList) {
      _tabController.animateTo(2);
      final i18n = ref.read(i18nProvider.notifier);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(i18n.t('auth_claim_scheduled_added_title')),
          backgroundColor: AppColors.cyan,
        ),
      );
      return;
    }

    if (!await _ensureBleConnected()) return;
    if (!mounted) return;

    ref.read(raceControllerProvider.notifier).setupFromPrivateRoom(result.payload);
    final target = result.targetDistance > 0 ? result.targetDistance.toDouble() : 2000.0;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RaceScreen(
          mode: RaceEntryMode.privateRoom,
          roomId: result.roomId.isNotEmpty ? result.roomId : 'salon',
          targetDistance: target,
        ),
      ),
    );
  }

  Future<void> _enterRoom(PrivateRoomSummary room, UserProfile user) async {
    if (!await _ensureBleConnected()) return;
    if (!mounted) return;

    final i18n = ref.read(i18nProvider.notifier);
    try {
      final authNotifier = ref.read(authControllerProvider.notifier);
      final canUseTestMode =
          authNotifier.isAuthenticatedMember && (user.canUseVirtualRower);
      final bleReady = ref
          .read(bleFtmsServiceProvider)
          .isHardwareReady(allowTestMode: canUseTestMode);
      final devToken = bleReady
          ? await authNotifier.ensureDeviceToken(
              guestName: user.displayPseudo,
            )
          : '';
      final codeOrPin = room.code.isNotEmpty
          ? room.code
          : (room.pinCode.isNotEmpty ? room.pinCode : room.id);

      final res = await ref.read(apiClientProvider).joinRoom(
            code: codeOrPin,
            userId: user.id,
            userName: user.displayPseudo,
            deviceToken: bleReady && devToken.isNotEmpty ? devToken : null,
            openOnly: !bleReady,
            ready: false,
          );

      if (!mounted) return;
      final payload = res.data is Map
          ? Map<String, dynamic>.from(res.data as Map)
          : Map<String, dynamic>.from(room.rawJson);
      payload['userId'] = payload['userId'] ?? user.id;
      payload['pinCode'] = payload['pinCode'] ?? room.pinCode;
      payload['code'] = payload['code'] ?? room.code;
      payload['maxParticipants'] = payload['maxParticipants'] ?? room.maxParticipants;
      payload['targetDistance'] = payload['targetDistance'] ?? room.targetDistance;
      payload['startMode'] = payload['startMode'] ?? room.startMode;
      if (room.scheduledStartTime != null && room.scheduledStartTime!.isNotEmpty) {
        payload['scheduledStartTime'] ??= room.scheduledStartTime;
      }
      if (room.hostUserId.isNotEmpty) {
        payload['hostUserId'] ??= room.hostUserId;
        if (room.hostUserId.toLowerCase() == user.id.toLowerCase()) {
          payload['isOrganizer'] = true;
        }
      }
      payload['gameMode'] = payload['gameMode'] ?? room.gameMode;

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
            i18n.t('room_mgr_unable_enter', {'error': e}),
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
      final authNotifier = ref.read(authControllerProvider.notifier);
      final canUseTestMode =
          authNotifier.isAuthenticatedMember && (user.canUseVirtualRower);
      final bleReady = ref
          .read(bleFtmsServiceProvider)
          .isHardwareReady(allowTestMode: canUseTestMode);
      final devToken = bleReady
          ? await authNotifier.ensureDeviceToken(
              guestName: user.displayPseudo,
            )
          : '';
      final res = await ref.read(apiClientProvider).joinRoom(
            code: identifier,
            userId: user.id,
            userName: user.displayPseudo,
            deviceToken: bleReady && devToken.isNotEmpty ? devToken : null,
            openOnly: !bleReady,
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
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final user = ref.watch(authControllerProvider).valueOrNull;

    if (user == null) {
      return Scaffold(
        backgroundColor: const Color(0xFF0F141E),
        appBar: AppBar(
          backgroundColor: const Color(0xFF141A28),
          title: Text(i18n.t('room_mgr_title')),
          actions: const [
            Padding(
              padding: EdgeInsets.only(right: 8),
              child: Center(
                child: BleStatusButton(
                  variant: BleStatusButtonVariant.compactBar,
                ),
              ),
            ),
          ],
        ),
        body: Center(
          child: Text(
            i18n.t('room_mgr_please_login'),
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      );
    }

    final pendingReceivedDuels = DuelChallengeModel.filterPending(_receivedDuels);
    final activeCreatedDuelsCount = DuelChallengeModel.filterActive(_sentDuels).length;

    final isCompactLandscape = MediaQuery.of(context).size.height < 520;
    final tabDefs = [
      (Icons.add_circle_outline, i18n.t('room_mgr_tab_create'), 0),
      (Icons.share, i18n.t('room_mgr_tab_share'), 0),
      (Icons.list_alt, i18n.t('room_mgr_tab_my_rooms', {'count': _myRooms.length}), 0),
      (Icons.sports_mma, i18n.t('room_mgr_tab_duels_label'), pendingReceivedDuels.length),
    ];

    Widget buildTabBadge(int count) {
      if (count <= 0) return const SizedBox.shrink();
      return Container(
        margin: const EdgeInsets.only(left: 6),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: AppColors.red,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          '$count',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.w800,
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFF0F141E),
      appBar: isCompactLandscape
          ? AppBar(
              backgroundColor: const Color(0xFF141A28),
              toolbarHeight: 48,
              titleSpacing: 0,
              actions: [
                IconButton(
                  icon: const Icon(Icons.pin_rounded, color: AppColors.cyan),
                  tooltip: i18n.t('room_mgr_join_pin_tooltip'),
                  onPressed: () => _openJoinWithPin(user),
                ),
                const Padding(
                  padding: EdgeInsets.only(right: 8),
                  child: Center(
                    child: BleStatusButton(
                      variant: BleStatusButtonVariant.compactBar,
                    ),
                  ),
                ),
              ],
              title: Row(
                children: [
                  Text(
                    i18n.t('room_mgr_title'),
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TabBar(
                      controller: _tabController,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      dividerColor: Colors.transparent,
                      indicatorColor: AppColors.cyan,
                      labelColor: AppColors.cyan,
                      unselectedLabelColor: Colors.white60,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 10),
                      tabs: [
                        for (final t in tabDefs)
                          Tab(
                            height: 44,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(t.$1, size: 16),
                                const SizedBox(width: 6),
                                Text(t.$2, style: const TextStyle(fontSize: 12.5)),
                                buildTabBadge(t.$3),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            )
          : AppBar(
              backgroundColor: const Color(0xFF141A28),
              title: Text(i18n.t('room_mgr_title')),
              actions: [
                IconButton(
                  icon: const Icon(Icons.pin_rounded, color: AppColors.cyan),
                  tooltip: i18n.t('room_mgr_join_pin_tooltip'),
                  onPressed: () => _openJoinWithPin(user),
                ),
                const Padding(
                  padding: EdgeInsets.only(right: 8),
                  child: Center(
                    child: BleStatusButton(
                      variant: BleStatusButtonVariant.compactBar,
                    ),
                  ),
                ),
              ],
              bottom: TabBar(
                controller: _tabController,
                isScrollable: true,
                indicatorColor: AppColors.cyan,
                labelColor: AppColors.cyan,
                unselectedLabelColor: Colors.white60,
                tabs: [
                  for (final t in tabDefs)
                    Tab(
                      icon: Icon(t.$1, size: 18),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(t.$2),
                          buildTabBadge(t.$3),
                        ],
                      ),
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
            onJoinWithPin: () => _openJoinWithPin(user),
          ),
          DuelsTab(
            user: user,
            pendingReceivedChallenges: pendingReceivedDuels,
            activeCreatedDuelsCount: activeCreatedDuelsCount,
            isLoading: _isLoadingDuels,
            onRefresh: () async {
              await Future.wait([_loadMyDuels(), _loadMyRooms()]);
            },
            onEnterDuel: (c) => _enterDuelChallenge(c, user),
            onViewMyRooms: () => _tabController.animateTo(2),
          ),
        ],
      ),
    );
  }
}
