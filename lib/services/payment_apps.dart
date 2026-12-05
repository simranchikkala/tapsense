// lib/services/payment_apps.dart
//
// "Pay with…" after a QR scan: open the user's bank / payment app so they can
// pay, the way Android asks which browser to use for a link.
//   - First time: a chooser lists the phone's apps (likely bank/pay apps first)
//     with "Just once" / "Always".
//   - "Always" is remembered; change or clear it in Settings → Payment app.
//
// Android: lists the phone's real apps (MainActivity.kt channel
//   "tapsense/apps" + <queries> LAUNCHER entry in AndroidManifest.xml).
// iPhone: apps can't see what's installed, so TapSense tries the link
//   addresses (URL schemes) of a fixed list of common Singapore bank /
//   payment apps — [iosPaymentApps] — and only shows the ones that open.
//   Every scheme must also be listed under LSApplicationQueriesSchemes in
//   ios/Runner/Info.plist. The schemes are best guesses (banks don't publish
//   them): a wrong guess just means that bank doesn't appear.

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tapsense/app/theme.dart';
import 'package:url_launcher/url_launcher.dart';

import 'debug_log.dart';

class InstalledApp {
  InstalledApp({required this.package, required this.label, this.icon});
  final String package;
  final String label;
  final Uint8List? icon;
}

/// iPhone: a bank / payment app TapSense knows how to open.
class IosPaymentApp {
  const IosPaymentApp(this.name, this.schemes);
  final String name;

  /// Candidate URL schemes, tried in order (first that opens wins).
  final List<String> schemes;
}

/// Common Singapore SGQR / PayNow apps. Schemes are UNVERIFIED guesses —
/// check which ones appear on a real iPhone (Debug log shows "PAYAPP").
/// Add or fix entries here AND in Info.plist LSApplicationQueriesSchemes.
const List<IosPaymentApp> iosPaymentApps = [
  IosPaymentApp('DBS PayLah!', ['dbspaylah', 'paylah']),
  IosPaymentApp('DBS / POSB digibank', ['dbsdigibank', 'digibank', 'posbdigibank']),
  IosPaymentApp('OCBC', ['ocbcsg', 'ocbc', 'ocbcmobile']),
  IosPaymentApp('UOB TMRW', ['uobtmrw', 'tmrw', 'uobmighty']),
  IosPaymentApp('GrabPay (Grab)', ['grab']),
  IosPaymentApp('ShopeePay (Shopee)', ['shopeesg', 'shopee']),
  IosPaymentApp('Trust Bank', ['trustbanksg', 'trustbank']),
  IosPaymentApp('GXS Bank', ['gxsbank', 'gxs']),
  IosPaymentApp('Standard Chartered SC Mobile', ['scmobilesg', 'scbsg', 'sc-mobile']),
  IosPaymentApp('Citibank SG', ['citimobilesg', 'citimobile', 'citibank']),
];

class PaymentAppChoice {
  PaymentAppChoice(this.package, this.label);
  final String package;
  final String label;
}

class PaymentApps {
  PaymentApps._();

  static const _channel = MethodChannel('tapsense/apps');
  static const _pkgKey = 'payment_app_package_v1';
  static const _labelKey = 'payment_app_label_v1';
  static const _favKey = 'payment_app_favourites_v1';

  static bool get supported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  // iPhone choices are stored as "ios:<scheme>" in the same place as Android
  // package names, so "Always" / Settings work the same on both.
  static const _iosPrefix = 'ios:';

  /// The remembered app ("Always"), or null = ask every time.
  static final ValueNotifier<PaymentAppChoice?> saved =
      ValueNotifier<PaymentAppChoice?>(null);

  /// Apps the user picked in Settings → "Payment apps you use".
  /// When not empty, the Pay with… menu shows only these (plus "More apps").
  static final ValueNotifier<Set<String>> favourites =
      ValueNotifier<Set<String>>(<String>{});

  static List<InstalledApp>? _cache;

