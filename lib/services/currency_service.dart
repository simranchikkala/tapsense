import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class CurrencyOption {
  final String code;
  final String symbol;
  final String name;
  const CurrencyOption(this.code, this.symbol, this.name);
}

const kCurrencies = [
  CurrencyOption('SGD', 'S\$', 'Singapore Dollar'),
  CurrencyOption('USD', '\$', 'US Dollar'),
  CurrencyOption('EUR', '€', 'Euro'),
  CurrencyOption('GBP', '£', 'British Pound'),
  CurrencyOption('INR', '₹', 'Indian Rupee'),
  CurrencyOption('MYR', 'RM', 'Malaysian Ringgit'),
  CurrencyOption('IDR', 'Rp', 'Indonesian Rupiah'),
  CurrencyOption('THB', '฿', 'Thai Baht'),
  CurrencyOption('PHP', '₱', 'Philippine Peso'),
  CurrencyOption('AUD', 'A\$', 'Australian Dollar'),
  CurrencyOption('JPY', '¥', 'Japanese Yen'),
  CurrencyOption('CNY', '¥', 'Chinese Yuan'),
  CurrencyOption('HKD', 'HK\$', 'Hong Kong Dollar'),
];

class Currency {
  static const _prefsKey = 'currency_code_v1';
  static final ValueNotifier<String> code = ValueNotifier<String>('SGD');

  static CurrencyOption get option => kCurrencies.firstWhere(
      (c) => c.code == code.value,
      orElse: () => kCurrencies.first);

  static String get symbol => option.symbol;

  static bool get _noDecimals => code.value == 'JPY' || code.value == 'IDR';

  static int get decimals => _noDecimals ? 0 : 2;

  static String format(num amount, {bool space = false, int? decimals}) {
    final d = decimals ?? (_noDecimals ? 0 : 2);
    return '$symbol${space ? ' ' : ''}${amount.toDouble().toStringAsFixed(d)}';
  }

  static String formatSigned(num amount, {bool space = false}) {
    final sign = amount < 0 ? '-' : '';
    return '$sign${format(amount.abs(), space: space)}';
  }

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_prefsKey);
      if (cached != null) code.value = cached;

      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid == null) return;
      final row = await Supabase.instance.client
          .from('profiles')
          .select('currency')
          .eq('id', uid)
          .maybeSingle();
      final c = row?['currency'] as String?;
      if (c != null && kCurrencies.any((o) => o.code == c)) {
        code.value = c;
        await prefs.setString(_prefsKey, c);
      }
    } catch (_) {}
  }

  static Future<void> set(String newCode) async {
    if (!kCurrencies.any((o) => o.code == newCode)) return;
    code.value = newCode;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, newCode);
    } catch (_) {}
  }

  static Future<void> reset() async {
    code.value = 'SGD';
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (_) {}
  }
}

class CurrencyScope extends InheritedNotifier<ValueNotifier<String>> {
  CurrencyScope({super.key, required super.child})
      : super(notifier: Currency.code);

  static void watch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CurrencyScope>();
}

extension CurrencyContext on BuildContext {
  String money(num amount, {bool space = false, int? decimals}) {
    CurrencyScope.watch(this);
    return Currency.format(amount, space: space, decimals: decimals);
  }

  String moneySigned(num amount, {bool space = false}) {
    CurrencyScope.watch(this);
    return Currency.formatSigned(amount, space: space);
  }

  String get currencySymbol {
    CurrencyScope.watch(this);
    return Currency.symbol;
  }
}