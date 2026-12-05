// lib/services/bluetooth_service.dart
//
// TapSense wallet over Bluetooth LE — firmware protocol v1 (BLE_PROTOCOL.md).
//
// Transport: Nordic UART Service (NUS)
//   service 6E400001-…  RX 6E400002-… (app → wallet: text commands)
//                       TX 6E400003-… (wallet → app: text lines + raw audio)
//   Board advertises as "ESP32S3-Sensor". No pairing/bonding.
//
// TX is a byte stream: notifications are joined and split on '\n'. After
// "EVT AUDIO BEGIN … bytes=N …" the next N bytes are raw PCM (may contain
// '\n'), then text resumes.
//
// What the app does with each message:
//   EVT HELLO        → logged; "IMU ON" is sent (for scan-pose detection)
//   EVT NFC uid=…    → WalletEvent terminalTap (card tapped)
//   EVT IMU r/p/y    → imu notifier + scan-pose detector → WalletEvent scanPose
//   EVT AUDIO …      → 16-bit PCM checked with CRC-32 → WAV → voiceClips stream
//   EVT VIB DONE     → logged
//   OK … / ERR …     → logged (Debug log, tag BLE)
//
// Buzz levels → VIB commands (timed by the app, since a new VIB replaces the
// running one): normal = 1 × 300 ms, near limit = 2 × 200 ms, over = 1 × 1 s.
//
// Not in firmware v1 (kept so screens still compile): battery level
// (batteryPercent stays null → badge hidden), notes waiting, time sync,
// request/delete note. The ⚗ simulators in Wallet Events still work.
//
// Public API used by screens is unchanged: scan(), stopScan(), connect(),
// disconnect(), forgetWallet(), initAutoReconnect(), isConnected, connected,
// reconnecting, events, buzzes, buzz(), testBuzz(), sendBuzzForBudget(),
// sendBuzzLevel(), scanError, debugSimulate…().
// New: voiceClips, receivingAudio, firmwareInfo, imu, sendRaw().

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ble_platform.dart';
import 'crc32.dart';
import 'debug_log.dart';
import 'platform_caps.dart';

/// A finished voice recording from the wallet, already wrapped as a WAV file.
class WalletVoiceClip {
  WalletVoiceClip(this.wav, this.recordedAt, this.duration);
  final Uint8List wav;
  final DateTime recordedAt;
  final Duration duration;
}

/// Latest IMU reading (degrees).
class ImuReading {
  ImuReading(this.roll, this.pitch, this.yaw, this.at);
  final double roll, pitch, yaw;
  final DateTime at;
  @override
  String toString() =>
      'roll ${roll.toStringAsFixed(1)}°, pitch ${pitch.toStringAsFixed(1)}°, '
      'yaw ${yaw.toStringAsFixed(1)}°';
}

class WalletBluetooth {
  // ── Nordic UART Service ─────────────────────────────────────────────────────
  static const String SERVICE_UUID = '6E400001-B5A3-F393-E0A9-E50E24DCCA9E';
  static const String RX_UUID      = '6E400002-B5A3-F393-E0A9-E50E24DCCA9E';
  static const String TX_UUID      = '6E400003-B5A3-F393-E0A9-E50E24DCCA9E';
  static const String advertisedName = 'ESP32S3-Sensor';

  static final Guid _serviceGuid = Guid(SERVICE_UUID);
  static final Guid _rxGuid      = Guid(RX_UUID);
  static final Guid _txGuid      = Guid(TX_UUID);

  // ── Buzz levels ─────────────────────────────────────────────────────────────
  /// Single short buzz — within budget.
  static const int kBuzzNormal    = 0x01;
  /// Double buzz — over 80% of the budget.
  static const int kBuzzNearLimit = 0x02;
  /// Long buzz — over budget.
  static const int kBuzzOverLimit = 0x03;

  // Old binary-protocol constants (unused by firmware v1; kept for compatibility).
  static const int pktHeader = 0x10;
  static const int pktData   = 0x11;
  static const int pktEnd    = 0x12;
  static const int noNotesId = 0xFFFF;

