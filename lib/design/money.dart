import 'package:intl/intl.dart';
import 'package:jne_household_app/i18n/i18n.dart';

/// "1.688,45 €" in the app language, with a real minus sign.
String formatMoney(double value, String currency, {bool cents = true}) {
  final number = NumberFormat.decimalPatternDigits(locale: I18n.comma() ? "de" : "en", decimalDigits: cents ? 2 : 0);
  // avoids "-0,00"
  final rounded = value.abs() < (cents ? 0.005 : 0.5) ? 0.0 : value;
  return "${rounded < 0 ? "\u2212" : ""}${number.format(rounded.abs())}\u00A0$currency";
}
