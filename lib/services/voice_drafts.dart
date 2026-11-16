// lib/services/voice_drafts.dart
//
// Wallet logs waiting for review. Two kinds of DRAFT, shown in one queue:
//   - 'voice': a voice note recorded on the wallet (has a WAV file)
//   - 'qr'   : a QR payment detected by the wallet's scan pose + a payment
//              app being open (no amount yet). If a wallet voice note is
//              recorded within a few minutes after it, the two are merged.
// Nothing becomes a transaction until the user confirms. Stored on the phone
// only (shared_preferences JSON + WAV files); nothing is uploaded.
//
// Load once in main():  await VoiceDrafts.instance.load();

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'debug_log.dart';

class VoiceDraft {
  VoiceDraft({
    required this.id,
    this.filePath = '',
    required this.recordedAt,
    this.transcript = '',
    this.amount,
    this.merchant,
    this.categoryId = 'other',
    this.paymentMode,
    this.usedAi = false,
    this.kind = 'voice',
    this.appLabel,
  });

  final String id;

  /// WAV file on the phone; empty for a QR draft without a voice note.
  final String filePath;
  final DateTime recordedAt;
  final String transcript;
  final double? amount;
  final String? merchant;
  final String categoryId;
  final String? paymentMode;
  final bool usedAi;

  /// 'voice' or 'qr'.
  final String kind;

  /// QR drafts: the payment app that was open (e.g. "DBS PayLah!").
  final String? appLabel;

  bool get hasAudio => filePath.isNotEmpty;
  bool get isQr => kind == 'qr';

  VoiceDraft copyWith({
    String? filePath,
    String? transcript,
    double? amount,
    String? merchant,
    String? categoryId,
    String? paymentMode,
    bool? usedAi,
  }) =>
      VoiceDraft(
        id: id,
        filePath: filePath ?? this.filePath,
        recordedAt: recordedAt,
        transcript: transcript ?? this.transcript,
        amount: amount ?? this.amount,
        merchant: merchant ?? this.merchant,
        categoryId: categoryId ?? this.categoryId,
        paymentMode: paymentMode ?? this.paymentMode,
        usedAi: usedAi ?? this.usedAi,
        kind: kind,
        appLabel: appLabel,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'filePath': filePath,
        'recordedAt': recordedAt.toIso8601String(),
        'transcript': transcript,
        'amount': amount,
        'merchant': merchant,
        'categoryId': categoryId,
        'paymentMode': paymentMode,
        'usedAi': usedAi,
        'kind': kind,
        'appLabel': appLabel,
      };

  factory VoiceDraft.fromJson(Map<String, dynamic> j) => VoiceDraft(
        id: j['id'] as String,
        filePath: j['filePath']?.toString() ?? '',
        recordedAt: DateTime.tryParse(j['recordedAt']?.toString() ?? '') ??
            DateTime.now(),
        transcript: j['transcript']?.toString() ?? '',
        amount: (j['amount'] as num?)?.toDouble(),
        merchant: j['merchant'] as String?,
        categoryId: j['categoryId']?.toString() ?? 'other',
        paymentMode: j['paymentMode'] as String?,
        usedAi: j['usedAi'] == true,
        kind: j['kind']?.toString() ?? 'voice',
        appLabel: j['appLabel'] as String?,
      );
}

class VoiceDrafts {
  VoiceDrafts._();
  static final VoiceDrafts instance = VoiceDrafts._();

  static const _prefsKey = 'wallet_voice_drafts_v1';

  /// Newest first. Listen to this to show counts / lists.
  final ValueNotifier<List<VoiceDraft>> drafts =
      ValueNotifier<List<VoiceDraft>>(const []);

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null) return;
      final list = (jsonDecode(raw) as List)
          .map((e) => VoiceDraft.fromJson(Map<String, dynamic>.from(e)))
          // Drop voice drafts whose audio file has gone (e.g. data cleared)
          .where((d) => !d.hasAudio || File(d.filePath).existsSync())
          .toList()
        ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
      drafts.value = list;
      dlog('VOICE_SYNC', '${list.length} draft(s) waiting for review');
    } catch (e, st) {
      dlogError('VOICE_SYNC', e, st);
    }
  }

  Future<void> add(VoiceDraft d) async {
    final list = [d, ...drafts.value.where((x) => x.id != d.id)]
      ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    drafts.value = list;
    await _save();
  }

  Future<void> replace(VoiceDraft d) => add(d);

  /// A QR draft without a voice note, detected between [before] and [after]
  /// around [at] — used to attach a wallet voice note to it.
  VoiceDraft? qrDraftNear(DateTime at,
      {Duration before = const Duration(minutes: 1),
      Duration after = const Duration(minutes: 5)}) {
    for (final d in drafts.value) {
      if (!d.isQr || d.hasAudio) continue;
      final diff = at.difference(d.recordedAt);
      if (diff >= -before && diff <= after) return d;
    }
    return null;
  }

  /// Removes the draft and (by default) its WAV file.
  Future<void> remove(String id, {bool deleteFile = true}) async {
    final d = drafts.value.where((x) => x.id == id).firstOrNull;
    drafts.value = drafts.value.where((x) => x.id != id).toList();
    await _save();
    if (d != null && deleteFile && d.hasAudio) {
      try {
        final f = File(d.filePath);
        if (await f.exists()) await f.delete();
      } catch (e, st) {
        dlogError('VOICE_SYNC', e, st);
      }
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _prefsKey, jsonEncode(drafts.value.map((d) => d.toJson()).toList()));
    } catch (e, st) {
      dlogError('VOICE_SYNC', e, st);
    }
  }
}