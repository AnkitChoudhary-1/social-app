import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import '../../core/auth_api.dart';

enum _Mode {
  login('Welcome back', 'Sign in'),
  signup('Create your account', 'Create account'),
  verify('Verify email', 'Verify code'),
  forgot('Forgot your password?', 'Send reset code'),
  reset('Reset password', 'Save new password'),
  devices('Active sessions', 'Refresh sessions');

  const _Mode(this.title, this.action);
  final String title, action;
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
  late final AuthApi api;
  var mode = _Mode.login;
  bool busy = false, hidden = true, configured = true;
  String notice = '';
  List<Map<String, dynamic>> devices = [];

  @override
  void initState() {
    super.initState();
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
        _go(_Mode.devices);
        await _load();
      }
    });
  }

  @override
  void dispose() {
    if (configured && widget.api == null) api.client.close();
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
      devices = [];
    });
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

  Future<void> _load() async {
    devices = await api.sessionsList();
  }

  bool get needsCode => mode == _Mode.verify || mode == _Mode.reset;
  bool get needsPassword =>
      mode == _Mode.login || mode == _Mode.signup || mode == _Mode.reset;
  Future<void> _submit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (mode == _Mode.devices) return _load();
    if (!needsCode && !RegExp(r'^[^@\s]+@[^@\s]+$').hasMatch(email.text.trim()))
      throw const AuthException('Enter your email address.');
    if (needsCode && code.text.trim().isEmpty)
      throw const AuthException('Paste the code from your email.');
    if (needsPassword &&
        (password.text.runes.length < 12 || password.text.runes.length > 1024))
      throw const AuthException(
          'Use 12 to 1,024 characters for your password.');
    switch (mode) {
      case _Mode.login:
        await api.login(email.text, password.text);
        _go(_Mode.devices);
        await _load();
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
      case _Mode.devices:
        break;
    }
  }

  Widget _link(String label, _Mode to) => CupertinoButton(
      onPressed: busy ? null : () => _go(to), child: Text(label));
  Widget _sessionAction(String label, Future<void> Function() action) =>
      CupertinoButton(
          onPressed: busy
              ? null
              : () async {
                  final yes = await showCupertinoDialog<bool>(
                      context: context,
                      builder: (ctx) => CupertinoAlertDialog(
                              title: Text('$label?'),
                              actions: [
                                CupertinoDialogAction(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: const Text('Cancel')),
                                CupertinoDialogAction(
                                    isDestructiveAction: true,
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const Text('Confirm'))
                              ]));
                  if (yes == true && mounted) await _run(action);
                },
          child: Text(label));

  @override
  Widget build(BuildContext context) {
    if (!configured)
      return const CupertinoPageScaffold(
          child: Center(child: Text('An HTTPS API address is required.')));
    return CupertinoPageScaffold(
        navigationBar: const CupertinoNavigationBar(middle: Text('Social App')),
        child: SafeArea(
            child: Center(
                child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 540),
                    child:
                        ListView(padding: const EdgeInsets.all(24), children: [
                      const SizedBox(height: 28),
                      Text(mode.title,
                          style: const TextStyle(
                              fontSize: 32, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 16),
                      if (notice.isNotEmpty)
                        Semantics(
                            liveRegion: true,
                            child: Padding(
                                padding: const EdgeInsets.only(bottom: 16),
                                child: Text(notice))),
                      if (mode == _Mode.devices) ...[
                        for (final device in devices)
                          CupertinoFormSection.insetGrouped(children: [
                            Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                    '${device['user_agent'] == '' ? 'Unknown device' : device['user_agent']}\nSigned in: ${device['created_at']}')),
                            _sessionAction('Revoke session', () async {
                              await api.revokeSession(device['id'] as String);
                              await _load();
                            })
                          ]),
                        _sessionAction('Sign out', () async {
                          await api.logout();
                          _go(_Mode.login);
                        }),
                        _sessionAction('Sign out everywhere', () async {
                          await api.logoutAll();
                          _go(_Mode.login);
                        }),
                      ] else ...[
                        if (needsCode) ...[
                          Text(mode == _Mode.verify
                              ? 'Paste your verification code within 24 hours.'
                              : 'Paste your reset code within 30 minutes and choose a new password.'),
                          const SizedBox(height: 12),
                          CupertinoTextField(
                              key: const ValueKey('code'),
                              enabled: !busy,
                              controller: code,
                              placeholder: 'Email code',
                              autocorrect: false,
                              enableSuggestions: false,
                              obscureText: true,
                              padding: const EdgeInsets.all(16))
                        ] else
                          CupertinoTextField(
                              key: const ValueKey('email'),
                              enabled: !busy,
                              controller: email,
                              keyboardType: TextInputType.emailAddress,
                              autofillHints: const [AutofillHints.email],
                              autocorrect: false,
                              placeholder: 'Email',
                              padding: const EdgeInsets.all(16)),
                        if (needsPassword) ...[
                          const SizedBox(height: 12),
                          CupertinoTextField(
                              key: const ValueKey('password'),
                              controller: password,
                              enabled: !busy,
                              obscureText: hidden,
                              autocorrect: false,
                              enableSuggestions: false,
                              autofillHints: [
                                mode == _Mode.login
                                    ? AutofillHints.password
                                    : AutofillHints.newPassword
                              ],
                              placeholder: mode == _Mode.login
                                  ? 'Password'
                                  : 'Password (12+ characters)',
                              padding: const EdgeInsets.all(16),
                              suffix: CupertinoButton(
                                  onPressed: () =>
                                      setState(() => hidden = !hidden),
                                  child: Text(hidden ? 'Show' : 'Hide')))
                        ]
                      ],
                      const SizedBox(height: 24),
                      CupertinoButton.filled(
                          onPressed: busy ? null : () => _run(_submit),
                          child: busy
                              ? const CupertinoActivityIndicator()
                              : Text(mode.action)),
                      if (mode == _Mode.login) ...[
                        _link('Forgot password?', _Mode.forgot),
                        _link('Create an account', _Mode.signup),
                        _link('I have a verification code', _Mode.verify)
                      ],
                      if (mode == _Mode.forgot)
                        _link('I have a reset code', _Mode.reset),
                      if (mode != _Mode.devices && mode != _Mode.login)
                        _link('Back to sign in', _Mode.login),
                    ])))));
  }
}
