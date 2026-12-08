import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/auth_repo.dart';
import '../../state/providers.dart';
import '../../ui/icons.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: CircularProgressIndicator()));
}

class _Logo extends StatelessWidget {
  const _Logo();

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Container(
            width: 84,
            height: 84,
            decoration: const BoxDecoration(color: Color(0xFFCFE0EA), shape: BoxShape.circle),
            alignment: Alignment.center,
            child: const AppIcon(Ic.heart, size: 40, color: AppColors.primary),
          ),
          const SizedBox(height: 16),
          const Text('EmpathOS', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: AppColors.ink)),
        ],
      );
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      maxWidth: 520,
      safety: false,
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FilledButton(onPressed: () => context.push('/sign-up'), child: const Text('Create an account')),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: () => context.push('/sign-in'), child: const Text('I already have an account')),
        ],
      ),
      children: const [
        _Logo(),
        SizedBox(height: 28),
        Text(
          'Find a verified therapist, book a time that suits you, and meet by video.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, height: 1.4),
        ),
        SizedBox(height: 24),
        Muted(
          'EmpathOS is a wellness app, not a medical or emergency service. '
          'If you are in danger, call Rescue 1122.',
          align: TextAlign.center,
          size: 13,
        ),
      ],
    );
  }
}

/// Shared busy and error state for the three forms.
mixin _FormState<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  final formKey = GlobalKey<FormState>();
  bool busy = false;
  String? error;

  /// Validates the form and runs [action]; true when it went through.
  Future<bool> submit(Future<void> Function(AuthRepository auth) action) async {
    FocusScope.of(context).unfocus();
    if (!(formKey.currentState?.validate() ?? false)) return false;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action(ref.read(authRepoProvider));
      return true;
    } on AuthFailure catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (e) {
      if (mounted) setState(() => error = errorText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    return false;
  }
}

String? _emailCheck(String? v) {
  final s = (v ?? '').trim();
  if (s.isEmpty) return 'Enter your email.';
  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(s)) return 'Enter a valid email address.';
  return null;
}

class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> with _FormState {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _show = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Sign in',
      maxWidth: 520,
      safety: false,
      children: [
        Form(
          key: formKey,
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _email,
                  decoration: const InputDecoration(labelText: 'Email'),
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.next,
                  validator: _emailCheck,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _password,
                  decoration: InputDecoration(
                    labelText: 'Password',
                    suffixIcon: IconButton(
                      tooltip: _show ? 'Hide password' : 'Show password',
                      icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                      onPressed: () => setState(() => _show = !_show),
                    ),
                  ),
                  obscureText: !_show,
                  autofillHints: const [AutofillHints.password],
                  onFieldSubmitted: (_) => _signIn(),
                  validator: (v) => (v ?? '').isEmpty ? 'Enter your password.' : null,
                ),
                if (error != null) ...[const SizedBox(height: 14), Notice(error!, icon: Ic.alert, tone: Tone.danger)],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: busy ? null : _signIn,
                  child: busy ? const _Spinner() : const Text('Sign in'),
                ),
                const SizedBox(height: 6),
                TextButton(onPressed: () => context.push('/forgot'), child: const Text('Forgot password?')),
                TextButton(
                  onPressed: () => context.pushReplacement('/sign-up'),
                  child: const Text('New here? Create an account'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _signIn() => submit((auth) => auth.signIn(_email.text, _password.text));
}

class SignUpScreen extends ConsumerStatefulWidget {
  const SignUpScreen({super.key});

  @override
  ConsumerState<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends ConsumerState<SignUpScreen> with _FormState {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _show = false;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Create your account',
      maxWidth: 520,
      safety: false,
      children: [
        Form(
          key: formKey,
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _name,
                  decoration: const InputDecoration(
                    labelText: 'What should we call you?',
                    helperText: 'Your therapist sees this name, never your email.',
                  ),
                  textCapitalization: TextCapitalization.words,
                  autofillHints: const [AutofillHints.name],
                  textInputAction: TextInputAction.next,
                  maxLength: 40,
                  validator: (v) => (v ?? '').trim().isEmpty ? 'Enter a name.' : null,
                ),
                const SizedBox(height: 6),
                TextFormField(
                  controller: _email,
                  decoration: const InputDecoration(labelText: 'Email'),
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.next,
                  validator: _emailCheck,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _password,
                  decoration: InputDecoration(
                    labelText: 'Password',
                    helperText: 'At least 8 characters.',
                    suffixIcon: IconButton(
                      tooltip: _show ? 'Hide password' : 'Show password',
                      icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                      onPressed: () => setState(() => _show = !_show),
                    ),
                  ),
                  obscureText: !_show,
                  autofillHints: const [AutofillHints.newPassword],
                  onFieldSubmitted: (_) => _signUp(),
                  validator: (v) => (v ?? '').length < 8 ? 'Use at least 8 characters.' : null,
                ),
                if (error != null) ...[const SizedBox(height: 14), Notice(error!, icon: Ic.alert, tone: Tone.danger)],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: busy ? null : _signUp,
                  child: busy ? const _Spinner() : const Text('Create account'),
                ),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: () => context.pushReplacement('/sign-in'),
                  child: const Text('Already have an account? Sign in'),
                ),
                const SizedBox(height: 8),
                const Muted(
                  'EmpathOS is a wellness app, not a medical service. Nothing you share with a therapist '
                  'is visible to them unless you choose to share it.',
                  size: 13,
                  align: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _signUp() => submit((auth) => auth.signUp(_name.text, _email.text, _password.text));
}

class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> with _FormState {
  final _email = TextEditingController();
  bool _sent = false;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Reset your password',
      maxWidth: 520,
      safety: false,
      children: [
        Form(
          key: formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Muted("Enter your email and we'll send you a link to choose a new password."),
              const SizedBox(height: 16),
              TextFormField(
                controller: _email,
                decoration: const InputDecoration(labelText: 'Email'),
                keyboardType: TextInputType.emailAddress,
                validator: _emailCheck,
              ),
              if (error != null) ...[const SizedBox(height: 14), Notice(error!, icon: Ic.alert, tone: Tone.danger)],
              if (_sent) ...[
                const SizedBox(height: 14),
                const Notice(
                  "If there's an account for that email, we've sent a link to reset the password.",
                  icon: Ic.check,
                  tone: Tone.ok,
                ),
              ],
              const SizedBox(height: 20),
              FilledButton(
                onPressed: busy ? null : _send,
                child: busy ? const _Spinner() : const Text('Send reset link'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _send() async {
    final ok = await submit((auth) => auth.sendPasswordReset(_email.text));
    if (ok && mounted) setState(() => _sent = true);
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) =>
      const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white));
}