  // ── Scan-pose detection (tune with the real wallet) ─────────────────────────
  // The board sends one IMU reading per second. A "scan pose" = the wallet
  // tilted upright (|pitch| or |roll| ≥ [poseUprightDeg]) for [poseHoldSamples]
  // readings in a row, after having been fairly flat (< [poseFlatDeg]) within
  // the last [poseArmWindow]. Each change of state is written to the Debug log
  // with the angles, so the thresholds can be adjusted from real data.
  static double poseUprightDeg = 50;
  static double poseFlatDeg = 30;
  static int poseHoldSamples = 2;
  static Duration poseArmWindow = const Duration(seconds: 15);

  BluetoothDevice? _device;
  BluetoothCharacteristic? _rxChar;
  StreamSubscription<BluetoothConnectionState>? _connSub;

  final _eventController = StreamController<WalletEvent>.broadcast();
  final _buzzController  = StreamController<int>.broadcast();
  final _audioController = StreamController<List<int>>.broadcast();
  final _clipController  = StreamController<WalletVoiceClip>.broadcast();
  final _lineController  = StreamController<String>.broadcast();

  /// Wallet events (card tapped, scan pose, …).
  Stream<WalletEvent> get events => _eventController.stream;

  /// Emits the buzz level (0x01–0x03) every time a buzz is sent.
  Stream<int> get buzzes => _buzzController.stream;

  /// Old protocol only — firmware v1 never emits here. Use [voiceClips].
  Stream<List<int>> get audioPackets => _audioController.stream;

  /// Voice recordings pushed by the wallet (after the D1 button is released).
  Stream<WalletVoiceClip> get voiceClips => _clipController.stream;

  /// Every text line received from the wallet (for a debug console).
  Stream<String> get lines => _lineController.stream;

  /// Why the last scan couldn't start ('' when fine).
  final ValueNotifier<String> scanError = ValueNotifier<String>('');

  /// True while connected to a wallet that exposes the UART service.
  final ValueNotifier<bool> connected = ValueNotifier<bool>(false);

  /// Not reported by firmware v1 → stays null (badge hidden).
  final ValueNotifier<int?> batteryPercent = ValueNotifier<int?>(null);

  /// Not used by firmware v1 (the wallet pushes recordings itself).
  final ValueNotifier<int> pendingNotes = ValueNotifier<int>(0);

  /// True while a recording is being uploaded from the wallet.
  final ValueNotifier<bool> receivingAudio = ValueNotifier<bool>(false);

  /// From EVT HELLO, e.g. "ESP32S3-Sensor fw 1.0.0 (protocol 1)".
  final ValueNotifier<String?> firmwareInfo = ValueNotifier<String?>(null);

  /// Latest IMU reading (null until the first one).
  final ValueNotifier<ImuReading?> imu = ValueNotifier<ImuReading?>(null);

  /// Kept for compatibility (firmware v1 has no clock).
  DateTime? lastTimeSync;

  bool get isConnected => _device?.isConnected == true;

  /// True once connected to a device exposing the UART service.
  bool get hasWalletService => _rxChar != null;

  // ── Pairing-list helpers ───────────────────────────────────────────────────

  /// True if the device looks like a TapSense wallet (name or service UUID).
  /// Only TapSense wallets: advertised as "ESP32S3-Sensor" (firmware v1) or
  /// any name starting with "TapSense" (for a later firmware rename).
  static bool isLikelyWallet(ScanResult r) {
    final names = [r.advertisementData.advName, r.device.platformName];
    return names.any((n) =>
        n == advertisedName || n.toLowerCase().startsWith('tapsense'));
  }

  /// Best available name. iOS often reports empty names for nearby devices.
  static String displayName(ScanResult r) {
    final adv = r.advertisementData.advName;
    final name = adv.isNotEmpty ? adv : r.device.platformName;
    if (name == advertisedName) return 'TapSense Wallet ($advertisedName)';
    if (name.isNotEmpty) return name;
    final id = r.device.remoteId.str;
    return 'Unknown device (${id.length > 8 ? id.substring(0, 8) : id})';
  }

