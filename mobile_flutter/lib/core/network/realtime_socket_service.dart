import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../config/app_config.dart';
import '../storage/secure_storage_service.dart';
import 'clock_sync_utils.dart';
import '../../features/race/models/live_racer_metric.dart';
import '../../features/private_rooms/models/coach_models.dart';

final realtimeSocketServiceProvider = Provider<RealtimeSocketService>((ref) {
  final storage = ref.watch(secureStorageServiceProvider);
  final service = RealtimeSocketService(storage);
  ref.onDispose(() => service.dispose());
  return service;
});

class RealtimeSocketService with WidgetsBindingObserver {
  final SecureStorageService _storage;
  io.Socket? _socket;

  String? _currentRaceId;
  String? _currentUserId;
  String? _connectedServerUrl;

  int _clockOffsetMs = 0;
  bool _hasSyncedClock = false;
  bool _clockSyncInProgress = false;
  final List<int> _clockSyncSamples = <int>[];
  final List<Timer> _clockSyncTimers = <Timer>[];

  final _connectionStateController = StreamController<bool>.broadcast();
  final _leaderboardController = StreamController<LeaderboardPayload>.broadcast();
  final _statusChangeController = StreamController<Map<String, dynamic>>.broadcast();
  final _privateUpdateController = StreamController<Map<String, dynamic>>.broadcast();
  final _publicParticipantJoinedController = StreamController<Map<String, dynamic>>.broadcast();
  final _publicParticipantLeftController = StreamController<Map<String, dynamic>>.broadcast();
  final _garminPairedController = StreamController<Map<String, dynamic>>.broadcast();
  final _playerFinishedController = StreamController<Map<String, dynamic>>.broadcast();
  final _falseStartController = StreamController<Map<String, dynamic>>.broadcast();

  Stream<bool> get isConnectedStream => _connectionStateController.stream;
  Stream<LeaderboardPayload> get leaderboardStream => _leaderboardController.stream;
  Stream<Map<String, dynamic>> get statusChangeStream => _statusChangeController.stream;
  Stream<Map<String, dynamic>> get privateUpdateStream => _privateUpdateController.stream;
  Stream<Map<String, dynamic>> get publicParticipantJoinedStream => _publicParticipantJoinedController.stream;
  Stream<Map<String, dynamic>> get publicParticipantLeftStream => _publicParticipantLeftController.stream;
  Stream<Map<String, dynamic>> get garminPairedStream => _garminPairedController.stream;
  Stream<Map<String, dynamic>> get playerFinishedStream => _playerFinishedController.stream;
  Stream<Map<String, dynamic>> get falseStartStream => _falseStartController.stream;

  bool get isConnected => _socket?.connected ?? false;
  String? get socketId => _socket?.id;
  int get clockOffsetMs => _clockOffsetMs;
  bool get hasSyncedClock => _hasSyncedClock;

  /// Retourne l'instant serveur synchronisé courant (ms) : Date.now() + clockOffsetMs.
  int getSyncedServerNowMs() => computeSyncedServerNowMs(_clockOffsetMs);

  /// Fallback léger si une réponse HTTP contient serverNowMs avant la fin du premier ping WS.
  void seedClockOffsetFromServerNow(int? serverNowMs) {
    if (_hasSyncedClock || serverNowMs == null || serverNowMs <= 0) return;
    _clockOffsetMs = serverNowMs - DateTime.now().millisecondsSinceEpoch;
  }

  /// Effectue une salve de 3 pings rapides (clock:ping -> clock:pong) et calcule la médiane de clockOffsetMs.
  void syncClock({int pingCount = 3}) {
    if (_socket == null || !_socket!.connected || _clockSyncInProgress) return;
    _clockSyncInProgress = true;
    _clockSyncSamples.clear();
    for (final t in _clockSyncTimers) {
      t.cancel();
    }
    _clockSyncTimers.clear();

    final count = pingCount.clamp(1, 5);
    for (var i = 0; i < count; i++) {
      final timer = Timer(Duration(milliseconds: i * 80), () {
        if (_socket != null && _socket!.connected) {
          _socket!.emit('clock:ping', {
            'clientSentAt': DateTime.now().millisecondsSinceEpoch,
          });
        }
        if (i == count - 1) {
          _clockSyncInProgress = false;
        }
      });
      _clockSyncTimers.add(timer);
    }
  }

