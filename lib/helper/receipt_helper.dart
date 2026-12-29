final amountRegex = RegExp(
  r'(\d{1,3}(?:\.\d{3})+,\d{1,2}|\d{1,3}(?:,\d{3})+\.\d{1,2}|\d+[.,]\d{1,2})\s?(EUR|€|USD|\$|GBP|£|BRL|R\$|PLN|zł|RUB|₽|TRY|₺|JPY|¥|CNY|元|KRW|₩)',
  caseSensitive: false,
);
final merchantRegex = RegExp(
  r'^[\p{L}0-9 .,&-]{3,}$',
  multiLine: true,
  unicode: true,
);
const Map<String, double> defaultConversionRates = {
  'EUR': 1.05,   // euro
  'USD': 1.0,    // us dollar
  'BRL': 0.19,   // brasilian real
  'PLN': 0.23,   // ploish zloty
  'RUB': 0.013,  // russian rubel
  'TRY': 0.054,  // turkish lira
  'GBP': 1.22,   // british pound
  'JPY': 0.0072, // japanese yen
  'CNY': 0.14,   // chinese yuan
  'KRW': 0.00076 // south korean won
};

/// Reads an amount such as 12,50 or 12.50, also with thousands separators
/// (1.234,56 or 1,234.56). The last separator is the decimal one.
double parseReceiptAmount(String text) {
  final decimal = text.lastIndexOf(RegExp('[.,]'));
  if (decimal == -1) return double.tryParse(text) ?? 0.0;
  final whole = text.substring(0, decimal).replaceAll(RegExp('[.,]'), '');
  return double.tryParse('$whole.${text.substring(decimal + 1)}') ?? 0.0;
}

// Helperfunction: Curency symbol to ISO
String normalizeCurrency(String symbolOrCode) {
  switch (symbolOrCode.toUpperCase()) {
    case '€':
      return 'EUR';
    case '\$':
      return 'USD';
    case 'R\$':
      return 'BRL';
    case 'ZŁ':
      return 'PLN';
    case '₽':
      return 'RUB';
    case '₺':
      return 'TRY';
    case '£':
      return 'GBP';
    case '¥':
      return 'JPY';
    case '元':
      return 'CNY';
    case '₩':
      return 'KRW';
    default:
      return symbolOrCode.toUpperCase(); // fallback to ISO-code
  }
}