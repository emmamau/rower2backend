import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/orientation_helper.dart';
import '../../../core/widgets/rower_race_logo.dart';
import '../controllers/auth_controller.dart';
import 'kayak_customizer_modal.dart';

enum AuthModalTab { login, register, forgot }

class LoginModal extends ConsumerStatefulWidget {
  final AuthModalTab initialTab;

  const LoginModal({super.key, this.initialTab = AuthModalTab.login});

  static Future<bool?> show(
    BuildContext context, {
    AuthModalTab initialTab = AuthModalTab.login,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => LoginModal(initialTab: initialTab),
    );
  }

  @override
  ConsumerState<LoginModal> createState() => _LoginModalState();
}

class _LoginModalState extends ConsumerState<LoginModal> {
  late AuthModalTab _activeTab;

  // Login
  final _loginController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _showLoginPwd = false;

  // Register
  final _regNomController = TextEditingController();
  final _regPrenomController = TextEditingController();
  final _regBirthYearController = TextEditingController(text: '1995');
  String _regGender = 'M';
  String _regCountry = 'France';
  final _regCustomCountryController = TextEditingController();
  final _regLoginController = TextEditingController();
  final _regEmailController = TextEditingController();
  final _regPasswordController = TextEditingController();
  final _regPasswordConfirmController = TextEditingController();
  final _regPromoCodeController = TextEditingController();
  bool _showRegPwd = false;
  bool _showRegPwdConfirm = false;

  // Duel 1v1 preferences
  bool _regAcceptsDuels = true;
  TimeOfDay _regDuelStart = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _regDuelEnd = const TimeOfDay(hour: 22, minute: 0);
  final Set<int> _regDuelRefusedDays = {};

  // Forgot / Reset password
  final _forgotInputController = TextEditingController();
  final _resetTokenController = TextEditingController();
  final _resetNewPwdController = TextEditingController();
  final _resetConfirmPwdController = TextEditingController();
  bool _showResetFields = false;
  bool _showResetPwd = false;
  bool _showResetPwdConfirm = false;
  String? _forgotSuccessMessage;

  bool _isLoading = false;
  String? _errorMessage;

  static const List<String> _countries = [
    'France',
    'Suisse',
    'Belgique',
    'Canada',
    'Royaume-Uni',
    'États-Unis',
    'Allemagne',
    'Espagne',
    'Italie',
    'Pays-Bas',
    'Portugal',
    'Australie',
    'Nouvelle-Zélande',
    'Irlande',
    'Autre',
  ];

  static const Map<String, String> _countryKeys = {
    'France': 'country_france',
    'Suisse': 'country_switzerland',
    'Belgique': 'country_belgium',
    'Canada': 'country_canada',
    'Royaume-Uni': 'country_uk',
    'États-Unis': 'country_usa',
    'Allemagne': 'country_germany',
    'Espagne': 'country_spain',
    'Italie': 'country_italy',
    'Pays-Bas': 'country_netherlands',
    'Portugal': 'country_portugal',
    'Australie': 'country_australia',
    'Nouvelle-Zélande': 'country_new_zealand',
    'Irlande': 'country_ireland',
    'Autre': 'country_other',
  };

  static const List<({int id, String key})> _weekDays = [
    (id: 1, key: 'auth_login_day_mon'),
    (id: 2, key: 'auth_login_day_tue'),
    (id: 3, key: 'auth_login_day_wed'),
    (id: 4, key: 'auth_login_day_thu'),
    (id: 5, key: 'auth_login_day_fri'),
    (id: 6, key: 'auth_login_day_sat'),
    (id: 0, key: 'auth_login_day_sun'),
  ];

  @override
  void initState() {
    super.initState();
    OrientationHelper.enterFlexibleModal();
    _activeTab = widget.initialTab;
  }

  @override
  void dispose() {
    OrientationHelper.exitFlexibleModal();
    _loginController.dispose();
    _passwordController.dispose();
    _regNomController.dispose();
    _regPrenomController.dispose();
    _regBirthYearController.dispose();
    _regCustomCountryController.dispose();
    _regLoginController.dispose();
    _regEmailController.dispose();
    _regPasswordController.dispose();
    _regPasswordConfirmController.dispose();
    _regPromoCodeController.dispose();
    _forgotInputController.dispose();
    _resetTokenController.dispose();
    _resetNewPwdController.dispose();
    _resetConfirmPwdController.dispose();
    super.dispose();
  }

