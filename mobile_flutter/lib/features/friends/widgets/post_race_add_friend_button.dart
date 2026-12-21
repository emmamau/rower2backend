import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../auth/controllers/auth_controller.dart';
import '../models/friend_models.dart';
import '../services/friends_service.dart';

class PostRaceAddFriendButton extends ConsumerStatefulWidget {
  final String targetUserId;

  const PostRaceAddFriendButton({super.key, required this.targetUserId});

  @override
  ConsumerState<PostRaceAddFriendButton> createState() =>
      _PostRaceAddFriendButtonState();
}

class _PostRaceAddFriendButtonState
    extends ConsumerState<PostRaceAddFriendButton> {
  FriendRelationState _state = FriendRelationState.none;
  String? _requestId;
  bool _allowFriendRequests = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    final isMember =
        ref.read(authControllerProvider.notifier).isAuthenticatedMember;
    if (!isMember || widget.targetUserId.isEmpty) return;
    try {
      final map = await ref
          .read(friendsServiceProvider)
          .getStatuses([widget.targetUserId]);
      final item = map[widget.targetUserId];
      if (!mounted || item == null) return;
      setState(() {
        _state = item.status;
        _requestId = item.requestId;
        _allowFriendRequests = item.allowFriendRequests;
      });
    } catch (_) {}
  }

  Future<void> _onTap() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final service = ref.read(friendsServiceProvider);
      if (_state == FriendRelationState.pendingReceived &&
          _requestId != null) {
        await service.acceptRequest(_requestId!);
        if (!mounted) return;
        setState(() => _state = FriendRelationState.accepted);
      } else if (_state == FriendRelationState.none) {
        final res = await service.sendRequest(widget.targetUserId);
        if (!mounted) return;
        setState(() {
          _state = res.autoAccepted
              ? FriendRelationState.accepted
              : FriendRelationState.pendingSent;
          _requestId = res.friendshipId;
        });
      }
    } catch (e) {
      if (e.toString().contains('403') ||
          e.toString().contains('FRIEND_REQUESTS_DISABLED')) {
        if (mounted) setState(() => _allowFriendRequests = false);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMember =
        ref.read(authControllerProvider.notifier).isAuthenticatedMember;
    if (!isMember || _state == FriendRelationState.self) {
      return const SizedBox.shrink();
    }
    if (_state == FriendRelationState.none && !_allowFriendRequests) {
      return const SizedBox.shrink();
    }

    if (_state == FriendRelationState.accepted) {
      return const Padding(
        padding: EdgeInsets.only(left: 6),
        child: Icon(Icons.how_to_reg, size: 16, color: Colors.greenAccent),
      );
    }
    if (_state == FriendRelationState.pendingSent) {
      return const Padding(
        padding: EdgeInsets.only(left: 6),
        child: Icon(Icons.hourglass_top, size: 16, color: Colors.white54),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: InkWell(
        onTap: _busy ? null : _onTap,
        child: Icon(
          _state == FriendRelationState.pendingReceived
              ? Icons.check_circle_outline
              : Icons.person_add_alt_1,
          size: 18,
          color: _state == FriendRelationState.pendingReceived
              ? Colors.greenAccent
              : Colors.cyanAccent,
        ),
      ),
    );
  }
}
