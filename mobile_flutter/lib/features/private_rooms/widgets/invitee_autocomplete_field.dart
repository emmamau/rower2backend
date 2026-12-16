import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';

class PublicUserSuggestion {
  final String id;
  final String login;
  final String name;
  final String currentLeague;
  final String? country;

  const PublicUserSuggestion({
    required this.id,
    required this.login,
    required this.name,
    required this.currentLeague,
    this.country,
  });

  factory PublicUserSuggestion.fromJson(Map<String, dynamic> json) {
    return PublicUserSuggestion(
      id: (json['id'] ?? '').toString(),
      login: (json['login'] ?? json['id'] ?? '').toString(),
      name: (json['name'] ?? json['login'] ?? '').toString(),
      currentLeague: (json['currentLeague'] ?? 'BRONZE').toString().toUpperCase(),
      country: json['country']?.toString(),
    );
  }

  String get displayName => login.isNotEmpty ? login : name;
}

class SelectedInvitee {
  final String value; // userId for resolved user, email, or raw pseudo
  final String label; // display name / pseudo / email
  final bool isResolvedUser;
  final String? league;

  const SelectedInvitee({
    required this.value,
    required this.label,
    required this.isResolvedUser,
    this.league,
  });
}

class InviteeAutocompleteField extends ConsumerStatefulWidget {
  final List<SelectedInvitee> invitees;
  final ValueChanged<List<SelectedInvitee>> onChanged;
  final int maxInvitees;
  final bool enabled;
  final String? hintText;
  final bool allowManualAdd;

  const InviteeAutocompleteField({
    super.key,
    required this.invitees,
    required this.onChanged,
    this.maxInvitees = 20,
    this.enabled = true,
    this.hintText,
    this.allowManualAdd = true,
  });

  @override
  ConsumerState<InviteeAutocompleteField> createState() =>
      _InviteeAutocompleteFieldState();
}