  void _switchTab(AuthModalTab tab) {
    setState(() {
      _activeTab = tab;
      _errorMessage = null;
      _forgotSuccessMessage = null;
      if (tab != AuthModalTab.forgot) {
        _showResetFields = false;
      }
    });
  }

  String _extractErrorMessage(Object e) {
    final i18n = ref.read(i18nProvider.notifier);
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map) {
        final msg = data['message'] ?? data['error'];
        if (msg != null && msg.toString().trim().isNotEmpty) {
          return msg.toString().trim();
        }
      }
      return i18n.t('auth_login_err_network');
    }
    return e.toString().replaceAll('Exception:', '').trim();
  }

  bool _isPasswordPolicySatisfied(String pwd) {
    if (pwd.length < 8) return false;
    if (!RegExp(r'[A-Z]').hasMatch(pwd)) return false;
    if (!RegExp(r'[a-z]').hasMatch(pwd)) return false;
    if (!RegExp(r'\d').hasMatch(pwd)) return false;
    if (!RegExp(r'[!@#$%^&*(),.?":{}|<>]').hasMatch(pwd)) return false;
    return true;
  }

  ({int score, String label, Color color, double widthFraction}) _passwordStrength(String pwd) {
    final i18n = ref.read(i18nProvider.notifier);
    if (pwd.isEmpty) {
      return (score: 0, label: '', color: Colors.transparent, widthFraction: 0.0);
    }
    int score = 0;
    if (pwd.length >= 8) score++;
    if (RegExp(r'[A-Z]').hasMatch(pwd)) score++;
    if (RegExp(r'[a-z]').hasMatch(pwd)) score++;
    if (RegExp(r'\d').hasMatch(pwd)) score++;
    if (RegExp(r'[!@#$%^&*(),.?":{}|<>]').hasMatch(pwd)) score++;

    if (score <= 2) {
      return (score: score, label: i18n.t('auth_login_pwd_weak'), color: AppColors.red, widthFraction: 0.33);
    }
    if (score <= 4) {
      return (score: score, label: i18n.t('auth_login_pwd_medium'), color: AppColors.yellow, widthFraction: 0.66);
    }
    return (score: score, label: i18n.t('auth_login_pwd_strong'), color: AppColors.green, widthFraction: 1.0);
  }

  String _formatTime(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// Extrait un jeton si l'utilisateur colle l'URL complète reçue par e-mail
  String _extractTokenFromInput(String raw) {
    final trimmed = raw.trim();
    if (trimmed.contains('://') || trimmed.contains('?')) {
      final uri = Uri.tryParse(trimmed);
      if (uri != null) {
        final t = uri.queryParameters['resetToken'] ?? uri.queryParameters['token'];
        if (t != null && t.trim().isNotEmpty) return t.trim();
      }
    }
    return trimmed;
  }

  Future<void> _submitLogin() async {
    final login = _loginController.text.trim();
    final password = _passwordController.text;
    final i18n = ref.read(i18nProvider.notifier);

    if (login.isEmpty || password.isEmpty) {
      setState(() => _errorMessage = i18n.t('auth_login_err_empty_credentials'));
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await ref.read(authControllerProvider.notifier).login(login, password);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = _extractErrorMessage(e);
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _submitRegister() async {
    final i18n = ref.read(i18nProvider.notifier);
    final nom = _regNomController.text.trim();
    final prenom = _regPrenomController.text.trim();
    final birthYear = int.tryParse(_regBirthYearController.text.trim());
    final country = _regCountry == 'Autre' ? _regCustomCountryController.text.trim() : _regCountry;
    final login = _regLoginController.text.trim();
    final email = _regEmailController.text.trim().toLowerCase();
    final password = _regPasswordController.text;
    final passwordConfirm = _regPasswordConfirmController.text;

    if (nom.isEmpty || prenom.isEmpty) {
      setState(() => _errorMessage = i18n.t('auth_login_err_name_required'));
      return;
    }
    if (birthYear == null || birthYear < 1920 || birthYear > DateTime.now().year) {
      setState(() => _errorMessage = i18n.t('auth_login_err_birth_year'));
      return;
    }
    if (country.isEmpty) {
      setState(() => _errorMessage = i18n.t('auth_login_err_country_required'));
      return;
    }
    if (!RegExp(r'^[a-zA-Z0-9_-]{3,32}$').hasMatch(login)) {
      setState(() => _errorMessage = i18n.t('auth_login_err_login_format'));
      return;
    }
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _errorMessage = i18n.t('auth_login_err_email_invalid'));
      return;
    }
    if (!_isPasswordPolicySatisfied(password)) {
      setState(() => _errorMessage = i18n.t('auth_login_err_pwd_policy'));
      return;
    }
    if (password != passwordConfirm) {
      setState(() => _errorMessage = i18n.t('auth_login_err_pwd_mismatch'));
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final payload = {
        'nom': nom,
        'prenom': prenom,
        'anneeNaissance': birthYear,
        'sexe': _regGender,
        'pays': country,
        'login': login,
        'email': email,
        'password': password,
        if (_regPromoCodeController.text.trim().isNotEmpty)
          'promoCode': _regPromoCodeController.text.trim().toUpperCase(),
        'language': ref.read(i18nProvider),
        'duelPreferences': {
          'acceptsDuels': _regAcceptsDuels,
          'availableWindows': _regAcceptsDuels
              ? [
                  {
                    'startTime': _formatTime(_regDuelStart),
                    'endTime': _formatTime(_regDuelEnd),
                  }
                ]
              : [],
          'refusedDays': _regDuelRefusedDays.toList(),
        },
      };

      await ref.read(authControllerProvider.notifier).register(payload);
      if (!mounted) return;
      final nav = Navigator.of(context);
      nav.pop(true);
      await KayakCustomizerModal.show(nav.context, isPostRegisterOnboarding: true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = _extractErrorMessage(e);
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _submitForgotPassword() async {
    final i18n = ref.read(i18nProvider.notifier);
    final input = _forgotInputController.text.trim();
    if (input.isEmpty) {
      setState(() => _errorMessage = i18n.t('auth_login_err_forgot_empty'));
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _forgotSuccessMessage = null;
    });

    try {
      final msg = await ref.read(authControllerProvider.notifier).forgotPassword(
            input,
            language: ref.read(i18nProvider),
          );
      if (mounted) {
        setState(() {
          _isLoading = false;
          _forgotSuccessMessage = msg.isNotEmpty
              ? msg
              : i18n.t('auth_login_forgot_sent');
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = _extractErrorMessage(e);
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _submitResetPassword() async {
    final i18n = ref.read(i18nProvider.notifier);
    final token = _extractTokenFromInput(_resetTokenController.text);
    final newPwd = _resetNewPwdController.text;
    final confirmPwd = _resetConfirmPwdController.text;

    if (token.isEmpty) {
      setState(() => _errorMessage = i18n.t('auth_login_err_reset_token_empty'));
      return;
    }
    if (!_isPasswordPolicySatisfied(newPwd)) {
      setState(() => _errorMessage = i18n.t('auth_login_err_reset_pwd_policy'));
      return;
    }
    if (newPwd != confirmPwd) {
      setState(() => _errorMessage = i18n.t('auth_login_err_pwd_mismatch'));
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await ref.read(authControllerProvider.notifier).resetPassword(
            token: token,
            newPassword: newPwd,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(i18n.t('auth_login_reset_success')),
          backgroundColor: AppColors.green,
        ),
      );
      setState(() {
        _isLoading = false;
        _showResetFields = false;
        _resetTokenController.clear();
        _resetNewPwdController.clear();
        _resetConfirmPwdController.clear();
        _activeTab = AuthModalTab.login;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = _extractErrorMessage(e);
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final media = MediaQuery.of(context);

    return Container(
      constraints: BoxConstraints(maxHeight: media.size.height * 0.92),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 16,
        bottom: media.viewInsets.bottom + 24,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                const RowerRaceLogo(size: 36, showTitle: false),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _headerTitle(),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: AppColors.cyan,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  icon: const Icon(Icons.close, color: Colors.white54),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Sélecteur Connexion / Inscription
            if (_activeTab != AuthModalTab.forgot) ...[
              Row(
                children: [
                  Expanded(
                    child: _tabButton(
                      label: i18n.t('auth_login_tab_login'),
                      active: _activeTab == AuthModalTab.login,
                      onTap: () => _switchTab(AuthModalTab.login),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _tabButton(
                      label: i18n.t('auth_login_tab_register'),
                      active: _activeTab == AuthModalTab.register,
                      onTap: () => _switchTab(AuthModalTab.register),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],

            if (_activeTab == AuthModalTab.login) _buildLoginForm(),
            if (_activeTab == AuthModalTab.register) _buildRegisterForm(),
            if (_activeTab == AuthModalTab.forgot) _buildForgotForm(),
          ],
        ),
      ),
    );
  }

  String _headerTitle() {
    final i18n = ref.read(i18nProvider.notifier);
    switch (_activeTab) {
      case AuthModalTab.login:
        return i18n.t('auth_login_header_login');
      case AuthModalTab.register:
        return i18n.t('auth_login_header_register');
      case AuthModalTab.forgot:
        return i18n.t('auth_login_header_forgot');
    }
  }

  Widget _tabButton({required String label, required bool active, required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? AppColors.cyan.withOpacity(0.18) : AppColors.surfaceLight,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? AppColors.cyan : Colors.white12),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? AppColors.cyan : Colors.white70,
            fontWeight: FontWeight.w800,
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  Widget _buildLoginForm() {
    final i18n = ref.read(i18nProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          i18n.t('auth_login_subtitle'),
          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _loginController,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: i18n.t('login_field_username'),
            filled: true,
            fillColor: AppColors.surfaceLight,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _passwordController,
          obscureText: !_showLoginPwd,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _isLoading ? null : _submitLogin(),
          decoration: InputDecoration(
            labelText: i18n.t('login_field_password'),
            filled: true,
            fillColor: AppColors.surfaceLight,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            suffixIcon: IconButton(
              icon: Icon(_showLoginPwd ? Icons.visibility_off : Icons.visibility, color: Colors.white54),
              onPressed: () => setState(() => _showLoginPwd = !_showLoginPwd),
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () => _switchTab(AuthModalTab.forgot),
            child: Text(
              i18n.t('auth_login_forgot_link'),
              style: const TextStyle(color: AppColors.cyan, fontSize: 12.5),
            ),
          ),
        ),
        if (_errorMessage != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(_errorMessage!, style: const TextStyle(color: AppColors.red, fontSize: 13)),
          ),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            onPressed: _isLoading ? null : _submitLogin,
            child: _isLoading
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.background),
                  )
                : Text(i18n.t('login_btn_submit')),
          ),
        ),
      ],
    );
  }

  Widget _buildRegisterForm() {
    final i18n = ref.read(i18nProvider.notifier);
    final pwd = _regPasswordController.text;
    final confirm = _regPasswordConfirmController.text;
    final strength = _passwordStrength(pwd);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _regNomController,
                textInputAction: TextInputAction.next,
                decoration: _inputDeco(i18n.t('auth_login_field_lastname')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _regPrenomController,
                textInputAction: TextInputAction.next,
                decoration: _inputDeco(i18n.t('auth_login_field_firstname')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: TextField(
                controller: _regBirthYearController,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                decoration: _inputDeco(i18n.t('auth_login_field_birthyear')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: DropdownButtonFormField<String>(
                value: _regGender,
                dropdownColor: AppColors.surfaceLight,
                decoration: _inputDeco(i18n.t('auth_login_field_gender')),
                items: [
                  DropdownMenuItem(value: 'M', child: Text(i18n.t('auth_login_gender_male'))),
                  DropdownMenuItem(value: 'F', child: Text(i18n.t('auth_login_gender_female'))),
                  DropdownMenuItem(value: 'Autre', child: Text(i18n.t('auth_login_gender_other'))),
                ],
                onChanged: (v) => setState(() => _regGender = v ?? 'M'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: _regCountry,
          dropdownColor: AppColors.surfaceLight,
          decoration: _inputDeco(i18n.t('auth_login_field_country')),
          items: _countries
              .map((c) => DropdownMenuItem(
                    value: c,
                    child: Text(i18n.t(_countryKeys[c] ?? 'country_other')),
                  ))
              .toList(),
          onChanged: (v) => setState(() => _regCountry = v ?? 'France'),
        ),
        if (_regCountry == 'Autre') ...[
          const SizedBox(height: 10),
          TextField(
            controller: _regCustomCountryController,
            decoration: _inputDeco(i18n.t('auth_login_field_custom_country')),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _regLoginController,
          textInputAction: TextInputAction.next,
          decoration: _inputDeco(i18n.t('auth_login_field_reg_username')).copyWith(
            helperText: i18n.t('auth_login_field_reg_username_helper'),
            helperStyle: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _regEmailController,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          decoration: _inputDeco(i18n.t('auth_field_email')),
        ),
        const SizedBox(height: 12),

        // Préférences duel 1v1 (section dépliable comme sur le web)
        Container(
          decoration: BoxDecoration(
            color: AppColors.surfaceLight,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white12),
          ),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 12),
            childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            iconColor: AppColors.cyan,
            collapsedIconColor: Colors.white54,
            title: Text(
              i18n.t('auth_login_duel_prefs_title'),
              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
            ),
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeColor: AppColors.cyan,
                title: Text(
                  i18n.t('auth_login_duel_accept'),
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
                value: _regAcceptsDuels,
                onChanged: (v) => setState(() => _regAcceptsDuels = v),
              ),
              if (_regAcceptsDuels) ...[
                Row(
                  children: [
                    Text(i18n.t('auth_login_duel_window'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    TextButton(
                      onPressed: () async {
                        final picked = await showTimePicker(context: context, initialTime: _regDuelStart);
                        if (picked != null) setState(() => _regDuelStart = picked);
                      },
                      child: Text(_formatTime(_regDuelStart), style: const TextStyle(color: AppColors.cyan)),
                    ),
                    Text(i18n.t('auth_login_duel_to'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    TextButton(
                      onPressed: () async {
                        final picked = await showTimePicker(context: context, initialTime: _regDuelEnd);
                        if (picked != null) setState(() => _regDuelEnd = picked);
                      },
                      child: Text(_formatTime(_regDuelEnd), style: const TextStyle(color: AppColors.cyan)),
                    ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    i18n.t('auth_login_duel_refused_days'),
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _weekDays.map((d) {
                    final refused = _regDuelRefusedDays.contains(d.id);
                    return FilterChip(
                      selected: refused,
                      label: Text(i18n.t(d.key), style: const TextStyle(fontSize: 11)),
                      selectedColor: AppColors.red.withOpacity(0.35),
                      checkmarkColor: Colors.white,
                      backgroundColor: AppColors.surface,
                      onSelected: (_) {
                        setState(() {
                          if (refused) {
                            _regDuelRefusedDays.remove(d.id);
                          } else {
                            _regDuelRefusedDays.add(d.id);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        TextField(
          controller: _regPasswordController,
          obscureText: !_showRegPwd,
          onChanged: (_) => setState(() {}),
          decoration: _inputDeco(i18n.t('auth_login_field_password')).copyWith(
            suffixIcon: IconButton(
              icon: Icon(_showRegPwd ? Icons.visibility_off : Icons.visibility, color: Colors.white54),
              onPressed: () => setState(() => _showRegPwd = !_showRegPwd),
            ),
          ),
        ),
        if (pwd.isNotEmpty) ...[
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: strength.widthFraction,
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation(strength.color),
              minHeight: 5,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            i18n.t('auth_login_pwd_strength', {'label': strength.label}),
            style: TextStyle(color: strength.color, fontSize: 11, fontWeight: FontWeight.w700),
          ),
        ],
        const SizedBox(height: 4),
        Text(
          i18n.t('auth_login_pwd_hint'),
          style: const TextStyle(color: Colors.white54, fontSize: 11),
        ),
        const SizedBox(height: 12),

        TextField(
          controller: _regPasswordConfirmController,
          obscureText: !_showRegPwdConfirm,
          onChanged: (_) => setState(() {}),
          decoration: _inputDeco(i18n.t('auth_login_field_confirm_pwd')).copyWith(
            suffixIcon: IconButton(
              icon: Icon(_showRegPwdConfirm ? Icons.visibility_off : Icons.visibility, color: Colors.white54),
              onPressed: () => setState(() => _showRegPwdConfirm = !_showRegPwdConfirm),
            ),
          ),
        ),
        if (confirm.isNotEmpty && pwd != confirm)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              i18n.t('auth_login_pwd_mismatch_inline'),
              style: const TextStyle(color: AppColors.red, fontSize: 11.5),
            ),
          )
        else if (confirm.isNotEmpty && pwd == confirm && _isPasswordPolicySatisfied(pwd))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              i18n.t('auth_login_pwd_match_inline'),
              style: const TextStyle(color: AppColors.green, fontSize: 11.5),
            ),
          ),

        const SizedBox(height: 12),
        TextField(
          controller: _regPromoCodeController,
          textCapitalization: TextCapitalization.characters,
          decoration: _inputDeco(i18n.t('auth_login_field_promo_code')).copyWith(
            hintText: i18n.t('auth_login_promo_placeholder'),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          i18n.t('auth_login_promo_hint'),
          style: const TextStyle(color: Colors.white54, fontSize: 11),
        ),

        if (_errorMessage != null) ...[
          const SizedBox(height: 12),
          Text(_errorMessage!, style: const TextStyle(color: AppColors.red, fontSize: 13)),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            onPressed: _isLoading ? null : _submitRegister,
            child: _isLoading
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.background),
                  )
                : Text(i18n.t('auth_login_btn_create_account')),
          ),
        ),
      ],
    );
  }

  Widget _buildForgotForm() {
    final i18n = ref.read(i18nProvider.notifier);
    final newPwd = _resetNewPwdController.text;
    final confirmPwd = _resetConfirmPwdController.text;
    final strength = _passwordStrength(newPwd);

    if (!_showResetFields) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            i18n.t('auth_login_forgot_desc'),
            style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
          const SizedBox(height: 14),
          if (_forgotSuccessMessage != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.green.withOpacity(0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.green.withOpacity(0.5)),
              ),
              child: Text(
                _forgotSuccessMessage!,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
            const SizedBox(height: 14),
          ] else ...[
            TextField(
              controller: _forgotInputController,
              decoration: _inputDeco(i18n.t('auth_login_field_forgot_input')),
            ),
            const SizedBox(height: 14),
            if (_errorMessage != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_errorMessage!, style: const TextStyle(color: AppColors.red, fontSize: 13)),
              ),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: _isLoading ? null : _submitForgotPassword,
                child: _isLoading
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.background),
                      )
                    : Text(i18n.t('auth_login_btn_send_link')),
              ),
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => setState(() {
                _showResetFields = true;
                _errorMessage = null;
              }),
              style: OutlinedButton.styleFrom(side: const BorderSide(color: AppColors.cyan)),
              child: Text(
                i18n.t('auth_login_btn_have_token'),
                style: const TextStyle(color: AppColors.cyan, fontSize: 12.5),
              ),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: TextButton(
              onPressed: () => _switchTab(AuthModalTab.login),
              child: Text(
                i18n.t('auth_login_btn_back_to_login'),
                style: const TextStyle(color: Colors.white60),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          i18n.t('auth_login_reset_desc'),
          style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _resetTokenController,
          decoration: _inputDeco(i18n.t('auth_login_field_reset_token')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _resetNewPwdController,
          obscureText: !_showResetPwd,
          onChanged: (_) => setState(() {}),
          decoration: _inputDeco(i18n.t('auth_login_field_new_pwd')).copyWith(
            suffixIcon: IconButton(
              icon: Icon(_showResetPwd ? Icons.visibility_off : Icons.visibility, color: Colors.white54),
              onPressed: () => setState(() => _showResetPwd = !_showResetPwd),
            ),
          ),
        ),
        if (newPwd.isNotEmpty) ...[
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: strength.widthFraction,
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation(strength.color),
              minHeight: 5,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            i18n.t('auth_login_pwd_strength', {'label': strength.label}),
            style: TextStyle(color: strength.color, fontSize: 11, fontWeight: FontWeight.w700),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _resetConfirmPwdController,
          obscureText: !_showResetPwdConfirm,
          onChanged: (_) => setState(() {}),
          decoration: _inputDeco(i18n.t('auth_login_field_confirm_new_pwd')).copyWith(
            suffixIcon: IconButton(
              icon: Icon(_showResetPwdConfirm ? Icons.visibility_off : Icons.visibility, color: Colors.white54),
              onPressed: () => setState(() => _showResetPwdConfirm = !_showResetPwdConfirm),
            ),
          ),
        ),
        if (confirmPwd.isNotEmpty && newPwd != confirmPwd)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              i18n.t('auth_login_pwd_mismatch_inline'),
              style: const TextStyle(color: AppColors.red, fontSize: 11.5),
            ),
          ),
        if (_errorMessage != null) ...[
          const SizedBox(height: 12),
          Text(_errorMessage!, style: const TextStyle(color: AppColors.red, fontSize: 13)),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            onPressed: _isLoading ? null : _submitResetPassword,
            child: _isLoading
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.background),
                  )
                : Text(i18n.t('auth_login_btn_update_pwd')),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: () => _switchTab(AuthModalTab.login),
            child: Text(
              i18n.t('auth_login_btn_back_to_login'),
              style: const TextStyle(color: Colors.white60),
            ),
          ),
        ),
      ],
    );
  }

  InputDecoration _inputDeco(String label) {
    return InputDecoration(
      labelText: label,
      filled: true,
      fillColor: AppColors.surfaceLight,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    );
  }
}
