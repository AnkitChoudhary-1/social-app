import 'dart:ui';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../social/home_shell.dart';
import 'zino_logo.dart';

const Color _zinoCoral = Color(0xFFDC3054);

enum _Mode {
  login('Welcome back', 'Sign in to keep up with your circle.', 'Sign in'),
  signup('Create your account', 'Join Zino and share moments privately.',
      'Create account'),
  verify('Verify email', 'Paste your verification code within 24 hours.',
      'Verify code'),
  forgot('Forgot your password?',
      'Enter your email and we’ll send a reset code.', 'Send reset code'),
  reset('Reset password',
      'Paste your reset code within 30 minutes and choose a new password.',
      'Save new password');

  const _Mode(this.title, this.subtitle, this.action);
  final String title, subtitle, action;
}

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, this.api});
  final AuthApi? api;
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final email = TextEditingController(),
      password = TextEditingController(),
      code = TextEditingController();
  final _emailFocus = FocusNode(),
      _passwordFocus = FocusNode(),
      _codeFocus = FocusNode();
  late final AuthApi api;
  var mode = _Mode.login;
  bool busy = false, hidden = true, configured = true, handedOff = false;
  String notice = '';

  @override
  void initState() {
    super.initState();
    _passwordFocus.addListener(_onFocusChanged);
    _codeFocus.addListener(_onFocusChanged);
    try {
      api = widget.api ??
          AuthApi(
              baseUri: Uri.parse(const String.fromEnvironment('API_BASE_URL',
                  defaultValue: kDebugMode
                      ? 'http://127.0.0.1:8080'
                      : 'https://social-app-api.go.altare.global')));
    } on ArgumentError {
      configured = false;
      return;
    } on FormatException {
      configured = false;
      return;
    }
    _run(() async {
      if (await api.sessions.readRefreshToken() != null && mounted) {
        await api.refreshAccessToken();
        _openHome();
      }
    });
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  ZinoLogoState get _logoState {
    if (busy) return ZinoLogoState.loading;
    if ((_passwordFocus.hasFocus && hidden) || _codeFocus.hasFocus) {
      return ZinoLogoState.privacy;
    }
    return ZinoLogoState.idle;
  }

  @override
  void dispose() {
    _passwordFocus.removeListener(_onFocusChanged);
    _codeFocus.removeListener(_onFocusChanged);
    _emailFocus.dispose();
    _passwordFocus.dispose();
    _codeFocus.dispose();
    if (configured && widget.api == null && !handedOff) api.client.close();
    email.dispose();
    password.dispose();
    code.dispose();
    super.dispose();
  }

  void _go(_Mode next, [String message = '']) {
    if (!mounted) return;
    password.clear();
    code.clear();
    setState(() {
      mode = next;
      hidden = true;
      notice = message;
    });
  }

  void _openHome() {
    if (!mounted) return;
    handedOff = true;
    Navigator.of(context).pushReplacement(
      CupertinoPageRoute(builder: (_) => HomeShell(api: api)),
    );
  }

  Future<void> _run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      notice = '';
    });
    try {
      await task();
    } on SessionExpired catch (e) {
      _go(_Mode.login, e.message);
    } on AuthException catch (e) {
      notice = e.message;
    } catch (_) {
      notice = 'Could not complete the request. Please try again.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool get needsCode => mode == _Mode.verify || mode == _Mode.reset;
  bool get needsPassword =>
      mode == _Mode.login || mode == _Mode.signup || mode == _Mode.reset;

  Future<void> _submit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (!needsCode && !RegExp(r'^[^@\s]+@[^@\s]+$').hasMatch(email.text.trim())) {
      throw const AuthException('Enter your email address.');
    }
    if (needsCode && code.text.trim().isEmpty) {
      throw const AuthException('Paste the code from your email.');
    }
    if (needsPassword &&
        (password.text.runes.length < 12 || password.text.runes.length > 1024)) {
      throw const AuthException(
          'Use 12 to 1,024 characters for your password.');
    }
    switch (mode) {
      case _Mode.login:
        await api.login(email.text, password.text);
        _openHome();
      case _Mode.signup:
        await api.signup(email.text, password.text);
        _go(_Mode.verify,
            'If your account can be created, you’ll receive a verification code.');
      case _Mode.verify:
        await api.verifyEmail(code.text);
        _go(_Mode.login, 'Email verified. Sign in to continue.');
      case _Mode.forgot:
        await api.requestPasswordReset(email.text);
        _go(_Mode.reset, 'If the account exists, you’ll receive a reset code.');
      case _Mode.reset:
        await api.completePasswordReset(code.text, password.text);
        _go(_Mode.login, 'Password updated. Sign in again.');
    }
  }

  Widget _link(String label, _Mode to, {Color? color}) => CupertinoButton(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        minimumSize: const Size(44, 36),
        onPressed: busy ? null : () => _go(to),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: color ?? _zinoCoral,
          ),
        ),
      );

  Widget _field({
    required Key key,
    required TextEditingController controller,
    FocusNode? focusNode,
    required String placeholder,
    required IconData icon,
    required Color fillColor,
    required Color borderColor,
    required Color iconColor,
    bool obscureText = false,
    bool autocorrect = false,
    bool enableSuggestions = true,
    TextInputType? keyboardType,
    Iterable<String>? autofillHints,
    Widget? suffix,
  }) {
    return CupertinoTextField(
      key: key,
      controller: controller,
      focusNode: focusNode,
      enabled: !busy,
      obscureText: obscureText,
      autocorrect: autocorrect,
      enableSuggestions: enableSuggestions,
      keyboardType: keyboardType,
      autofillHints: autofillHints,
      placeholder: placeholder,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      prefix: Padding(
        padding: const EdgeInsets.only(left: 14),
        child: Icon(icon, size: 18, color: iconColor),
      ),
      suffix: suffix,
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor, width: 0.8),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!configured) {
      return const CupertinoPageScaffold(
        child: Center(child: Text('An HTTPS API address is required.')),
      );
    }

    final brightness = CupertinoTheme.brightnessOf(context);
    final isDark = brightness == Brightness.dark;
    final cardColor = isDark
        ? const Color(0xFF1C1C1E).withValues(alpha: 0.86)
        : CupertinoColors.white.withValues(alpha: 0.90);
    final cardBorder = isDark
        ? CupertinoColors.white.withValues(alpha: 0.14)
        : CupertinoColors.white.withValues(alpha: 0.65);
    final fieldFill = isDark
        ? const Color(0xFF2C2C2E).withValues(alpha: 0.9)
        : const Color(0xFFF2F2F7);
    final fieldBorder = isDark
        ? CupertinoColors.white.withValues(alpha: 0.08)
        : CupertinoColors.black.withValues(alpha: 0.05);
    final titleColor = isDark ? CupertinoColors.white : const Color(0xFF111113);
    final subtitleColor = isDark
        ? const Color(0xFFAEAEB2)
        : const Color(0xFF636366);
    final iconColor = isDark
        ? const Color(0xFF8E8E93)
        : const Color(0xFF8E8E93);
    final separatorColor = isDark
        ? CupertinoColors.white.withValues(alpha: 0.10)
        : CupertinoColors.black.withValues(alpha: 0.08);

    final isSuccessNotice = notice.startsWith('Email verified') ||
        notice.startsWith('Password updated') ||
        notice.startsWith('If your account') ||
        notice.startsWith('If the account');

    return CupertinoPageScaffold(
      backgroundColor: _zinoCoral,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            'assets/zino_signup_bg.png',
            fit: BoxFit.cover,
            alignment: Alignment.center,
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  CupertinoColors.black.withValues(alpha: 0.06),
                  CupertinoColors.black.withValues(alpha: 0.0),
                  CupertinoColors.black.withValues(alpha: 0.16),
                ],
              ),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  20,
                  24,
                  20,
                  24 + MediaQuery.of(context).viewInsets.bottom,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - 48).clamp(0, double.infinity),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          ZinoLogo(
                            key: const ValueKey('zino-logo'),
                            size: 92,
                            state: _logoState,
                            surface: ZinoLogoSurface.coral,
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Zino',
                            style: TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.8,
                              color: CupertinoColors.white,
                            ),
                          ),
                          const SizedBox(height: 24),
                          Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(28),
                              boxShadow: [
                                BoxShadow(
                                  color: CupertinoColors.black
                                      .withValues(alpha: 0.20),
                                  blurRadius: 36,
                                  offset: const Offset(0, 16),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(28),
                              child: BackdropFilter(
                                filter:
                                    ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                                child: Container(
                                  padding:
                                      const EdgeInsets.fromLTRB(22, 26, 22, 20),
                                  decoration: BoxDecoration(
                                    color: cardColor,
                                    borderRadius: BorderRadius.circular(28),
                                    border: Border.all(
                                      color: cardBorder,
                                      width: 1.0,
                                    ),
                                  ),
                                  child: AnimatedSize(
                                    duration: const Duration(milliseconds: 220),
                                    curve: Curves.easeOutCubic,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Text(
                                          mode.title,
                                          style: TextStyle(
                                            fontSize: 26,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: -0.5,
                                            color: titleColor,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          mode.subtitle,
                                          style: TextStyle(
                                            fontSize: 15,
                                            height: 1.35,
                                            color: subtitleColor,
                                          ),
                                        ),
                                        const SizedBox(height: 18),
                                        if (notice.isNotEmpty)
                                          Semantics(
                                            liveRegion: true,
                                            child: Container(
                                              margin: const EdgeInsets.only(
                                                  bottom: 14),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 14,
                                                      vertical: 11),
                                              decoration: BoxDecoration(
                                                color: (isSuccessNotice
                                                        ? CupertinoColors
                                                            .systemGreen
                                                        : _zinoCoral)
                                                    .withValues(alpha: 0.12),
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                                border: Border.all(
                                                  color: (isSuccessNotice
                                                          ? CupertinoColors
                                                              .systemGreen
                                                          : _zinoCoral)
                                                      .withValues(alpha: 0.28),
                                                ),
                                              ),
                                              child: Text(
                                                notice,
                                                style: TextStyle(
                                                  fontSize: 13.5,
                                                  height: 1.3,
                                                  fontWeight: FontWeight.w500,
                                                  color: isSuccessNotice
                                                      ? (isDark
                                                          ? const Color(
                                                              0xFF30D158)
                                                          : const Color(
                                                              0xFF1F7A38))
                                                      : _zinoCoral,
                                                ),
                                              ),
                                            ),
                                          ),
                                        if (needsCode)
                                          _field(
                                            key: const ValueKey('code'),
                                            controller: code,
                                            focusNode: _codeFocus,
                                            placeholder: 'Email code',
                                            icon: LucideIcons.key_round,
                                            fillColor: fieldFill,
                                            borderColor: fieldBorder,
                                            iconColor: iconColor,
                                            obscureText: true,
                                            enableSuggestions: false,
                                          )
                                        else
                                          _field(
                                            key: const ValueKey('email'),
                                            controller: email,
                                            focusNode: _emailFocus,
                                            placeholder: 'Email address',
                                            icon: LucideIcons.mail,
                                            fillColor: fieldFill,
                                            borderColor: fieldBorder,
                                            iconColor: iconColor,
                                            keyboardType:
                                                TextInputType.emailAddress,
                                            autofillHints: const [
                                              AutofillHints.email
                                            ],
                                          ),
                                        if (needsPassword) ...[
                                          const SizedBox(height: 12),
                                          _field(
                                            key: const ValueKey('password'),
                                            controller: password,
                                            focusNode: _passwordFocus,
                                            placeholder: mode == _Mode.login
                                                ? 'Password'
                                                : 'Password (12+ characters)',
                                            icon: LucideIcons.lock,
                                            fillColor: fieldFill,
                                            borderColor: fieldBorder,
                                            iconColor: iconColor,
                                            obscureText: hidden,
                                            enableSuggestions: false,
                                            autofillHints: [
                                              mode == _Mode.login
                                                  ? AutofillHints.password
                                                  : AutofillHints.newPassword
                                            ],
                                            suffix: CupertinoButton(
                                              padding: const EdgeInsets.only(
                                                  right: 12, left: 6),
                                              minimumSize: const Size(36, 36),
                                              onPressed: () => setState(
                                                  () => hidden = !hidden),
                                              child: Text(
                                                hidden ? 'Show' : 'Hide',
                                                style: const TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: _zinoCoral,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                        if (mode == _Mode.login)
                                          Align(
                                            alignment: Alignment.centerRight,
                                            child: _link(
                                              'Forgot password?',
                                              _Mode.forgot,
                                              color: subtitleColor,
                                            ),
                                          )
                                        else
                                          const SizedBox(height: 18),
                                        const SizedBox(height: 4),
                                        SizedBox(
                                          height: 52,
                                          child: CupertinoButton(
                                            color: _zinoCoral,
                                            disabledColor: _zinoCoral
                                                .withValues(alpha: 0.55),
                                            borderRadius:
                                                BorderRadius.circular(16),
                                            padding: EdgeInsets.zero,
                                            onPressed: busy
                                                ? null
                                                : () => _run(_submit),
                                            child: busy
                                                ? const CupertinoActivityIndicator(
                                                    color:
                                                        CupertinoColors.white,
                                                  )
                                                : Text(
                                                    mode.action,
                                                    style: const TextStyle(
                                                      fontSize: 16,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color:
                                                          CupertinoColors.white,
                                                    ),
                                                  ),
                                          ),
                                        ),
                                        const SizedBox(height: 14),
                                        Container(
                                          height: 0.8,
                                          color: separatorColor,
                                        ),
                                        const SizedBox(height: 6),
                                        if (mode == _Mode.login) ...[
                                          _link('Create an account',
                                              _Mode.signup),
                                          _link(
                                            'I have a verification code',
                                            _Mode.verify,
                                            color: subtitleColor,
                                          ),
                                        ],
                                        if (mode == _Mode.forgot)
                                          _link('I have a reset code',
                                              _Mode.reset),
                                        if (mode != _Mode.login)
                                          _link('Back to sign in', _Mode.login,
                                              color: subtitleColor),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
