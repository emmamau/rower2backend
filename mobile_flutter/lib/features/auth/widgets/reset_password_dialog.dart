import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';

/// Dialogue ouvert automatiquement depuis le lien profond d'e-mail
/// `https://rowerrace.com/app/reset-password?token=...`.
class ResetPasswordDialog extends ConsumerStatefulWidget {
  final String token;

  const ResetPasswordDialog({super.key, required this.token});

  static Future<bool?> show(BuildContext context, {required String token}) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ResetPasswordDialog(token: token),
    );
  }

  @override
  ConsumerState<ResetPasswordDialog> createState() => _ResetPasswordDialogState();
}

class _ResetPasswordDialogState extends ConsumerState<ResetPasswordDialog> {
  final _newPwdController = TextEditingController();
  final _confirmPwdController = TextEditingController();
  bool _obscure = true;
  bool _isSubmitting = false;
  String? _error;

  @override
  void dispose() {
    _newPwdController.dispose();
    _confirmPwdController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final i18n = ref.read(i18nProvider.notifier);
    final pwd = _newPwdController.text.trim();
    final confirm = _confirmPwdController.text.trim();

    if (pwd.length < 6) {
      setState(() => _error = i18n.t('reset_pwd_too_short'));
      return;
    }
    if (pwd != confirm) {
      setState(() => _error = i18n.t('reset_pwd_mismatch'));
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      await ref.read(apiClientProvider).resetPassword(
            token: widget.token,
            newPassword: pwd,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(i18n.t('reset_pwd_success')),
          backgroundColor: Colors.green.shade700,
        ),
      );
      Navigator.of(context).pop(true);
    } on DioException catch (e) {
      if (!mounted) return;
      final serverMsg = e.response?.data is Map ? e.response!.data['message']?.toString() : null;
      setState(() {
        _error = serverMsg?.isNotEmpty == true ? serverMsg : i18n.t('reset_pwd_error');
        _isSubmitting = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = i18n.t('reset_pwd_error');
        _isSubmitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);

    return AlertDialog(
      backgroundColor: const Color(0xFF0D1527),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.cyan.withValues(alpha: 0.45)),
      ),
      title: Text(
        i18n.t('reset_pwd_title'),
        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _newPwdController,
              obscureText: _obscure,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: i18n.t('reset_pwd_new_label'),
                labelStyle: const TextStyle(color: Colors.white70),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                    color: Colors.white54,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _confirmPwdController,
              obscureText: _obscure,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: i18n.t('reset_pwd_confirm_label'),
                labelStyle: const TextStyle(color: Colors.white70),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 13),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(false),
          child: Text(i18n.t('cancel'), style: const TextStyle(color: Colors.white60)),
        ),
        ElevatedButton(
          onPressed: _isSubmitting ? null : _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.cyan,
            foregroundColor: Colors.black,
          ),
          child: _isSubmitting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                )
              : Text(i18n.t('reset_pwd_submit')),
        ),
      ],
    );
  }
}
