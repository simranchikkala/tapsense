// lib/services/account_service.dart
//
// "Delete account" (required by the App Store and Google Play).
// 1. Server: Edge Function "delete-account" removes all rows + the login.
// 2. Phone:  forgets the wallet, deletes voice-note WAVs and drafts, clears
//            saved settings, then signs out.

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tapsense/services/ai_consent.dart';
import 'package:tapsense/services/bluetooth_service.dart';
import 'package:tapsense/services/debug_log.dart';
import 'package:tapsense/services/voice_drafts.dart';

class AccountService {
  /// Returns null on success, or an error message to show the user.
  static Future<String?> deleteAccount() async {
    final client = Supabase.instance.client;
    if (client.auth.currentSession == null) return 'You are not signed in.';

    try {
      final res = await client.functions
          .invoke('delete-account')
          .timeout(const Duration(seconds: 30));
      final ok = res.data is Map && (res.data as Map)['deleted'] == true;
      if (!ok) {
        dlog('ACCOUNT', 'delete-account unexpected reply: ${res.data}');
        return 'Could not delete your account. Please try again.';
      }
    } on FunctionException catch (e) {
      dlog('ACCOUNT', 'delete-account HTTP ${e.status}: ${e.details}');
      return 'Could not delete your account (error ${e.status}). '
          'Please try again.';
    } catch (e, st) {
      dlogError('ACCOUNT', e, st);
      return 'Could not reach the server. Check your connection and try again.';
    }

    await _clearLocalData();

    // The login no longer exists on the server; signOut may fail — ignore.
    try {
      await client.auth.signOut(scope: SignOutScope.local);
    } catch (_) {}
    dlog('ACCOUNT', 'account deleted');
    return null;
  }

  static Future<void> _clearLocalData() async {
    try {
      await walletBluetooth.forgetWallet();
    } catch (e, st) {
      dlogError('ACCOUNT', e, st);
    }
    try {
      final drafts = VoiceDrafts.instance;
      for (final d in List.of(drafts.drafts.value)) {
        await drafts.remove(d.id); // also deletes the WAV
      }
    } catch (e, st) {
      dlogError('ACCOUNT', e, st);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    } catch (e, st) {
      dlogError('ACCOUNT', e, st);
    }
    AiConsent.reset(); // ask again if they make a new account
  }
}