  RealtimeSocketService(this._storage) {
    WidgetsBinding.instance.addObserver(this);
  }

  /// Initialise la connexion Socket.IO (réutilise la connexion active si même URL)
  Future<void> connect({String? userId}) async {
    if (userId != null && userId.isNotEmpty) {
      _currentUserId = userId;
    }
    final customUrl = await _storage.getCustomApiUrl();
    final serverUrl = (customUrl != null && customUrl.isNotEmpty)
        ? AppConfig.sanitizeUrl(customUrl)
        : AppConfig.defaultBaseUrl;

    if (_socket != null && _connectedServerUrl == serverUrl) {
      if (_socket!.connected) {
        if (_currentUserId != null && _currentUserId!.isNotEmpty) {
          _socket!.emit('identify', _currentUserId);
        }
        if (_currentRaceId != null && _currentRaceId!.isNotEmpty) {
          _socket!.emit('join_race', _currentRaceId);
        }
      } else {
        _socket!.connect();
      }
      return;
    }

    _socket?.dispose();
    _connectedServerUrl = serverUrl;

    _socket = io.io(
      serverUrl,
      io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .enableAutoConnect()
          .enableReconnection()
          .setReconnectionDelay(1000)
          .setReconnectionDelayMax(15000)
          .build(),
    );

    _socket!.onConnect((_) {
      _connectionStateController.add(true);
      syncClock(pingCount: 3);
      if (_currentUserId != null && _currentUserId!.isNotEmpty) {
        _socket!.emit('identify', _currentUserId);
      }
      if (_currentRaceId != null && _currentRaceId!.isNotEmpty) {
        _socket!.emit('join_race', _currentRaceId);
      }
    });

    _socket!.on('clock:pong', (data) {
      if (data is Map) {
        final rawSent = data['clientSentAt'];
        final rawServer = data['serverTimeMs'];
        if (rawSent is num && rawServer is num) {
          final clientReceivedAt = DateTime.now().millisecondsSinceEpoch;
          final sample = computeClockOffsetSample(
            clientSentAt: rawSent.toInt(),
            serverTimeMs: rawServer.toInt(),
            clientReceivedAt: clientReceivedAt,
          );
          _clockSyncSamples.add(sample.offsetMs);
          if (_clockSyncSamples.length > 5) {
            _clockSyncSamples.removeAt(0);
          }
          _clockOffsetMs = computeMedianClockOffsetMs(_clockSyncSamples);
          _hasSyncedClock = true;
        }
      }
    });

    _socket!.onDisconnect((_) {
      _connectionStateController.add(false);
    });

    // Écoute de l'événement de leaderboard en temps réel
    _socket!.on('race:leaderboard_update', (data) {
      if (data is Map) {
        try {
          final payload = LeaderboardPayload.fromMap(Map<String, dynamic>.from(data));
          _leaderboardController.add(payload);
        } catch (_) {}
      }
    });

    // Écoute des changements de statut de course
    _socket!.on('race:status_change', (data) {
      if (data is Map) {
        _statusChangeController.add(Map<String, dynamic>.from(data));
      }
    });

    // Écoute des mises à jour des salons privés (ex: participants, READY)
    _socket!.on('race:private_update', (data) {
      if (data is Map) {
        _privateUpdateController.add(Map<String, dynamic>.from(data));
      }
    });

    // Écoute de l'arrivée d'un participant en course publique
    _socket!.on('race:public_participant_joined', (data) {
      if (data is Map) {
        _publicParticipantJoinedController.add(Map<String, dynamic>.from(data));
      }
    });

    // Écoute du départ d'un participant en course publique
    _socket!.on('race:public_participant_left', (data) {
      if (data is Map) {
        _publicParticipantLeftController.add(Map<String, dynamic>.from(data));
      }
    });

    // Écoute de l'appairage montre Garmin (PIN validé sur la montre)
    _socket!.on('garmin:paired', (data) {
      if (data is Map) {
        _garminPairedController.add(Map<String, dynamic>.from(data));
      }
    });

    // Écoute de l'événement explicite de franchissement de ligne d'arrivée
    _socket!.on('race:player_finished', (data) {
      if (data is Map) {
        _playerFinishedController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('player_finished', (data) {
      if (data is Map) {
        _playerFinishedController.add(Map<String, dynamic>.from(data));
      }
    });

    // Écoute de l'alerte anti-faux départ diffusée par le backend
    _socket!.on('race:false_start', (data) {
      if (data is Map) {
        _falseStartController.add(Map<String, dynamic>.from(data));
      }
    });

    _socket!.on('session_claimed', (data) {
      if (data is Map && data['deviceToken'] != null) {
        final mapped = Map<String, dynamic>.from(data);
        _garminPairedController.add({
          'userId': mapped['userId'],
          'deviceId': mapped['deviceId'],
          'deviceToken': mapped['deviceToken'],
          'ticketClaimed': mapped['mode'] == 'room',
          'guestName': mapped['playerName'],
          'lane': mapped['lane'],
          'raceId': mapped['roomId'],
          'roomCode': mapped['roomCode'],
          'pinCode': mapped['pinCode'],
          'code': mapped['code'],
          'ticketPin': mapped['code'],
          'socketId': mapped['socketId'],
        });
      }
    });
  }

  /// Rejoint une salle de course spécifique (room race:raceId)
  void joinRace(String raceId) {
    final prevRaceId = _currentRaceId;
    if (prevRaceId != null && prevRaceId.isNotEmpty && prevRaceId != raceId) {
      if (_socket != null && _socket!.connected) {
        _socket!.emit('leave_race', prevRaceId);
      }
    }
    _currentRaceId = raceId;
    if (_socket != null && _socket!.connected) {
      syncClock(pingCount: 3);
      if (_currentUserId != null && _currentUserId!.isNotEmpty) {
        _socket!.emit('join_race', {'raceId': raceId, 'userId': _currentUserId});
      } else {
        _socket!.emit('join_race', raceId);
      }
    }
  }

  /// Quitte la salle de course
  void leaveRace(String raceId) {
    if (_currentRaceId == raceId) {
      _currentRaceId = null;
    }
    if (_socket != null && _socket!.connected) {
      _socket!.emit('leave_race', raceId);
    }
  }

  /// Gestion du cycle de vie de l'application (maintien/reconnexion au retour en avant-plan)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_socket != null && !_socket!.connected) {
        _socket!.connect();
      } else if (_socket != null && _socket!.connected && _currentRaceId != null) {
        syncClock(pingCount: 3);
        if (_currentUserId != null && _currentUserId!.isNotEmpty) {
          _socket!.emit('join_race', {'raceId': _currentRaceId, 'userId': _currentUserId});
        } else {
          _socket!.emit('join_race', _currentRaceId);
        }
      }
    }
  }

