// lib/services/wallet_voice_sync.dart
//
// Firmware v1: the wallet pushes each recording as soon as button D1 is
// released (bluetooth_service.dart → voiceClips, already CRC-checked and
// wrapped as WAV). Each clip is saved and turned into a draft to review.
//
//   clip → save voice_<timestamp>.wav → Wallet Activity "voice note"
//        → parse with Gemini (only if AI is on) → draft + notification
//        (attached to a QR draft instead, if recorded just after one)
//
// The wallet discards a recording if the phone isn't connected when it ends,
// so there is nothing to "sync" later — syncNow() just reports that.
//
// Start once in main():  WalletVoiceSync.instance.start();

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'ai_service.dart';
import 'app_notifications.dart';
import 'bluetooth_service.dart';
import 'debug_log.dart';
import 'voice_drafts.dart';
import 'wallet_activity.dart';

class WalletVoiceSync {
  WalletVoiceSync._();
  static final WalletVoiceSync instance = WalletVoiceSync._();

  /// True while a recording is arriving from the wallet (screens show a spinner).
  ValueNotifier<bool> get syncing => walletBluetooth.receivingAudio;

  StreamSubscription<WalletVoiceClip>? _sub;

  void start() {
    _sub ??= walletBluetooth.voiceClips.listen((clip) {
      unawaited(_handleClip(clip));
    });
  }

  /// Kept for the "Sync now" button: recordings arrive automatically.
  Future<void> syncNow() async {
    dlog('VOICE_SYNC',
        walletBluetooth.isConnected
            ? 'nothing to fetch — the wallet sends each recording when you release the button'
            : 'wallet not connected — recordings made while disconnected are not kept');
  }

  Future<void> _handleClip(WalletVoiceClip clip) async {
    try {
      final ts = clip.recordedAt.toUtc().millisecondsSinceEpoch;
      final dir = Directory(
          '${(await getApplicationDocumentsDirectory()).path}/voice_notes');
      if (!await dir.exists()) await dir.create(recursive: true);
      final file = File('${dir.path}/voice_$ts.wav');
      await file.writeAsBytes(clip.wav, flush: true);
      dlog('VOICE_SYNC', 'voice note saved (${clip.wav.length} bytes, '
          '${(clip.duration.inMilliseconds / 1000).toStringAsFixed(1)} s) → ${file.path}');

      WalletActivity.instance
          .record(type: 'voiceNote', label: 'Voice note received from wallet');

      await _parseIntoDraft(file, clip.recordedAt, 'wallet_$ts');
    } catch (e, st) {
      dlogError('VOICE_SYNC', e, st);
    }
  }

  Future<void> _parseIntoDraft(File file, DateTime recordedAt, String id) async {
    VoiceSpend spend;
    try {
      spend = await AiService.parseSpendAudio(file);
    } catch (e, st) {
      dlogError('VOICE_SYNC', e, st);
      spend = VoiceSpend(transcript: AiService.voicePlaceholder);
    }

    // Recorded just after a detected QR payment? Then it describes that
    // payment — attach it to the QR draft instead of making a second draft.
    final qr = VoiceDrafts.instance.qrDraftNear(recordedAt);
    if (qr != null) {
      await VoiceDrafts.instance.replace(qr.copyWith(
        filePath: file.path,
        transcript: spend.transcript,
        amount: spend.amount ?? qr.amount,
        merchant: spend.merchant ?? qr.merchant,
        categoryId: spend.categoryId,
        paymentMode: spend.paymentMode ?? 'sgqr',
        usedAi: spend.usedAi,
      ));
      dlog('VOICE_SYNC', 'voice note attached to QR payment draft ${qr.id}');
      await AppNotifications.voiceLogRecorded(
          'Details added to your QR payment: '
          '${spend.usedAi ? spend.summary : 'tap to review'}');
      return;
    }

    await VoiceDrafts.instance.add(VoiceDraft(
      id: id,
      filePath: file.path,
      recordedAt: recordedAt,
      transcript: spend.transcript,
      amount: spend.amount,
      merchant: spend.merchant,
      categoryId: spend.categoryId,
      paymentMode: spend.paymentMode,
      usedAi: spend.usedAi,
    ));
    await AppNotifications.voiceLogRecorded(
        'Voice log from wallet: ${spend.usedAi ? spend.summary : 'tap to review'}');
  }
}