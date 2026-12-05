import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tapsense/app/theme.dart';
import 'package:tapsense/services/auth_service.dart';
import 'package:tapsense/widgets/password_rules.dart';

class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _loading = false;
  bool _hidePassword = true;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _signup() async {
    final name = _nameCtrl.text.trim();
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (name.isEmpty || email.isEmpty || password.isEmpty) {
      setState(() => _error = 'Fill in your name, email and password');
      return;
    }
    if (!email.contains('@') || !email.contains('.')) {
      setState(() => _error = 'Enter a valid email address');
      return;
    }
    if (!PasswordRules.isValid(password)) {
      setState(() => _error = PasswordRules.summary);
      return;
    }

    setState(() { _loading = true; _error = null; });
    try {
      await AuthService.signUp(name: name, email: email, password: password);
      if (!mounted) return;
      if (Supabase.instance.client.auth.currentSession != null) {
        context.go('/onboarding');
      } else {
        await _showCheckEmail(email);
        if (mounted) context.go('/login');
      }
    } catch (e) {
      if (mounted) setState(() => _error = _friendly(e.toString()));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _friendly(String raw) {
    final m = raw.toLowerCase();
    if (m.contains('already registered') || m.contains('already exists')) {
      return 'An account with this email already exists. Sign in instead.';
    }
    if (m.contains('password')) {
      return PasswordRules.summary;
    }
    if (m.contains('invalid') && m.contains('email')) {
      return 'Enter a valid email address.';
    }
    if (m.contains('rate') || m.contains('too many')) {
      return 'Too many attempts. Please wait a minute and try again.';
    }
    if (m.contains('socket') || m.contains('network') || m.contains('timeout')) {
      return 'Could not connect. Check your internet and try again.';
    }
    return 'Could not create the account. Please try again.';
  }

  Future<void> _showCheckEmail(String email) => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: kSurface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Check your email',
              style: TextStyle(color: kTextPrimary)),
          content: Text(
            'We sent a confirmation link to $email.\n\n'
            'Tap the link, then come back and sign in. '
            'Check your spam folder if you can\'t find it.',
            style: const TextStyle(color: kTextSecondary, height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK',
                  style: TextStyle(color: kAccent, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: AutofillGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Create account',
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800,
                          color: kTextPrimary)),
                  const SizedBox(height: 6),
                  const Text('Start tracking smarter',
                      style: TextStyle(fontSize: 15, color: kTextSecondary)),
                  const SizedBox(height: 40),
                  _label('Your name'),
                  TextField(
                    controller: _nameCtrl,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.name],
                    style: const TextStyle(color: kTextPrimary),
                    decoration: _decoration(),
                  ),
                  const SizedBox(height: 14),
                  _label('Email'),
                  TextField(
                    controller: _emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.email],
                    style: const TextStyle(color: kTextPrimary),
                    decoration: _decoration(),
                  ),
                  const SizedBox(height: 14),
                  _label('Password'),
                  TextField(
                    controller: _passwordCtrl,
                    obscureText: _hidePassword,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.newPassword],
                    onSubmitted: (_) => _loading ? null : _signup(),
                    onChanged: (_) => setState(() {}),
                    style: const TextStyle(color: kTextPrimary),
                    decoration: _decoration(
                      hint: 'At least ${PasswordRules.minLength} characters',
                      suffix: IconButton(
                        icon: Icon(
                          _hidePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          color: kTextSecondary,
                        ),
                        tooltip: _hidePassword ? 'Show password' : 'Hide password',
                        onPressed: () =>
                            setState(() => _hidePassword = !_hidePassword),
                      ),
                    ),
                  ),
                  PasswordChecklist(password: _passwordCtrl.text),
                  const SizedBox(height: 10),
                  if (_error != null)
                    Text(_error!,
                        style: const TextStyle(color: kError, fontSize: 13)),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity, height: 52,
                    child: ElevatedButton(
                      onPressed: _loading ? null : _signup,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kAccent,
                        foregroundColor: kTextPrimary,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      child: _loading
                          ? const SizedBox(width: 20, height: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: kTextPrimary))
                          : const Text('Create Account',
                              style: TextStyle(fontSize: 16,
                                  fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Center(
                    child: GestureDetector(
                      onTap: () => context.go('/login'),
                      child: const Text.rich(TextSpan(children: [
                        TextSpan(text: 'Already have an account? ',
                            style: TextStyle(color: kTextSecondary)),
                        TextSpan(text: 'Sign in',
                            style: TextStyle(color: kAccent,
                                fontWeight: FontWeight.w700)),
                      ])),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text, style: const TextStyle(fontSize: 13,
            fontWeight: FontWeight.w600, color: kTextSecondary)),
      );

  InputDecoration _decoration({String? hint, Widget? suffix}) => InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: kTextSecondary),
        filled: true,
        fillColor: kSurface,
        suffixIcon: suffix,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: kBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: kBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: kAccent),
        ),
      );
}