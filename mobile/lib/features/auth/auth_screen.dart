import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../social/home_shell.dart';
import '../social/zino_colors.dart';
import 'zino_logo.dart';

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
    _emailFocus.addListener(_onFocusChanged);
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
    _emailFocus.removeListener(_onFocusChanged);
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

  Widget _link(String label, _Mode to,
          {Color? color, FontWeight weight = FontWeight.w600, double size = 14}) =>
      CupertinoButton(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        minimumSize: const Size(0, 32),
        onPressed: busy ? null : () => _go(to),
        child: Text(
          label,
          style: TextStyle(
            fontSize: size,
            fontWeight: weight,
            color: color ?? ZinoPalette.coral,
          ),
        ),
      );

  Widget _field({
    required Key key,
    required TextEditingController controller,
    required FocusNode focusNode,
    required ZinoPalette palette,
    required String placeholder,
    required IconData icon,
    bool obscureText = false,
    bool autocorrect = false,
    bool enableSuggestions = true,
    TextInputType? keyboardType,
    Iterable<String>? autofillHints,
    Widget? suffix,
  }) {
    final focused = focusNode.hasFocus;
    return Container(
      height: 54,
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: focused ? ZinoPalette.coral : palette.border,
          width: 1.5,
        ),
        boxShadow: focused
            ? [
                BoxShadow(
                  color: ZinoPalette.coral.withValues(alpha: 0.12),
                  blurRadius: 0,
                  spreadRadius: 3,
                ),
              ]
            : null,
      ),
      alignment: Alignment.center,
      child: CupertinoTextField(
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
        placeholderStyle: TextStyle(
          color: palette.textMuted.withValues(alpha: 0.72),
          fontSize: 15,
          fontWeight: FontWeight.w400,
        ),
        style: TextStyle(
          color: palette.text,
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        prefix: Padding(
          padding: const EdgeInsets.only(left: 14),
          child: Icon(
            icon,
            size: 18,
            color: focused ? ZinoPalette.coral : palette.textMuted,
          ),
        ),
        suffix: suffix,
        decoration: const BoxDecoration(),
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

    final palette = ZinoPalette.of(context);
    final isDark = palette.isDark;
    final isSuccessNotice = notice.startsWith('Email verified') ||
        notice.startsWith('Password updated') ||
        notice.startsWith('If your account') ||
        notice.startsWith('If the account');

    return CupertinoPageScaffold(
      backgroundColor: palette.phoneBg,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              28,
              28,
              28,
              28 + MediaQuery.of(context).viewInsets.bottom,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight:
                    (constraints.maxHeight - 56).clamp(0, double.infinity),
              ),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Minimal brand lockup directly on canvas (no card box)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ZinoLogo(
                            key: const ValueKey('zino-logo'),
                            size: 46,
                            state: _logoState,
                            surface: isDark
                                ? ZinoLogoSurface.dark
                                : ZinoLogoSurface.light,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'zino',
                            style: TextStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1.1,
                              color: palette.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 28),
                    Text(
                      mode.title,
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.9,
                        height: 1.12,
                        color: palette.text,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      mode.subtitle,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.45,
                        color: palette.textMuted,
                      ),
                    ),
                    const SizedBox(height: 30),
                    if (notice.isNotEmpty)
                      Semantics(
                        liveRegion: true,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 16),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 11),
                          decoration: BoxDecoration(
                            color: (isSuccessNotice
                                    ? CupertinoColors.systemGreen
                                    : ZinoPalette.coral)
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: (isSuccessNotice
                                      ? CupertinoColors.systemGreen
                                      : ZinoPalette.coral)
                                  .withValues(alpha: 0.28),
                            ),
                          ),
                          child: Text(
                            notice,
                            style: TextStyle(
                              fontSize: 13.5,
                              height: 1.35,
                              fontWeight: FontWeight.w500,
                              color: isSuccessNotice
                                  ? (isDark
                                      ? const Color(0xFF30D158)
                                      : const Color(0xFF1F7A38))
                                  : ZinoPalette.coral,
                            ),
                          ),
                        ),
                      ),
                    if (needsCode)
                      _field(
                        key: const ValueKey('code'),
                        controller: code,
                        focusNode: _codeFocus,
                        palette: palette,
                        placeholder: 'Email code',
                        icon: LucideIcons.key_round,
                        obscureText: true,
                        enableSuggestions: false,
                      )
                    else
                      _field(
                        key: const ValueKey('email'),
                        controller: email,
                        focusNode: _emailFocus,
                        palette: palette,
                        placeholder: 'Email address',
                        icon: LucideIcons.mail,
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                      ),
                    if (needsPassword) ...[
                      const SizedBox(height: 14),
                      _field(
                        key: const ValueKey('password'),
                        controller: password,
                        focusNode: _passwordFocus,
                        palette: palette,
                        placeholder: mode == _Mode.login
                            ? 'Password'
                            : 'Password (12+ characters)',
                        icon: LucideIcons.lock,
                        obscureText: hidden,
                        enableSuggestions: false,
                        autofillHints: [
                          mode == _Mode.login
                              ? AutofillHints.password
                              : AutofillHints.newPassword
                        ],
                        suffix: CupertinoButton(
                          padding: const EdgeInsets.only(right: 12, left: 6),
                          minimumSize: const Size(36, 36),
                          onPressed: () => setState(() => hidden = !hidden),
                          child: Text(
                            hidden ? 'Show' : 'Hide',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: ZinoPalette.coral,
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (mode == _Mode.login)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 14),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: _link(
                            'Forgot password?',
                            _Mode.forgot,
                            color: palette.textMuted,
                            size: 13.5,
                          ),
                        ),
                      )
                    else
                      const SizedBox(height: 20),
                    SizedBox(
                      height: 52,
                      child: CupertinoButton(
                        color: ZinoPalette.coral,
                        disabledColor:
                            ZinoPalette.coral.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(999),
                        padding: EdgeInsets.zero,
                        onPressed: busy ? null : () => _run(_submit),
                        child: busy
                            ? const CupertinoActivityIndicator(
                                color: CupertinoColors.white,
                              )
                            : Text(
                                mode.action,
                                style: const TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.15,
                                  color: CupertinoColors.white,
                                ),
                              ),
                      ),
                    ),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.only(top: 28),
                      child: Column(
                        children: [
                          if (mode == _Mode.login) ...[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  'New to Zino? ',
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: palette.textMuted,
                                  ),
                                ),
                                _link(
                                  'Create an account',
                                  _Mode.signup,
                                  weight: FontWeight.w700,
                                ),
                              ],
                            ),
                            _link(
                              'I have a verification code',
                              _Mode.verify,
                              color: palette.textMuted,
                              weight: FontWeight.w500,
                              size: 13.5,
                            ),
                          ],
                          if (mode == _Mode.forgot)
                            _link('I have a reset code', _Mode.reset,
                                weight: FontWeight.w700),
                          if (mode != _Mode.login)
                            _link(
                              'Back to sign in',
                              _Mode.login,
                              color: palette.textMuted,
                              weight: FontWeight.w600,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
