import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tapsense/app/theme.dart';
import 'package:tapsense/widgets/password_rules.dart';

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _emailCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _pass2Ctrl = TextEditingController();

  bool _codeSent = false;
  bool _busy = false;
  bool _hidePass = true;
  String? _err;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _codeCtrl.dispose();
    _passCtrl.dispose();
    _pass2Ctrl.dispose();
    super.dispose();
  }

  String get _email => _emailCtrl.text.trim().toLowerCase();

  Future<void> _sendCode() async {
    if (!_email.contains('@')) {
      setState(() => _err = 'Enter the email you signed up with');
      return;
    }
    setState(() { _busy = true; _err = null; });
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(_email);
      if (!mounted) return;
      setState(() { _codeSent = true; _busy = false; });
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() { _busy = false; _err = _friendly(e.message); });
    } catch (_) {
      if (!mounted) return;
      setState(() { _busy = false; _err = 'Could not send the code. Check your connection.'; });
    }
  }

  Future<void> _resetPassword() async {
    final code = _codeCtrl.text.trim();
    final pass = _passCtrl.text;
    if (code.length < 6) {
      setState(() => _err = 'Enter the code from the email');
      return;
    }
    if (!PasswordRules.isValid(pass)) {
      setState(() => _err = PasswordRules.summary);
      return;
    }
    if (pass != _pass2Ctrl.text) {
      setState(() => _err = 'Passwords do not match');
      return;
    }

    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final auth = Supabase.instance.client.auth;
    setState(() { _busy = true; _err = null; });

    try {
      await auth.verifyOTP(email: _email, token: code, type: OtpType.recovery);
      await auth.updateUser(UserAttributes(password: pass));
      await auth.signOut();
      router.go('/login');
      messenger.showSnackBar(const SnackBar(
        content: Text('Password changed. Log in with your new password.'),
        backgroundColor: kAccent,
      ));
    } on AuthException catch (e) {
      if (mounted) setState(() { _busy = false; _err = _friendly(e.message); });
    } catch (_) {
      if (mounted) {
        setState(() { _busy = false; _err = 'Something went wrong. Please try again.'; });
      }
    }
  }

  String _friendly(String msg) {
    final m = msg.toLowerCase();
    if (m.contains('expired') || m.contains('invalid')) {
      return 'That code is wrong or has expired. Send a new one.';
    }
    if (m.contains('rate') || m.contains('seconds')) {
      return 'Please wait a minute before asking for another code.';
    }
    if (m.contains('same') || m.contains('different from')) {
      return 'Choose a password different from your old one.';
    }
    if (m.contains('weak') || m.contains('characters')) {
      return PasswordRules.summary;
    }
    return msg;
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? kBg : kBgLight;
    final surface = dark ? kSurface : kSurfaceLight;
    final border = dark ? kBorder : kBorderLight;
    final textP = dark ? kTextPrimary : kTextPrimaryLight;
    final textS = dark ? kTextSecondary : kTextSecondaryLight;
    final textM = dark ? kTextMuted : kTextMutedLight;

    InputDecoration dec(String hint, {Widget? suffix}) => InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: textM),
          filled: true,
          fillColor: surface,
          suffixIcon: suffix,
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: border)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: kAccent, width: 1.5)),
        );

    final eye = IconButton(
      icon: Icon(_hidePass ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          color: textM),
      tooltip: _hidePass ? 'Show password' : 'Hide password',
      onPressed: () => setState(() => _hidePass = !_hidePass),
    );

    Widget label(String t) => Padding(
          padding: const EdgeInsets.only(bottom: 6, top: 16),
          child: Text(t,
              style: TextStyle(color: textM, fontSize: 12, fontWeight: FontWeight.w600)),
        );

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: BackButton(color: textP),
        title: Text('Reset password',
            style: TextStyle(color: textP, fontWeight: FontWeight.w700)),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
          children: [
            Text(
              _codeSent
                  ? 'We sent a code to $_email. Enter it below with your new password. '
                      'Check your spam folder if it doesn\'t arrive.'
                  : 'Enter the email you signed up with and we\'ll send you a code '
                      'to set a new password.',
              style: TextStyle(color: textS, fontSize: 14, height: 1.4),
            ),
            label('Email'),
            TextField(
              controller: _emailCtrl,
              enabled: !_codeSent,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              style: TextStyle(color: textP),
              decoration: dec('you@example.com'),
            ),
            if (_codeSent) ...[
              label('Code from the email'),
              TextField(
                controller: _codeCtrl,
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                maxLength: 10,
                style: TextStyle(color: textP, letterSpacing: 4, fontSize: 18),
                decoration: dec('123456').copyWith(counterText: ''),
              ),
              label('New password'),
              TextField(
                controller: _passCtrl,
                obscureText: _hidePass,
                autofillHints: const [AutofillHints.newPassword],
                onChanged: (_) => setState(() {}),
                style: TextStyle(color: textP),
                decoration: dec('At least ${PasswordRules.minLength} characters',
                    suffix: eye),
              ),
              PasswordChecklist(password: _passCtrl.text),
              label('Confirm new password'),
              TextField(
                controller: _pass2Ctrl,
                obscureText: _hidePass,
                style: TextStyle(color: textP),
                decoration: dec('Type it again', suffix: eye),
              ),
            ],
            if (_err != null) ...[
              const SizedBox(height: 12),
              Text(_err!,
                  style: TextStyle(color: dark ? kError : kErrorLight, fontSize: 13)),
            ],
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _busy ? null : (_codeSent ? _resetPassword : _sendCode),
                style: ElevatedButton.styleFrom(
                  backgroundColor: kAccent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: _busy
                    ? const SizedBox(
                        width: 20, height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Text(_codeSent ? 'Set new password' : 'Send code',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ),
            if (_codeSent)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _codeSent = false;
                          _codeCtrl.clear();
                          _err = null;
                        }),
                child: Text('Use a different email or send a new code',
                    style: TextStyle(color: textS)),
              ),
          ],
        ),
      ),
    );
  }
}