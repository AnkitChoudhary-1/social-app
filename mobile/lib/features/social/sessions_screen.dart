import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/auth_api.dart';

class SessionsScreen extends StatefulWidget {
  const SessionsScreen(
      {super.key, required this.api, required this.onSignedOut});
  final AuthApi api;
  final VoidCallback onSignedOut;

  @override
  State<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends State<SessionsScreen> {
  List<Map<String, dynamic>> devices = [];
  bool busy = false, loading = true;
  String notice = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => loading = true);
    try {
      final items = await widget.api.sessionsList();
      if (mounted) {
        setState(() {
          devices = items;
          notice = '';
          loading = false;
        });
      }
    } on SessionExpired {
      if (mounted) widget.onSignedOut();
    } on AuthException catch (e) {
      if (mounted) {
        setState(() {
          notice = e.message;
          loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          notice = 'Unable to load active sessions.';
          loading = false;
        });
      }
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      notice = '';
    });
    try {
      await action();
    } on SessionExpired {
      if (mounted) widget.onSignedOut();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) {
        setState(
            () => notice = 'Could not complete the request. Please try again.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _confirmAction(String label, Future<void> Function() action,
      {bool signedOut = false}) async {
    final yes = await showCupertinoDialog<bool>(
        context: context,
        builder: (ctx) =>
            CupertinoAlertDialog(title: Text('$label?'), actions: [
              CupertinoDialogAction(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel')),
              CupertinoDialogAction(
                  isDestructiveAction: true,
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Confirm'))
            ]));
    if (yes == true && mounted) {
      await _run(() async {
        await action();
        if (signedOut && mounted) widget.onSignedOut();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Active sessions'),
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            if (loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CupertinoActivityIndicator()),
              )
            else if (notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Semantics(liveRegion: true, child: Text(notice)),
              ),
            if (!loading)
              for (final device in devices)
                CupertinoFormSection.insetGrouped(children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                        '${device['user_agent'] == '' ? 'Unknown device' : device['user_agent']}\nSigned in: ${device['created_at']}'),
                  ),
                  CupertinoButton(
                    onPressed: busy
                        ? null
                        : () => _confirmAction('Revoke session', () async {
                              await widget.api
                                  .revokeSession(device['id'] as String);
                              await _load();
                            }),
                    child: const Text('Revoke session'),
                  )
                ]),
            if (!loading && devices.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No active sessions found.'),
              ),
            if (!loading) ...[
              const SizedBox(height: 12),
              CupertinoButton(
                onPressed: busy
                    ? null
                    : () => _confirmAction(
                        'Sign out', () => widget.api.logout(),
                        signedOut: true),
                child: const Text('Sign out'),
              ),
              CupertinoButton(
                onPressed: busy
                    ? null
                    : () => _confirmAction(
                        'Sign out everywhere', () => widget.api.logoutAll(),
                        signedOut: true),
                child: const Text('Sign out everywhere'),
              ),
              CupertinoButton(
                onPressed: busy ? null : _load,
                child: const Text('Refresh sessions'),
              ),
            ]
          ],
        ),
      ),
    );
  }
}