  // ── Scan ───────────────────────────────────────────────────────────────────

  /// Nearby TapSense wallets only (other Bluetooth devices are hidden).
  Stream<List<ScanResult>> scan() {
    unawaited(_startScan());
    return FlutterBluePlus.scanResults
        .map((list) => list.where(isLikelyWallet).toList());
  }

  Future<void> _startScan() async {
    scanError.value = '';

    if (!await requestBlePermissionsIfNeeded()) {
      scanError.value = 'Bluetooth permission denied.';
      dlog('BLE', 'scan not started: permission denied');
      return;
    }

    final ready = await ensureBluetoothReady();
    if (ready != BleReadiness.ready) {
      scanError.value = bleUserMessage(ready);
      dlog('BLE', 'scan not started: ${ready.name}');
      return;
    }

    try {
      dlog('BLE', 'scan start');
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 10));
    } catch (e, st) {
      scanError.value = 'Could not start scanning. Please try again.';
      dlogError('BLE', e, st);
    }
  }

  void stopScan() {
    FlutterBluePlus.stopScan().catchError((Object e) {
      dlog('BLE', 'stopScan: $e');
    });
  }

  // ── Connect / auto-reconnect ───────────────────────────────────────────────

  static const _savedIdKey = 'tapsense_wallet_remote_id_v1';

  /// True while waiting for the remembered wallet to come back in range.
  final ValueNotifier<bool> reconnecting = ValueNotifier<bool>(false);

  /// Id of the remembered wallet (per phone: on iOS it isn't the MAC address).
  String? savedWalletId;

  bool _autoReconnect = true;
  bool _wasConnected = false;
  Future<bool>? _setupFuture;
  StreamSubscription<BluetoothAdapterState>? _adapterSub;

  Future<bool> connect(BluetoothDevice device) async {
    try {
      if (FlutterBluePlus.isScanningNow) {
        await FlutterBluePlus.stopScan();
      }
      final old = _device;
      if (old != null && old.remoteId != device.remoteId) {
        await disconnect();
      }

      _autoReconnect = true;
      _attach(device);
      dlog('BLE', 'connecting to ${device.remoteId.str}');
      // (TapSense wallets only — anything else is disconnected in _doSetup.)
      await device.connect(timeout: const Duration(seconds: 10));
      return await _setup(device);
    } catch (e, st) {
      dlogError('BLE', e, st);
      return false;
    }
  }

  /// Disconnects. Auto-reconnect pauses until the next manual pairing or app
  /// restart. With [forget], the remembered wallet is also cleared.
  Future<void> disconnect({bool forget = false}) async {
    _autoReconnect = false;
    reconnecting.value = false;
    try {
      await _device?.disconnect();
    } catch (e, st) {
      dlogError('BLE', e, st);
    }
    await _connSub?.cancel();
    _connSub = null;
    _device = null;
    _wasConnected = false;
    _clearConnection();
    if (forget) await _saveWalletId(null);
    dlog('BLE', forget ? 'disconnected and wallet forgotten' : 'disconnected');
  }

  /// Forget the paired wallet (Settings → Forget wallet).
  Future<void> forgetWallet() => disconnect(forget: true);

  /// Call once at app start (main.dart). Reconnects to the remembered wallet
  /// now and whenever Bluetooth is switched back on.
  Future<void> initAutoReconnect() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      savedWalletId = prefs.getString(_savedIdKey);
      if (savedWalletId == null) {
        dlog('BLE', 'auto-reconnect: no wallet paired yet');
        return;
      }
      dlog('BLE', 'auto-reconnect: remembered wallet $savedWalletId');
      await _adapterSub?.cancel();
      _adapterSub = FlutterBluePlus.adapterState.listen((s) {
        if (s == BluetoothAdapterState.on) {
          _reconnectToSaved();
        } else if (s == BluetoothAdapterState.off) {
          reconnecting.value = false;
        }
      });
    } catch (e, st) {
      dlogError('BLE', e, st);
    }
  }

  Future<void> _reconnectToSaved() async {
    final id = savedWalletId;
    if (id == null || !_autoReconnect || connected.value) return;
    if (PlatformCaps.needsBlePermissionRequest &&
        !await Permission.bluetoothConnect.isGranted) {
      dlog('BLE', 'auto-reconnect skipped: Bluetooth permission not granted');
      return;
    }
    try {
      final device = _device?.remoteId.str == id
          ? _device!
          : BluetoothDevice.fromId(id);
      _attach(device);
      reconnecting.value = true;
      dlog('BLE', 'auto-reconnect: waiting for wallet $id');
      await device.connect(autoConnect: true, mtu: null);
    } catch (e, st) {
      reconnecting.value = false;
      dlogError('BLE', e, st);
    }
  }

  void _attach(BluetoothDevice device) {
    if (_device?.remoteId == device.remoteId && _connSub != null) return;
    _connSub?.cancel();
    _device = device;
    _wasConnected = false;
    _connSub = device.connectionState.listen((s) {
      dlog('BLE', 'connection: ${s.name}');
      if (s == BluetoothConnectionState.connected) {
        _wasConnected = true;
        unawaited(_setup(device));
      } else if (s == BluetoothConnectionState.disconnected) {
        _clearConnection();
        if (_wasConnected) {
          _wasConnected = false;
          final willRetry = _autoReconnect && savedWalletId == device.remoteId.str;
          reconnecting.value = willRetry;
          if (willRetry) {
            dlog('BLE', 'connection lost — will reconnect when the wallet is back in range');
            unawaited(_reconnectToSaved());
          }
        }
      }
    });
  }

  /// Discovery + MTU + notifications + IMU ON. Safe to call twice at once.
  Future<bool> _setup(BluetoothDevice device) {
    return _setupFuture ??= _doSetup(device).whenComplete(() => _setupFuture = null);
  }

  Future<bool> _doSetup(BluetoothDevice device) async {
    if (connected.value) return true;
    try {
      // MTU first: with 23 bytes audio uploads are ~10× slower.
      await requestMtuIfSupported(device, 247);
      dlog('BLE', 'MTU ${device.mtuNow}');

      final found = await _discoverServices(device);
      if (!found) {
        // Not a TapSense wallet → don't stay connected or remember it.
        dlog('BLE', 'not a TapSense wallet (UART service missing) — disconnecting');
        _autoReconnect = false;
        try {
          await device.disconnect();
        } catch (_) {}
        return false;
      }

      await _saveWalletId(device.remoteId.str);
      reconnecting.value = false;
      connected.value = true;

      // IMU stream for scan-pose detection (stops on disconnect → resend).
      await sendRaw('IMU ON');
      return true;
    } catch (e, st) {
      dlogError('BLE', e, st);
      return false;
    }
  }

  Future<void> _saveWalletId(String? id) async {
    savedWalletId = id;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (id == null) {
        await prefs.remove(_savedIdKey);
      } else {
        await prefs.setString(_savedIdKey, id);
      }
    } catch (e, st) {
      dlogError('BLE', e, st);
    }
  }

  void _clearConnection() {
    _rxChar = null;
    connected.value = false;
    batteryPercent.value = null;
    firmwareInfo.value = null;
    // Protocol: after a drop, start parsing from a clean state.
    _buf.clear();
    if (_audioLeft > 0) dlog('BLE', 'audio upload cut off by disconnect');
    _audioLeft = 0;
    _audio = null;
    receivingAudio.value = false;
    _resetPose();
  }

  // ── Service discovery ──────────────────────────────────────────────────────

  Future<bool> _discoverServices(BluetoothDevice device) async {
    final services = await device.discoverServices();
    dlog('BLE', 'services: ${services.map((s) => s.uuid.toString()).join(', ')}');

    BluetoothCharacteristic? tx;
    for (final service in services) {
      if (service.uuid != _serviceGuid) continue;
      for (final char in service.characteristics) {
        if (char.uuid == _rxGuid) {
          _rxChar = char;
          dlog('BLE', 'RX found (write=${char.properties.write}, '
              'writeNoResp=${char.properties.writeWithoutResponse})');
        } else if (char.uuid == _txGuid) {
          tx = char;
        }
      }
    }
    if (_rxChar == null || tx == null) return false;

    _buf.clear();
    _audioLeft = 0;
    final sub = tx.onValueReceived.listen(_onTx);
    device.cancelWhenDisconnected(sub);
    await tx.setNotifyValue(true); // board replies with EVT HELLO
    dlog('BLE', 'TX notifications on');
    return true;
  }

  // ── Incoming byte stream ───────────────────────────────────────────────────

  final List<int> _buf = [];
  int _audioLeft = 0;          // raw audio bytes still expected
  BytesBuilder? _audio;
  int _audioCrc = 0;
  int _audioRate = 16000;
  int _audioBits = 16;
  int _audioChannels = 1;
  DateTime? _audioStartedAt;

  void _onTx(List<int> data) {
    if (data.isEmpty) return;
    _buf.addAll(data);
    try {
      while (_buf.isNotEmpty) {
        if (_audioLeft > 0) {
          final take = _audioLeft < _buf.length ? _audioLeft : _buf.length;
          _audio!.add(_buf.sublist(0, take));
          _buf.removeRange(0, take);
          _audioLeft -= take;
          if (_audioLeft > 0) return; // wait for more
          _finishAudio();
          continue;
        }
        final nl = _buf.indexOf(0x0A);
        if (nl < 0) {
          if (_buf.length > 4096) {
            dlog('BLE', 'dropping ${_buf.length} bytes with no line end');
            _buf.clear();
          }
          return;
        }
        final line = ascii
            .decode(_buf.sublist(0, nl), allowInvalid: true)
            .replaceAll('\r', '')
            .trim();
        _buf.removeRange(0, nl + 1);
        if (line.isNotEmpty) _handleLine(line);
      }
    } catch (e, st) {
      dlogError('BLE', e, st);
      _buf.clear();
      _audioLeft = 0;
      receivingAudio.value = false;
    }
  }

  void _handleLine(String line) {
    _lineController.add(line);
    final parts = line.split(' ');
    final kv = <String, String>{};
    for (final p in parts) {
      final i = p.indexOf('=');
      if (i > 0) kv[p.substring(0, i).toLowerCase()] = p.substring(i + 1);
    }

    if (parts.first == 'OK') {
      if (parts.length < 2 || parts[1] != 'PING') dlog('BLE', '<- $line');
      return;
    }
    if (parts.first == 'ERR') {
      dlog('BLE', 'wallet rejected a command: $line');
      return;
    }
    if (parts.first != 'EVT' || parts.length < 2) {
      dlog('BLE', '<- (unrecognised) $line');
      return;
    }

    switch (parts[1]) {
      case 'HELLO':
        firmwareInfo.value =
            '${kv['name'] ?? 'wallet'} fw ${kv['fw'] ?? '?'} (protocol ${kv['proto'] ?? '?'})';
        dlog('BLE', 'wallet says hello: ${firmwareInfo.value}');
        if (kv['proto'] != null && kv['proto'] != '1') {
          dlog('BLE', 'WARNING: app built for protocol 1, wallet uses ${kv['proto']}');
        }
      case 'NFC':
        final uid = kv['uid'] ?? '?';
        dlog('BLE', 'card tapped (uid $uid)');
        _emit(WalletEvent(WalletEventType.terminalTap, DateTime.now(), detail: 'card $uid'));
      case 'IMU':
        if (kv.containsKey('error')) {
          dlog('BLE', 'IMU error ${kv['error']}');
          return;
        }
        final r = double.tryParse(kv['roll'] ?? '');
        final p = double.tryParse(kv['pitch'] ?? '');
        final y = double.tryParse(kv['yaw'] ?? '');
        if (r == null || p == null) return;
        final reading = ImuReading(r, p, y ?? 0, DateTime.now());
        imu.value = reading;
        _onImu(reading);
      case 'VIB':
        dlog('BLE', 'buzz finished');
      case 'AUDIO':
        _handleAudioLine(parts, kv, line);
      default:
        dlog('BLE', '<- $line');
    }
  }

  void _handleAudioLine(List<String> parts, Map<String, String> kv, String line) {
    final what = parts.length > 2 ? parts[2] : '';
    if (what == 'BEGIN') {
      final n = int.tryParse(kv['bytes'] ?? '') ?? 0;
      if (n <= 0) {
        dlog('BLE', 'bad audio header: $line');
        return;
      }
      _audioLeft = n;
      _audio = BytesBuilder(copy: false);
      _audioCrc = int.tryParse(kv['crc32'] ?? '', radix: 16) ?? -1;
      _audioRate = int.tryParse(kv['rate'] ?? '') ?? 16000;
      _audioBits = int.tryParse(kv['bits'] ?? '') ?? 16;
      _audioChannels = int.tryParse(kv['channels'] ?? '') ?? 1;
      _audioStartedAt = DateTime.now();
      receivingAudio.value = true;
      dlog('BLE', 'voice note upload started ($n bytes, $_audioRate Hz)');
      _emit(WalletEvent(WalletEventType.buttonReleased, DateTime.now(),
          detail: 'voice note uploading'));
    } else if (what == 'END') {
      dlog('BLE', '<- $line');
    } else if (kv.containsKey('error')) {
      dlog('BLE', 'wallet recording failed (error ${kv['error']})');
    } else {
      dlog('BLE', '<- $line');
    }
  }

  void _finishAudio() {
    receivingAudio.value = false;
    final pcm = _audio?.takeBytes() ?? Uint8List(0);
    _audio = null;
    final secs = (DateTime.now().difference(_audioStartedAt ?? DateTime.now()))
        .inMilliseconds / 1000;
    final crc = crc32(pcm);
    if (_audioCrc >= 0 && crc != _audioCrc) {
      dlog('BLE', 'voice note CRC mismatch (got ${crc.toRadixString(16)}, '
          'wallet sent ${_audioCrc.toRadixString(16)}) — discarded');
      return;
    }
    final bytesPerSec = _audioRate * _audioChannels * (_audioBits ~/ 8);
    final duration = Duration(
        milliseconds: bytesPerSec == 0 ? 0 : pcm.length * 1000 ~/ bytesPerSec);
    dlog('BLE', 'voice note received: ${pcm.length} bytes, '
        '${(duration.inMilliseconds / 1000).toStringAsFixed(1)} s audio, '
        'upload took ${secs.toStringAsFixed(1)} s, CRC ok');
    final wav = pcmToWav(pcm,
        rate: _audioRate, bits: _audioBits, channels: _audioChannels);
    // Recording ended just before the upload began.
    final recordedAt = (_audioStartedAt ?? DateTime.now()).subtract(duration);
    _clipController.add(WalletVoiceClip(wav, recordedAt, duration));
  }

  /// Standard 44-byte RIFF/WAVE header + PCM.
  static Uint8List pcmToWav(Uint8List pcm,
      {int rate = 16000, int bits = 16, int channels = 1}) {
    final byteRate = rate * channels * bits ~/ 8;
    final blockAlign = channels * bits ~/ 8;
    final h = ByteData(44);
    void str(int o, String s) {
      for (var i = 0; i < 4; i++) {
        h.setUint8(o + i, s.codeUnitAt(i));
      }
    }
    str(0, 'RIFF');
    h.setUint32(4, 36 + pcm.length, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    h.setUint32(16, 16, Endian.little);
    h.setUint16(20, 1, Endian.little); // PCM
    h.setUint16(22, channels, Endian.little);
    h.setUint32(24, rate, Endian.little);
    h.setUint32(28, byteRate, Endian.little);
    h.setUint16(32, blockAlign, Endian.little);
    h.setUint16(34, bits, Endian.little);
    str(36, 'data');
    h.setUint32(40, pcm.length, Endian.little);
    return Uint8List.fromList([...h.buffer.asUint8List(), ...pcm]);
  }

  // ── Scan-pose detector ─────────────────────────────────────────────────────

  DateTime? _lastFlatAt;
  int _uprightCount = 0;
  bool _poseFired = false;

  void _resetPose() {
    _lastFlatAt = null;
    _uprightCount = 0;
    _poseFired = false;
  }

  void _onImu(ImuReading r) {
    final tilt = r.pitch.abs() > r.roll.abs() ? r.pitch.abs() : r.roll.abs();
    if (tilt < poseFlatDeg) {
      if (_uprightCount > 0 || _poseFired) dlog('BLE', 'IMU: back to flat ($r)');
      _lastFlatAt = r.at;
      _uprightCount = 0;
      _poseFired = false;
      return;
    }
    if (tilt < poseUprightDeg) return; // in between: keep current state

    _uprightCount++;
    if (_uprightCount == 1) dlog('BLE', 'IMU: tilted upright ($r)');
    final armed = _lastFlatAt != null &&
        r.at.difference(_lastFlatAt!) <= poseArmWindow;
    if (!_poseFired && armed && _uprightCount >= poseHoldSamples) {
      _poseFired = true;
      dlog('BLE', 'scan pose detected ($r)');
      _emit(WalletEvent(WalletEventType.scanPose, DateTime.now(), detail: r.toString()));
    }
  }

  void _emit(WalletEvent e) {
    dlog('BLE', 'event: ${e.label}');
    _eventController.add(e);
  }

  // ── Commands ───────────────────────────────────────────────────────────────

  /// Sends one text command (e.g. "PING", "VIB 500", "IMU ON").
  /// Returns false if it couldn't be sent.
  Future<bool> sendRaw(String command) async {
    final char = _rxChar;
    if (char == null) {
      dlog('BLE', '"$command" skipped: wallet not connected');
      return false;
    }
    final withoutResponse =
        !char.properties.write && char.properties.writeWithoutResponse;
    try {
      await char.write(ascii.encode('$command\n'), withoutResponse: withoutResponse);
      dlog('BLE', '-> $command');
      return true;
    } catch (e, st) {
      dlogError('BLE', e, st);
      return false;
    }
  }

  bool _buzzing = false;

  /// Buzz at a level: 0x01 normal, 0x02 near limit, 0x03 over limit.
  Future<void> buzz(int pattern) async {
    if (_buzzing) return; // don't overlap patterns
    _buzzing = true;
    try {
      bool ok;
      switch (pattern) {
        case kBuzzNearLimit:
          ok = await sendRaw('VIB 200');
          await Future<void>.delayed(const Duration(milliseconds: 450));
          ok = await sendRaw('VIB 200') && ok;
        case kBuzzOverLimit:
          ok = await sendRaw('VIB 1000');
        default:
          ok = await sendRaw('VIB 300');
      }
      if (ok) _buzzController.add(pattern);
    } finally {
      _buzzing = false;
    }
  }

  /// Quick test buzz — fires a single normal buzz.
  Future<void> testBuzz() => buzz(kBuzzNormal);

  /// Firmware v1 has no clock — nothing to send.
  Future<void> sendTimeSync() async {
    lastTimeSync = DateTime.now();
  }

  /// Firmware v1 pushes recordings itself; only the simulator uses these.
  Future<bool> requestNextNote() async => false;
  Future<bool> deleteNote(int id) async => true;

  // ── Buzz by budget ─────────────────────────────────────────────────────────

  /// Send buzz based on budget percentage (spent / cap).
  Future<void> sendBuzzForBudget(double spentFraction) async {
    if (!isConnected) return;
    if (spentFraction > 1.0) {
      await sendBuzzLevel(kBuzzOverLimit);
    } else if (spentFraction > 0.8) {
      await sendBuzzLevel(kBuzzNearLimit);
    } else {
      await sendBuzzLevel(kBuzzNormal);
    }
  }

  /// Send a specific buzz level directly.
  Future<void> sendBuzzLevel(int level) async {
    if (!isConnected) return;
    await buzz(level.clamp(kBuzzNormal, kBuzzOverLimit).toInt());
  }

  // ── Testing without the wallet (debug menu only) ───────────────────────────

  /// Pretend the wallet sent an event: 0x01 card removed, 0x02 card tapped,
  /// 0x03 button pressed, 0x04 button released, 0x05 scan pose.
  void debugSimulateEvent(int eventByte) {
    final event = WalletEvent.fromBytes([eventByte]);
    dlog('BLE', 'SIMULATED event: ${event.label}');
    _eventController.add(event);
  }

  /// Pretend a buzz was sent (records it in Wallet Activity).
  void debugSimulateBuzz(int pattern) {
    dlog('BLE', 'SIMULATED buzz 0x${pattern.toRadixString(16).padLeft(2, '0')}');
    _buzzController.add(pattern);
  }

  /// Pretend the wallet uploaded [wav] (a complete WAV file).
  void debugSimulateVoiceNote(Uint8List wav, {DateTime? recordedAt}) {
    dlog('BLE', 'SIMULATED wallet voice note (${wav.length} bytes)');
    _clipController.add(WalletVoiceClip(
        wav, recordedAt ?? DateTime.now(), const Duration(seconds: 3)));
  }

  /// Pretend the wallet reported this battery level.
  void debugSimulateBattery(int pct) {
    dlog('BLE', 'SIMULATED battery $pct%');
    batteryPercent.value = pct.clamp(0, 100).toInt();
  }

  /// Feed raw bytes into the parser as if they came from the wallet.
  @visibleForTesting
  void debugFeed(List<int> bytes) => _onTx(bytes);

  void dispose() {
    _connSub?.cancel();
    scanError.dispose();
    _eventController.close();
    _buzzController.close();
    _audioController.close();
    _clipController.close();
    _lineController.close();
  }
}