class _InviteeAutocompleteFieldState
    extends ConsumerState<InviteeAutocompleteField> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<PublicUserSuggestion> _suggestions = [];
  bool _isSearching = false;
  bool _showNoResults = false;
  String? _inlineError;

  static final _emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onTextChanged(String raw) {
    _debounce?.cancel();
    if (_inlineError != null) {
      setState(() => _inlineError = null);
    }
    final q = raw.trim();
    if (q.length < 2 || q.contains('@')) {
      setState(() {
        _suggestions = [];
        _isSearching = false;
        _showNoResults = false;
      });
      return;
    }

    setState(() {
      _isSearching = true;
      _showNoResults = false;
    });

    _debounce = Timer(const Duration(milliseconds: 300), () async {
      try {
        final res = await ref.read(apiClientProvider).searchUsersByPseudo(q, limit: 10);
        if (!mounted) return;
        final data = res.data;
        final rawList = (data is Map && data['users'] is List)
            ? data['users'] as List
            : const [];
        final parsed = rawList
            .whereType<Map>()
            .map((m) => PublicUserSuggestion.fromJson(Map<String, dynamic>.from(m)))
            .where((u) => u.id.isNotEmpty)
            .toList();
        setState(() {
          _isSearching = false;
          _suggestions = parsed;
          _showNoResults = parsed.isEmpty;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _isSearching = false;
          _suggestions = [];
          _showNoResults = false;
        });
      }
    });
  }

  bool _isDuplicate(SelectedInvitee candidate) {
    final valLower = candidate.value.toLowerCase();
    final labelLower = candidate.label.toLowerCase();
    return widget.invitees.any(
      (e) => e.value.toLowerCase() == valLower || e.label.toLowerCase() == labelLower,
    );
  }

  void _addSuggestion(PublicUserSuggestion user) {
    final i18n = ref.read(i18nProvider.notifier);
    final entry = SelectedInvitee(
      value: user.id,
      label: user.displayName,
      isResolvedUser: true,
      league: user.currentLeague,
    );

    if (_isDuplicate(entry)) {
      setState(() {
        _inlineError = i18n.t('room_invite_err_duplicate');
        _suggestions = [];
        _showNoResults = false;
      });
      _controller.clear();
      return;
    }

    if (widget.invitees.length >= widget.maxInvitees) {
      setState(() {
        _inlineError = i18n.t('room_invite_err_quota');
      });
      return;
    }

    widget.onChanged([...widget.invitees, entry]);
    setState(() {
      _inlineError = null;
      _suggestions = [];
      _showNoResults = false;
    });
    _controller.clear();
  }

  void _addManual() {
    if (!widget.allowManualAdd) return;
    final i18n = ref.read(i18nProvider.notifier);
    final raw = _controller.text.trim();
    if (raw.isEmpty) return;

    final parts = raw.split(RegExp(r'[,;]+')).map((e) => e.trim()).where((e) => e.isNotEmpty);
    final updated = List<SelectedInvitee>.from(widget.invitees);
    String? err;

    for (final part in parts) {
      if (updated.length >= widget.maxInvitees) {
        err = i18n.t('room_invite_err_quota');
        break;
      }
      if (part.contains('@')) {
        final lower = part.toLowerCase();
        if (!_emailRegex.hasMatch(lower)) {
          err = i18n.t('room_invite_err_invalid_email', {'email': part});
          continue;
        }
        final entry = SelectedInvitee(value: lower, label: lower, isResolvedUser: false);
        if (updated.any((e) => e.value.toLowerCase() == lower || e.label.toLowerCase() == lower)) {
          err = i18n.t('room_invite_err_duplicate');
          continue;
        }
        updated.add(entry);
      } else {
        final entry = SelectedInvitee(value: part, label: part, isResolvedUser: false);
        if (updated.any((e) => e.value.toLowerCase() == part.toLowerCase() || e.label.toLowerCase() == part.toLowerCase())) {
          err = i18n.t('room_invite_err_duplicate');
          continue;
        }
        updated.add(entry);
      }
    }

    widget.onChanged(updated);
    setState(() {
      _inlineError = err;
      _suggestions = [];
      _showNoResults = false;
    });
    _controller.clear();
  }

  void _removeAt(int index) {
    final updated = List<SelectedInvitee>.from(widget.invitees)..removeAt(index);
    widget.onChanged(updated);
    if (_inlineError != null) {
      setState(() => _inlineError = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final i18n = ref.watch(i18nProvider.notifier);
    ref.watch(i18nProvider);
    final isLandscape = MediaQuery.of(context).orientation == Orientation.landscape;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.invitees.isNotEmpty) ...[
          if (widget.enabled)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () {
                  widget.onChanged(const []);
                  setState(() => _inlineError = null);
                },
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white60,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.clear_all, size: 15),
                label: Text(
                  i18n.t('room_invite_clear_list'),
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (int i = 0; i < widget.invitees.length; i++)
                Chip(
                  backgroundColor: widget.invitees[i].isResolvedUser
                      ? AppColors.cyan.withValues(alpha: 0.16)
                      : AppColors.background,
                  side: BorderSide(
                    color: widget.invitees[i].isResolvedUser
                        ? AppColors.cyan.withValues(alpha: 0.55)
                        : Colors.white24,
                  ),
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          widget.invitees[i].label,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 12),
                        ),
                      ),
                      if (widget.invitees[i].league != null) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: AppColors.cyan.withValues(alpha: 0.25),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            widget.invitees[i].league!,
                            style: const TextStyle(
                              color: AppColors.cyan,
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  deleteIconColor: Colors.white60,
                  onDeleted: widget.enabled ? () => _removeAt(i) : null,
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                enabled: widget.enabled && widget.invitees.length < widget.maxInvitees,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                textInputAction: TextInputAction.done,
                onChanged: _onTextChanged,
                onSubmitted: (_) => _addManual(),
                decoration: InputDecoration(
                  hintText: widget.hintText ?? i18n.t('room_invite_pseudo_or_email_hint'),
                  hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                  filled: true,
                  fillColor: AppColors.background,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              onPressed: widget.enabled && widget.invitees.length < widget.maxInvitees
                  ? _addManual
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.surfaceLight,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Icon(Icons.add, size: 18),
            ),
          ],
        ),
        if (_isSearching)
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.cyan.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.cyan),
                ),
                const SizedBox(width: 8),
                Text(
                  i18n.t('room_invite_searching'),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          )
        else if (_suggestions.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 6),
            constraints: BoxConstraints(maxHeight: isLandscape ? 120 : 180),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.cyan.withValues(alpha: 0.4)),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: _suggestions.length,
              separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
              itemBuilder: (context, index) {
                final u = _suggestions[index];
                return InkWell(
                  onTap: () => _addSuggestion(u),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            u.displayName,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        if (u.country != null && u.country!.isNotEmpty) ...[
                          Text(
                            u.country!,
                            style: const TextStyle(color: Colors.white54, fontSize: 11),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.cyan.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            u.currentLeague,
                            style: const TextStyle(
                              color: AppColors.cyan,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          )
        else if (_showNoResults)
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white12),
            ),
            child: Text(
              i18n.t('room_invite_no_player_found'),
              style: const TextStyle(color: Colors.white60, fontSize: 12, fontStyle: FontStyle.italic),
            ),
          ),
        if (_inlineError != null) ...[
          const SizedBox(height: 6),
          Text(
            _inlineError!,
            style: const TextStyle(color: Colors.redAccent, fontSize: 12),
          ),
        ],
      ],
    );
  }
}