  /// Call once at startup (main.dart).
  static Future<void> load() async {
    if (!supported) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final pkg = prefs.getString(_pkgKey);
      final label = prefs.getString(_labelKey);
      saved.value = pkg == null ? null : PaymentAppChoice(pkg, label ?? pkg);
      favourites.value = (prefs.getStringList(_favKey) ?? const []).toSet();
    } catch (e, st) {
      dlogError('PAYAPP', e, st);
    }
  }

  static Future<void> remember(PaymentAppChoice? choice) async {
    saved.value = choice;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (choice == null) {
        await prefs.remove(_pkgKey);
        await prefs.remove(_labelKey);
      } else {
        await prefs.setString(_pkgKey, choice.package);
        await prefs.setString(_labelKey, choice.label);
      }
    } catch (e, st) {
      dlogError('PAYAPP', e, st);
    }
  }

  static Future<void> setFavourites(Set<String> packages) async {
    favourites.value = Set<String>.from(packages);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_favKey, packages.toList());
    } catch (e, st) {
      dlogError('PAYAPP', e, st);
    }
    dlog('PAYAPP', '${packages.length} favourite payment apps saved');
  }

  /// Apps that can be opened, with likely bank / payment apps first.
  static Future<List<InstalledApp>> installedApps({bool refresh = false}) async {
    if (!supported) return [];
    if (_cache != null && !refresh) return _cache!;
    if (Platform.isIOS) return _cache = await _iosInstalledApps();
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('listLaunchableApps');
      final apps = (raw ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .map((m) => InstalledApp(
                package: m['package'] as String,
                label: m['label'] as String? ?? m['package'] as String,
                icon: m['icon'] as Uint8List?,
              ))
          .toList();
      _cache = apps;
      dlog('PAYAPP', '${apps.length} apps found, '
          '${apps.where(looksLikePaymentApp).length} look like bank/pay apps');
      return apps;
    } catch (e, st) {
      dlogError('PAYAPP', e, st);
      return [];
    }
  }

  /// iPhone: the listed apps whose link address opens on this phone.
  static Future<List<InstalledApp>> _iosInstalledApps() async {
    final found = <InstalledApp>[];
    for (final app in iosPaymentApps) {
      for (final scheme in app.schemes) {
        try {
          if (await canLaunchUrl(Uri.parse('$scheme://'))) {
            found.add(InstalledApp(package: '$_iosPrefix$scheme', label: app.name));
            dlog('PAYAPP', 'iOS: ${app.name} found via $scheme://');
            break;
          }
        } catch (e) {
          dlog('PAYAPP', 'iOS: $scheme:// check failed: $e');
        }
      }
    }
    dlog('PAYAPP', 'iOS: ${found.length} of ${iosPaymentApps.length} listed bank apps found');
    return found;
  }

  /// Rough guess used only to sort the list — the user can pick any app.
  static bool looksLikePaymentApp(InstalledApp a) {
    final s = '${a.package} ${a.label}'.toLowerCase();
    const hints = [
      'bank', 'pay', 'wallet', 'dbs', 'posb', 'ocbc', 'uob', 'citi', 'hsbc',
      'maybank', 'standardchartered', 'trust', 'gxs', 'revolut', 'youtrip',
      'wise', 'grab', 'shopee', 'lazada', 'dash', 'favepay', 'boost',
      'finance', 'money', 'cash',
    ];
    return hints.any(s.contains);
  }

  static Future<bool> launch(String package) async {
    if (!supported) return false;
    if (package.startsWith(_iosPrefix)) {
      final scheme = package.substring(_iosPrefix.length);
      try {
        final ok = await launchUrl(Uri.parse('$scheme://'),
            mode: LaunchMode.externalApplication);
        dlog('PAYAPP', ok ? 'opened $scheme://' : 'could not open $scheme://');
        return ok;
      } catch (e, st) {
        dlogError('PAYAPP', e, st);
        return false;
      }
    }
    try {
      final ok = await _channel.invokeMethod<bool>('launchApp', {'package': package}) ?? false;
      dlog('PAYAPP', ok ? 'opened $package' : 'could not open $package');
      return ok;
    } catch (e, st) {
      dlogError('PAYAPP', e, st);
      return false;
    }
  }

  /// Opens the remembered payment app, or asks which one ("Just once" /
  /// "Always"). Returns the app's name if one was opened, null if the user
  /// cancelled or nothing could be opened.
  static Future<String?> openForPayment(BuildContext context) async {
    if (!supported) return null;
    final remembered = saved.value;
    if (remembered != null) {
      if (await launch(remembered.package)) return remembered.label;
      // Uninstalled since → forget it and ask again.
      await remember(null);
    }
    if (!context.mounted) return null;
    final pick = await showPaymentAppPicker(context);
    if (pick == null) return null;
    if (pick.always) {
      await remember(PaymentAppChoice(pick.app.package, pick.app.label));
    }
    return await launch(pick.app.package) ? pick.app.label : null;
  }

  /// Older flow (pay after logging). Kept so existing calls still compile.
  static Future<void> offerAfterScan(BuildContext context) async {
    await openForPayment(context);
  }
}

class PaymentAppPick {
  PaymentAppPick(this.app, this.always);
  final InstalledApp app;
  final bool always;
}

