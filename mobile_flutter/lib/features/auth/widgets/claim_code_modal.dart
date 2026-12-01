import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/web_platform_link_banner.dart';
import '../controllers/auth_controller.dart';

class ClaimCodeModal extends ConsumerStatefulWidget {
  const ClaimCodeModal({super.key});

  static Future<Map<String, dynamic>?> show(BuildContext context) {
    return showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const ClaimCodeModal(),
    );
  }

  @override
  ConsumerState<ClaimCodeModal> createState() => _ClaimCodeModalState();
}

class _ClaimCodeModalState extends ConsumerState<ClaimCodeModal> {
  final _codeController = TextEditingController();

  bool _isLoading = false;
  String? _errorMessage;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  String _extractErrorMessage(Object e, bool isFr) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map) {
        final msg = data['message'] ?? data['error'];
        if (msg != null && msg.toString().trim().isNotEmpty) {
          return msg.toString().trim();
        }
      }
      return isFr
          ? 'Impossible de rejoindre le salon. Vérifiez le code PIN.'
          : 'Unable to join room. Check the PIN code.';
    }
    return e.toString().replaceAll('Exception:', '').trim();
  }

  Future<void> _submit() async {
    final code = _codeController.text.trim().toUpperCase();
    final isFr = ref.read(i18nProvider) == 'fr';

    if (code.length < 4) {
      setState(() => _errorMessage = isFr
          ? 'Veuillez saisir le code PIN du salon (au moins 4 caractères).'
          : 'Please enter the room PIN code (at least 4 characters).');
      return;
    }

    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) {
      setState(() => _errorMessage = isFr
          ? 'Vous devez être connecté pour rejoindre un salon privé.'
          : 'You must be logged in to join a private room.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final devToken = await ref.read(authControllerProvider.notifier).ensureDeviceToken(
            guestName: user.displayPseudo,
          );

      final res = await ref.read(apiClientProvider).joinRoom(
            code: code,
            userId: user.id,
            userName: user.displayPseudo,
            deviceToken: devToken.isNotEmpty ? devToken : user.deviceToken,
            ready: false,
          );

      if (res.statusCode == 200 && res.data is Map) {
        final data = Map<String, dynamic>.from(res.data as Map);
        data['userId'] = data['userId'] ?? user.id;
        if (mounted) Navigator.of(context).pop(data);
      } else {
        throw Exception(isFr ? 'Code PIN invalide ou salon expiré.' : 'Invalid PIN code or expired room.');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = _extractErrorMessage(e, isFr);
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFr = ref.watch(i18nProvider) == 'fr';

    return Container(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            Text(
              isFr ? 'Rejoindre un Salon Privé' : 'Join Private Room',
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: AppColors.cyan,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              isFr
                  ? 'Saisissez le code PIN du salon privé créé sur la plateforme web.'
                  : 'Enter the PIN code of the private room created on the web platform.',
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
            const SizedBox(height: 20),

            Center(
              child: SizedBox(
                width: 240,
                child: TextField(
                  controller: _codeController,
                  textAlign: TextAlign.center,
                  maxLength: 8,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _isLoading ? null : _submit(),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9]')),
                  ],
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 6,
                    color: AppColors.yellow,
                  ),
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: 'PIN',
                    hintStyle: TextStyle(color: AppColors.cyan.withOpacity(0.3), letterSpacing: 4),
                    filled: true,
                    fillColor: AppColors.surfaceLight,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(color: AppColors.cyan, width: 2),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),

            WebPlatformLinkBanner(
              text: isFr
                  ? 'Pas encore de code PIN ? Créer un salon privé sur la plateforme web.'
                  : 'No PIN code yet? Create a private room on the web platform.',
              lang: isFr ? 'fr' : 'en',
            ),
            const SizedBox(height: 16),

            if (_errorMessage != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _errorMessage!,
                  style: const TextStyle(color: AppColors.red, fontSize: 13),
                ),
              ),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _isLoading ? null : _submit,
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                ),
                child: _isLoading
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.background),
                      )
                    : Text(isFr ? 'Rejoindre le salon' : 'Join Room'),
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}
