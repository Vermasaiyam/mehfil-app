import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/auth_service.dart';
import '../services/security_service.dart';
import '../theme.dart';

/// Open the sign-in / sign-up sheet. Shared so the first-run nudge and the
/// account screen open exactly the same sheet.
Future<void> showAuthSheet(BuildContext context) => showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => const AuthSheet(),
    );

/// Gate a feature that needs an account. If already signed in, returns true —
/// go ahead. If not, shows a prompt whose "Sign in" opens the auth sheet, and
/// returns false. [reason] completes "Sign in to …" (e.g. "start a jam").
Future<bool> requireSignIn(BuildContext context, String reason) async {
  if (context.read<AuthService>().user != null) return true;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppInk.c700,
      title: const Text('Sign in needed', style: TextStyle(color: Cream.c50)),
      content: Text(
        'Sign in to $reason. It stays free — this just needs an account so it '
        'can follow you across devices.',
        style: const TextStyle(color: Cream.c200, height: 1.4),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Not now', style: TextStyle(color: Cream.c400)),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          style: FilledButton.styleFrom(backgroundColor: Gold.c400, foregroundColor: AppInk.c900),
          child: const Text('Sign in'),
        ),
      ],
    ),
  );
  if (go == true && context.mounted) await showAuthSheet(context);
  return false;
}

/// Signing in — Google, or an email and password. An UPGRADE, never a gate:
/// everything works without it; this only makes your library follow you between
/// this app and the website.
enum _Mode { signIn, signUp, reset }

class AuthSheet extends StatefulWidget {
  const AuthSheet({super.key});

  @override
  State<AuthSheet> createState() => _AuthSheetState();
}

class _AuthSheetState extends State<AuthSheet> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  _Mode _mode = _Mode.signIn;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Protect the one screen with a password from screenshots / recording.
    SecurityService.setSecure(true);
  }

  @override
  void dispose() {
    SecurityService.setSecure(false);
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  AuthService get _auth => context.read<AuthService>();

  Future<void> _run(Future<AuthResult> Function() action) async {
    setState(() => _busy = true);
    final result = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    if (result.cancelled) return;
    final messenger = ScaffoldMessenger.of(context);
    if (result.ok) {
      Navigator.of(context).pop();
      if (result.message != null) {
        messenger.showSnackBar(SnackBar(content: Text(result.message!)));
      }
    } else if (result.message != null) {
      messenger.showSnackBar(SnackBar(content: Text(result.message!)));
    }
  }

  void _toast(String message) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message)));

  void _submitEmail() {
    final email = _email.text.trim();
    final password = _password.text;
    // Empty/trim/shape checks before we ever hit the network.
    if (email.isEmpty) return _toast('Enter your email.');
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      return _toast('Enter a valid email address.');
    }
    if (_mode != _Mode.reset) {
      if (password.isEmpty) return _toast('Enter your password.');
      if (_mode == _Mode.signUp && password.length < 6) {
        return _toast('Password must be at least 6 characters.');
      }
    }
    switch (_mode) {
      case _Mode.signIn:
        _run(() => _auth.signInWithEmail(email, password));
      case _Mode.signUp:
        _run(() => _auth.signUpWithEmail(email, password));
      case _Mode.reset:
        _run(() => _auth.sendReset(email));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final isReset = _mode == _Mode.reset;
    final title = switch (_mode) {
      _Mode.signIn => 'Welcome back',
      _Mode.signUp => 'Join Mehfil',
      _Mode.reset => 'Reset your password',
    };

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: Container(
          decoration: const BoxDecoration(
            color: AppInk.c800,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                      color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 18),
              Text(title,
                  style: const TextStyle(
                      color: Cream.c50, fontSize: 20, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              const Text(
                'Your library follows you everywhere.',
                style: TextStyle(color: Cream.c400, fontSize: 12.5, height: 1.4),
              ),
              const SizedBox(height: 18),
              if (!isReset) ...[
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _run(_auth.signInWithGoogle),
                  icon: Image.asset('assets/images/google.png',
                      width: 18, height: 18),
                  label: const Text('Continue with Google',
                      style: TextStyle(color: Cream.c50)),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.white24),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 16),
                Row(children: [
                  const Expanded(child: Divider(color: Colors.white12)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text('or', style: TextStyle(color: Cream.c600, fontSize: 12)),
                  ),
                  const Expanded(child: Divider(color: Colors.white12)),
                ]),
                const SizedBox(height: 16),
              ],
              _field(_email, 'Email', TextInputType.emailAddress),
              if (!isReset) ...[
                const SizedBox(height: 10),
                _field(_password, 'Password', TextInputType.visiblePassword,
                    obscure: true),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _submitEmail,
                style: FilledButton.styleFrom(
                  backgroundColor: Cream.c50,
                  foregroundColor: AppInk.c900,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppInk.c900))
                    : Text(switch (_mode) {
                        _Mode.signIn => 'Sign in',
                        _Mode.signUp => 'Create account',
                        _Mode.reset => 'Send reset link',
                      }),
              ),
              const SizedBox(height: 12),
              _links(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(TextEditingController c, String hint, TextInputType type,
      {bool obscure = false}) {
    return TextField(
      controller: c,
      obscureText: obscure,
      keyboardType: type,
      style: const TextStyle(color: Cream.c50),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: Cream.c600),
        filled: true,
        fillColor: AppInk.c700,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      ),
    );
  }

  Widget _links() {
    final children = <Widget>[];
    void link(String label, _Mode to) => children.add(TextButton(
          onPressed: () => setState(() => _mode = to),
          child: Text(label, style: TextStyle(color: Gold.c400, fontSize: 12.5)),
        ));

    switch (_mode) {
      case _Mode.signIn:
        link('New here? Create an account', _Mode.signUp);
        link('Forgot password?', _Mode.reset);
      case _Mode.signUp:
        link('Already have an account? Sign in', _Mode.signIn);
      case _Mode.reset:
        link('Back to sign in', _Mode.signIn);
    }
    return Wrap(alignment: WrapAlignment.center, children: children);
  }
}
