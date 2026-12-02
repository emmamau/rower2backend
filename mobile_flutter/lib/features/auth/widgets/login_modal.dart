import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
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

  static const List<({int id, String fr, String en})> _weekDays = [
    (id: 1, fr: 'Lun', en: 'Mon'),
    (id: 2, fr: 'Mar', en: 'Tue'),
    (id: 3, fr: 'Mer', en: 'Wed'),
    (id: 4, fr: 'Jeu', en: 'Thu'),
    (id: 5, fr: 'Ven', en: 'Fri'),
    (id: 6, fr: 'Sam', en: 'Sat'),
    (id: 0, fr: 'Dim', en: 'Sun'),
  ];

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
  }

  @override
  void dispose() {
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
          ? 'Impossible de joindre le serveur. Vérifiez votre connexion.'
          : 'Unable to reach server. Check your connection.';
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

  ({int score, String label, Color color, double widthFraction}) _passwordStrength(String pwd, bool isFr) {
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
      return (score: score, label: isFr ? 'Faible' : 'Weak', color: AppColors.red, widthFraction: 0.33);
    }
    if (score <= 4) {
      return (score: score, label: isFr ? 'Moyen' : 'Medium', color: AppColors.yellow, widthFraction: 0.66);
    }
    return (score: score, label: isFr ? 'Fort' : 'Strong', color: AppColors.green, widthFraction: 1.0);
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
    final isFr = ref.read(i18nProvider) == 'fr';

    if (login.isEmpty || password.isEmpty) {
      setState(() => _errorMessage = isFr
          ? 'Veuillez saisir votre identifiant et mot de passe.'
          : 'Please enter your username and password.');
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
          _errorMessage = _extractErrorMessage(e, isFr);
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _submitRegister() async {
    final isFr = ref.read(i18nProvider) == 'fr';
    final nom = _regNomController.text.trim();
    final prenom = _regPrenomController.text.trim();
    final birthYear = int.tryParse(_regBirthYearController.text.trim());
    final country = _regCountry == 'Autre' ? _regCustomCountryController.text.trim() : _regCountry;
    final login = _regLoginController.text.trim();
    final email = _regEmailController.text.trim().toLowerCase();
    final password = _regPasswordController.text;
    final passwordConfirm = _regPasswordConfirmController.text;

    if (nom.isEmpty || prenom.isEmpty) {
      setState(() => _errorMessage = isFr ? 'Le nom et le prénom sont obligatoires.' : 'First and last name are required.');
      return;
    }
    if (birthYear == null || birthYear < 1920 || birthYear > DateTime.now().year) {
      setState(() => _errorMessage = isFr ? 'Année de naissance invalide.' : 'Invalid birth year.');
      return;
    }
    if (country.isEmpty) {
      setState(() => _errorMessage = isFr ? 'Le pays est obligatoire.' : 'Country is required.');
      return;
    }
    if (!RegExp(r'^[a-zA-Z0-9_-]{3,32}$').hasMatch(login)) {
      setState(() => _errorMessage = isFr
          ? 'Le login doit comporter 3 à 32 caractères (lettres, chiffres, - ou _).'
          : 'Login must be 3-32 characters (letters, digits, - or _).');
      return;
    }
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _errorMessage = isFr ? 'Adresse email invalide.' : 'Invalid email address.');
      return;
    }
    if (!_isPasswordPolicySatisfied(password)) {
      setState(() => _errorMessage = isFr
          ? 'Le mot de passe doit contenir au moins 8 caractères, 1 majuscule, 1 minuscule, 1 chiffre et 1 caractère spécial.'
          : 'Password must have 8+ chars, 1 uppercase, 1 lowercase, 1 digit, and 1 special character.');
      return;
    }
    if (password != passwordConfirm) {
      setState(() => _errorMessage = isFr ? 'Les mots de passe ne correspondent pas.' : 'Passwords do not match.');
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
          _errorMessage = _extractErrorMessage(e, isFr);
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _submitForgotPassword() async {
    final isFr = ref.read(i18nProvider) == 'fr';
    final input = _forgotInputController.text.trim();
    if (input.isEmpty) {
      setState(() => _errorMessage = isFr
          ? 'Veuillez saisir votre email ou votre login.'
          : 'Please enter your email or username.');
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
              : (isFr
                  ? 'Si un compte correspond à cette saisie, un courriel de réinitialisation a été envoyé.'
                  : 'If an account matches, a reset email has been sent.');
        });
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

  Future<void> _submitResetPassword() async {
    final isFr = ref.read(i18nProvider) == 'fr';
    final token = _extractTokenFromInput(_resetTokenController.text);
    final newPwd = _resetNewPwdController.text;
    final confirmPwd = _resetConfirmPwdController.text;

    if (token.isEmpty) {
      setState(() => _errorMessage = isFr
          ? 'Veuillez coller le jeton ou le lien reçu par e-mail.'
          : 'Please paste the token or link received by email.');
      return;
    }
    if (!_isPasswordPolicySatisfied(newPwd)) {
      setState(() => _errorMessage = isFr
          ? 'Le mot de passe ne respecte pas les critères de sécurité.'
          : 'Password does not meet security requirements.');
      return;
    }
    if (newPwd != confirmPwd) {
      setState(() => _errorMessage = isFr ? 'Les mots de passe ne correspondent pas.' : 'Passwords do not match.');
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
          content: Text(isFr ? 'Mot de passe mis à jour ! Connectez-vous.' : 'Password updated! Please log in.'),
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
          _errorMessage = _extractErrorMessage(e, isFr);
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFr = ref.watch(i18nProvider) == 'fr';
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
                    _headerTitle(isFr),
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
                      label: isFr ? 'Connexion' : 'Log In',
                      active: _activeTab == AuthModalTab.login,
                      onTap: () => _switchTab(AuthModalTab.login),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _tabButton(
                      label: isFr ? 'Créer un compte' : 'Create Account',
                      active: _activeTab == AuthModalTab.register,
                      onTap: () => _switchTab(AuthModalTab.register),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],

            if (_activeTab == AuthModalTab.login) _buildLoginForm(isFr),
            if (_activeTab == AuthModalTab.register) _buildRegisterForm(isFr),
            if (_activeTab == AuthModalTab.forgot) _buildForgotForm(isFr),
          ],
        ),
      ),
    );
  }

  String _headerTitle(bool isFr) {
    switch (_activeTab) {
      case AuthModalTab.login:
        return isFr ? 'Connexion Compte' : 'Account Login';
      case AuthModalTab.register:
        return isFr ? 'Créer un compte' : 'Create Account';
      case AuthModalTab.forgot:
        return isFr ? 'Mot de passe oublié' : 'Reset Password';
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

  Widget _buildLoginForm(bool isFr) {
    final i18n = ref.read(i18nProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          isFr
              ? 'Connectez-vous avec votre compte RowerRace.'
              : 'Log in with your RowerRace account.',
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
              isFr ? 'Mot de passe oublié ?' : 'Forgot password?',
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

  Widget _buildRegisterForm(bool isFr) {
    final pwd = _regPasswordController.text;
    final confirm = _regPasswordConfirmController.text;
    final strength = _passwordStrength(pwd, isFr);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _regNomController,
                textInputAction: TextInputAction.next,
                decoration: _inputDeco(isFr ? 'Nom' : 'Last name'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _regPrenomController,
                textInputAction: TextInputAction.next,
                decoration: _inputDeco(isFr ? 'Prénom' : 'First name'),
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
                decoration: _inputDeco(isFr ? 'Année naiss.' : 'Birth year'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: DropdownButtonFormField<String>(
                value: _regGender,
                dropdownColor: AppColors.surfaceLight,
                decoration: _inputDeco(isFr ? 'Sexe' : 'Gender'),
                items: [
                  DropdownMenuItem(value: 'M', child: Text(isFr ? 'Homme (M)' : 'Male (M)')),
                  DropdownMenuItem(value: 'F', child: Text(isFr ? 'Femme (F)' : 'Female (F)')),
                  DropdownMenuItem(value: 'Autre', child: Text(isFr ? 'Autre' : 'Other')),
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
          decoration: _inputDeco(isFr ? 'Pays' : 'Country'),
          items: _countries.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
          onChanged: (v) => setState(() => _regCountry = v ?? 'France'),
        ),
        if (_regCountry == 'Autre') ...[
          const SizedBox(height: 10),
          TextField(
            controller: _regCustomCountryController,
            decoration: _inputDeco(isFr ? 'Précisez votre pays' : 'Specify your country'),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _regLoginController,
          textInputAction: TextInputAction.next,
          decoration: _inputDeco(isFr ? 'Identifiant (Login)' : 'Username (Login)').copyWith(
            helperText: isFr ? '3 à 32 caractères (lettres, chiffres, - ou _)' : '3-32 chars (letters, digits, - or _)',
            helperStyle: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _regEmailController,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          decoration: _inputDeco('Email'),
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
              isFr ? '⚔️ Préférences de duel 1v1' : '⚔️ 1v1 Duel Preferences',
              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
            ),
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeColor: AppColors.cyan,
                title: Text(
                  isFr ? 'Accepter les défis 1v1' : 'Accept 1v1 challenges',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
                value: _regAcceptsDuels,
                onChanged: (v) => setState(() => _regAcceptsDuels = v),
              ),
              if (_regAcceptsDuels) ...[
                Row(
                  children: [
                    Text(isFr ? 'Créneau : ' : 'Window: ', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    TextButton(
                      onPressed: () async {
                        final picked = await showTimePicker(context: context, initialTime: _regDuelStart);
                        if (picked != null) setState(() => _regDuelStart = picked);
                      },
                      child: Text(_formatTime(_regDuelStart), style: const TextStyle(color: AppColors.cyan)),
                    ),
                    Text(isFr ? 'à' : 'to', style: const TextStyle(color: Colors.white54, fontSize: 12)),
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
                    isFr ? 'Jours refusés :' : 'Refused days:',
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
                      label: Text(isFr ? d.fr : d.en, style: const TextStyle(fontSize: 11)),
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
          decoration: _inputDeco(isFr ? 'Mot de passe' : 'Password').copyWith(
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
            '${isFr ? "Robustesse :" : "Strength:"} ${strength.label}',
            style: TextStyle(color: strength.color, fontSize: 11, fontWeight: FontWeight.w700),
          ),
        ],
        const SizedBox(height: 4),
        Text(
          isFr
              ? 'Min. 8 caractères, 1 majuscule, 1 minuscule, 1 chiffre, 1 caractère spécial.'
              : 'Min. 8 chars, 1 uppercase, 1 lowercase, 1 digit, 1 special char.',
          style: const TextStyle(color: Colors.white54, fontSize: 11),
        ),
        const SizedBox(height: 12),

        TextField(
          controller: _regPasswordConfirmController,
          obscureText: !_showRegPwdConfirm,
          onChanged: (_) => setState(() {}),
          decoration: _inputDeco(isFr ? 'Confirmer le mot de passe' : 'Confirm password').copyWith(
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
              isFr ? '⚠️ Les mots de passe ne correspondent pas.' : '⚠️ Passwords do not match.',
              style: const TextStyle(color: AppColors.red, fontSize: 11.5),
            ),
          )
        else if (confirm.isNotEmpty && pwd == confirm && _isPasswordPolicySatisfied(pwd))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              isFr ? '✓ Les mots de passe correspondent.' : '✓ Passwords match.',
              style: const TextStyle(color: AppColors.green, fontSize: 11.5),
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
            onPressed: _isLoading ? null : _submitRegister,
            child: _isLoading
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.background),
                  )
                : Text(isFr ? 'Créer mon compte' : 'Create my account'),
          ),
        ),
      ],
    );
  }

  Widget _buildForgotForm(bool isFr) {
    final newPwd = _resetNewPwdController.text;
    final confirmPwd = _resetConfirmPwdController.text;
    final strength = _passwordStrength(newPwd, isFr);

    if (!_showResetFields) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isFr
                ? 'Saisissez votre adresse email ou votre identifiant pour recevoir un lien de réinitialisation.'
                : 'Enter your email address or username to receive a password reset link.',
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
              decoration: _inputDeco(isFr ? 'Email ou Login' : 'Email or Username'),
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
                    : Text(isFr ? 'Envoyer le lien' : 'Send reset link'),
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
                isFr ? 'J\'ai déjà un code / lien de réinitialisation' : 'I already have a reset token / link',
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
                isFr ? 'Retour à la connexion' : 'Back to login',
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
          isFr
              ? 'Collez le jeton ou le lien complet reçu par email, puis choisissez votre nouveau mot de passe.'
              : 'Paste the token or full link received by email, then choose your new password.',
          style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _resetTokenController,
          decoration: _inputDeco(isFr ? 'Jeton ou lien reçu par email' : 'Token or link from email'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _resetNewPwdController,
          obscureText: !_showResetPwd,
          onChanged: (_) => setState(() {}),
          decoration: _inputDeco(isFr ? 'Nouveau mot de passe' : 'New password').copyWith(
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
            '${isFr ? "Robustesse :" : "Strength:"} ${strength.label}',
            style: TextStyle(color: strength.color, fontSize: 11, fontWeight: FontWeight.w700),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _resetConfirmPwdController,
          obscureText: !_showResetPwdConfirm,
          onChanged: (_) => setState(() {}),
          decoration: _inputDeco(isFr ? 'Confirmer le nouveau mot de passe' : 'Confirm new password').copyWith(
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
              isFr ? '⚠️ Les mots de passe ne correspondent pas.' : '⚠️ Passwords do not match.',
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
                : Text(isFr ? 'Mettre à jour le mot de passe' : 'Update password'),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: () => _switchTab(AuthModalTab.login),
            child: Text(
              isFr ? 'Retour à la connexion' : 'Back to login',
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