  void dispose() {
    for (final t in _clockSyncTimers) {
      t.cancel();
    }
    _clockSyncTimers.clear();
    WidgetsBinding.instance.removeObserver(this);
    _socket?.dispose();
    _connectionStateController.close();
    _leaderboardController.close();
    _statusChangeController.close();
    _privateUpdateController.close();
    _publicParticipantJoinedController.close();
    _publicParticipantLeftController.close();
    _garminPairedController.close();
    _playerFinishedController.close();
    _falseStartController.close();
  }
}

class LeaderboardPayload {
  final String raceId;
  final int seq;
  final int timestamp;
  final List<LiveRacerMetric> leaderboard;
  final CoachLiveState? coachState;

  LeaderboardPayload({
    required this.raceId,
    this.seq = 0,
    required this.timestamp,
    required this.leaderboard,
    this.coachState,
  });

  factory LeaderboardPayload.fromMap(Map<String, dynamic> map) {
    final rawList = map['leaderboard'] as List? ?? [];
    final list = rawList
        .whereType<Map>()
        .map((e) => LiveRacerMetric.fromMap(Map<String, dynamic>.from(e)))
        .toList();
    final rawCoach = map['coachState'];
    return LeaderboardPayload(
      raceId: map['raceId']?.toString() ?? '',
      seq: map['seq'] is num ? (map['seq'] as num).toInt() : 0,
      timestamp: map['timestamp'] is num ? (map['timestamp'] as num).toInt() : 0,
      leaderboard: list,
      coachState: rawCoach is Map
          ? CoachLiveState.fromMap(Map<String, dynamic>.from(rawCoach))
          : null,
    );
  }
}