/// Bottom-sheet chooser like Android's "Open with": tap an app, then
/// "Just once" or "Always". With [settingsMode] there's a single "Use this
/// app" button (always remembered) instead.
Future<PaymentAppPick?> showPaymentAppPicker(BuildContext context,
    {bool settingsMode = false}) {
  return showModalBottomSheet<PaymentAppPick>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _PaymentAppSheet(settingsMode: settingsMode),
  );
}

class _PaymentAppSheet extends StatefulWidget {
  const _PaymentAppSheet({required this.settingsMode});
  final bool settingsMode;

  @override
  State<_PaymentAppSheet> createState() => _PaymentAppSheetState();
}

class _PaymentAppSheetState extends State<_PaymentAppSheet> {
  late final Future<List<InstalledApp>> _apps = PaymentApps.installedApps();
  InstalledApp? _selected;
  String _query = '';
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surface = dark ? kSurface : kSurfaceLight;
    final bg = dark ? kBg : kBgLight;
    final textP = dark ? kTextPrimary : kTextPrimaryLight;
    final textM = dark ? kTextMuted : kTextMutedLight;
    const accent = kAccent;

    return DraggableScrollableSheet(
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scroll) => Container(
        decoration: BoxDecoration(
          color: surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(children: [
          const SizedBox(height: 10),
          Container(
            width: 36, height: 4,
            decoration: BoxDecoration(
                color: textM.withOpacity(0.4),
                borderRadius: BorderRadius.circular(2)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
            child: Row(children: [
              Expanded(
                child: Text(
                    widget.settingsMode ? 'Choose your payment app' : 'Pay with…',
                    style: TextStyle(
                        color: textP, fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              if (!widget.settingsMode)
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text('Not now', style: TextStyle(color: textM)),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: TextField(
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
              style: TextStyle(color: textP),
              decoration: InputDecoration(
                hintText: 'Search apps',
                hintStyle: TextStyle(color: textM),
                prefixIcon: Icon(Icons.search, color: textM, size: 20),
                filled: true,
                fillColor: bg,
                isDense: true,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none),
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<InstalledApp>>(
              future: _apps,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(
                      child: CircularProgressIndicator(color: accent));
                }
                final all = snap.data ?? [];
                if (all.isEmpty) {
                  return Center(
                    child: Text(
                        Platform.isIOS
                            ? 'None of the supported bank apps were found on this iPhone.'
                            : 'Could not list apps on this phone.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: textM)),
                  );
                }
                final matches = all
                    .where((a) =>
                        _query.isEmpty ||
                        a.label.toLowerCase().contains(_query) ||
                        a.package.toLowerCase().contains(_query))
                    .toList();
                final favs = PaymentApps.favourites.value;
                final favApps = matches
                    .where((a) => favs.contains(a.package))
                    .toList();
                if (!widget.settingsMode &&
                    favApps.isNotEmpty &&
                    !_showAll &&
                    _query.isEmpty) {
                  return ListView(
                    controller: scroll,
                    padding: const EdgeInsets.only(bottom: 12),
                    children: [
                      _header('Your payment apps', textM),
                      ...favApps.map((a) => _tile(a, textP, accent)),
                      TextButton(
                        onPressed: () => setState(() => _showAll = true),
                        child: const Text('More apps',
                            style: TextStyle(color: accent)),
                      ),
                    ],
                  );
                }
                final suggested =
                    matches.where(PaymentApps.looksLikePaymentApp).toList();
                final others = matches
                    .where((a) => !PaymentApps.looksLikePaymentApp(a))
                    .toList();
                final showOthers = _showAll || _query.isNotEmpty || suggested.isEmpty;

                return ListView(
                  controller: scroll,
                  padding: const EdgeInsets.only(bottom: 12),
                  children: [
                    if (suggested.isNotEmpty) _header('Bank & payment apps', textM),
                    ...suggested.map((a) => _tile(a, textP, accent)),
                    if (showOthers && others.isNotEmpty) _header('Other apps', textM),
                    if (showOthers) ...others.map((a) => _tile(a, textP, accent)),
                    if (!showOthers && others.isNotEmpty)
                      TextButton(
                        onPressed: () => setState(() => _showAll = true),
                        child: Text('Show all apps (${others.length} more)',
                            style: const TextStyle(color: accent)),
                      ),
                  ],
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: widget.settingsMode
                  ? SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _selected == null
                            ? null
                            : () => Navigator.pop(
                                context, PaymentAppPick(_selected!, true)),
                        style: _btnStyle(accent),
                        child: const Text('Use this app'),
                      ),
                    )
                  : Row(children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _selected == null
                              ? null
                              : () => Navigator.pop(
                                  context, PaymentAppPick(_selected!, false)),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: accent,
                            side: const BorderSide(color: accent),
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12)),
                          ),
                          child: const Text('Just once'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: _selected == null
                              ? null
                              : () => Navigator.pop(
                                  context, PaymentAppPick(_selected!, true)),
                          style: _btnStyle(accent),
                          child: const Text('Always'),
                        ),
                      ),
                    ]),
            ),
          ),
        ]),
      ),
    );
  }