// ── Wallet events ──────────────────────────────────────────────────────────────

enum WalletEventType {
  cardRemoved,
  terminalTap,    // card tapped on the wallet's NFC reader (EVT NFC)
  buttonPressed,
  buttonReleased, // also sent when a voice note starts uploading
  scanPose,       // IMU: wallet tilted upright to scan a QR
  unknown,
}

class WalletEvent {
  final WalletEventType type;
  final DateTime timestamp;

  /// Extra info, e.g. the card UID or the IMU angles.
  final String? detail;

  WalletEvent(this.type, this.timestamp, {this.detail});

  /// Used by the simulators (old event byte codes).
  factory WalletEvent.fromBytes(List<int> data) {
    final type = switch (data.isEmpty ? 0 : data[0]) {
      0x01 => WalletEventType.cardRemoved,
      0x02 => WalletEventType.terminalTap,
      0x03 => WalletEventType.buttonPressed,
      0x04 => WalletEventType.buttonReleased,
      0x05 => WalletEventType.scanPose,
      _    => WalletEventType.unknown,
    };
    return WalletEvent(type, DateTime.now());
  }

  String get label => switch (type) {
    WalletEventType.cardRemoved    => 'Card removed',
    WalletEventType.terminalTap    => 'Card tapped on wallet',
    WalletEventType.buttonPressed  => 'Wallet button pressed (recording)',
    WalletEventType.buttonReleased => 'Voice note sent from wallet',
    WalletEventType.scanPose       => 'Scan pose detected',
    WalletEventType.unknown        => 'Unknown event',
  };
}

// Singleton instance
final walletBluetooth = WalletBluetooth();