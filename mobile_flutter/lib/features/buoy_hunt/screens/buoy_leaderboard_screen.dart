import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';

/// Top 100 « Chasse aux balises ».
class BuoyLeaderboardScreen extends ConsumerStatefulWidget {
  const BuoyLeaderboardScreen({super.key});

  @override
  ConsumerState<BuoyLeaderboardScreen> createState() => _BuoyLeaderboardScreenState();
}

class _BuoyLeaderboardScreenState extends ConsumerState<BuoyLeaderboardScreen> {
  late Future<Map<String, dynamic>> _data = _load();

  Future<Map<String, dynamic>> _load() async {
    final res = await ref.read(apiClientProvider).getBuoyLeaderboard();
    return Map<String, dynamic>.from(res.data as Map);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);

    return Scaffold(
      backgroundColor: const Color(0xFF0F141E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF141A28),
        title: Text('${i18n.t('buoy_title')} · ${i18n.t('buoy_leaderboard')}'),
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _data,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator(color: AppColors.cyan));
          }
          if (snap.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    i18n.t('buoy_leaderboard_error'),
                    style: const TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: () => setState(() {
                      _data = _load();
                    }),
                    child: Text(i18n.t('buoy_retry')),
                  ),
                ],
              ),
            );
          }

          final top = (snap.data?['top'] as List?) ?? const [];
          final me = snap.data?['me'] as Map?;
          if (top.isEmpty) {
            return Center(
              child: Text(
                i18n.t('buoy_leaderboard_empty'),
                style: const TextStyle(color: Colors.white70),
              ),
            );
          }

          return Column(
            children: [
              Expanded(
                child: ListView.builder(
                  itemCount: top.length,
                  itemBuilder: (context, index) {
                    final row = top[index] as Map;
                    final isMe = row['isMe'] == true;
                    return ListTile(
                      tileColor: isMe ? AppColors.cyan.withOpacity(0.15) : null,
                      leading: Text(
                        '#${row['rank']}',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                      ),
                      title: Text('${row['userName']}', style: const TextStyle(color: Colors.white)),
                      subtitle: Text(
                        '${i18n.t('buoy_level', {'n': row['level']})} · ${row['buoys']} ●',
                        style: const TextStyle(color: Colors.white54),
                      ),
                      trailing: Text(
                        '${row['score']}',
                        style: const TextStyle(
                          color: AppColors.cyan,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (me != null)
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      '${i18n.t('buoy_rank', {'rank': me['rank']})} · '
                      '${i18n.t('buoy_best', {'score': me['score']})}',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