  ButtonStyle _btnStyle(Color accent) => ElevatedButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(vertical: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      );

  Widget _header(String text, Color textM) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
        child: Text(text.toUpperCase(),
            style: TextStyle(
                color: textM,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8)),
      );

  Widget _tile(InstalledApp a, Color textP, Color accent) {
    final selected = _selected?.package == a.package;
    return ListTile(
      onTap: () => setState(() => _selected = a),
      selected: selected,
      selectedTileColor: accent.withOpacity(0.12),
      leading: a.icon == null
          ? Icon(Platform.isIOS ? Icons.account_balance_outlined : Icons.apps,
              size: 32, color: accent)
          : Image.memory(a.icon!, width: 36, height: 36, gaplessPlayback: true),
      title: Text(a.label, style: TextStyle(color: textP, fontSize: 14)),
      trailing: selected ? Icon(Icons.check_circle, color: accent) : null,
    );
  }
}


/// Settings → "Payment apps you use": tick the bank / payment apps you
/// actually use. Returns true if the list was saved.
Future<bool?> showFavouritePaymentAppsPicker(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _FavouritesSheet(),
  );
}

class _FavouritesSheet extends StatefulWidget {
  const _FavouritesSheet();

  @override
  State<_FavouritesSheet> createState() => _FavouritesSheetState();
}

class _FavouritesSheetState extends State<_FavouritesSheet> {
  late final Future<List<InstalledApp>> _apps = PaymentApps.installedApps();
  final Set<String> _picked = Set<String>.from(PaymentApps.favourites.value);
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surface = dark ? kSurface : kSurfaceLight;
    final textP = dark ? kTextPrimary : kTextPrimaryLight;
    final textM = dark ? kTextMuted : kTextMutedLight;
    const accent = kAccent;

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scroll) => Container(
        decoration: BoxDecoration(
          color: surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(children: [
          const SizedBox(height: 10),
          Container(
            width: 36, height: 4,
            decoration: BoxDecoration(
                color: textM.withOpacity(0.4),
                borderRadius: BorderRadius.circular(2)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Payment apps you use',
                  style: TextStyle(
                      color: textP, fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('Only these will show in the Pay with… menu after a QR scan.',
                  style: TextStyle(color: textM, fontSize: 12)),
            ]),
          ),
          Expanded(
            child: FutureBuilder<List<InstalledApp>>(
              future: _apps,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(
                      child: CircularProgressIndicator(color: accent));
                }
                final all = snap.data ?? [];
                final suggested = all
                    .where((a) =>
                        PaymentApps.looksLikePaymentApp(a) ||
                        _picked.contains(a.package))
                    .toList();
                final others =
                    all.where((a) => !suggested.contains(a)).toList();
                return ListView(
                  controller: scroll,
                  padding: const EdgeInsets.only(bottom: 12),
                  children: [
                    ...suggested.map((a) => _tile(a, textP, accent)),
                    if (_showAll) ...others.map((a) => _tile(a, textP, accent)),
                    if (!_showAll && others.isNotEmpty)
                      TextButton(
                        onPressed: () => setState(() => _showAll = true),
                        child: Text('Show all apps (${others.length} more)',
                            style: const TextStyle(color: accent)),
                      ),
                  ],
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () async {
                    await PaymentApps.setFavourites(_picked);
                    if (context.mounted) Navigator.pop(context, true);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(_picked.isEmpty
                      ? 'Save (show all apps)'
                      : 'Save ${_picked.length} app${_picked.length == 1 ? '' : 's'}'),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _tile(InstalledApp a, Color textP, Color accent) {
    final on = _picked.contains(a.package);
    return CheckboxListTile(
      value: on,
      activeColor: accent,
      onChanged: (v) => setState(() {
        if (v == true) {
          _picked.add(a.package);
        } else {
          _picked.remove(a.package);
        }
      }),
      secondary: a.icon == null
          ? Icon(Platform.isIOS ? Icons.account_balance_outlined : Icons.apps,
              size: 32, color: accent)
          : Image.memory(a.icon!, width: 36, height: 36, gaplessPlayback: true),
      title: Text(a.label, style: TextStyle(color: textP, fontSize: 14)),
    );
  }
}