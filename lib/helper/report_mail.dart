import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/logger.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens the mail app with a prepared bug report.
Future<void> sendReportMail(String subject, String body) async {
  final uri = Uri(
    scheme: 'mailto',
    path: reportEmail,
    // Uri.queryParameters would turn spaces into plus signs
    query: 'subject=${Uri.encodeComponent(subject)}&body=${Uri.encodeComponent(body)}',
  );
  try {
    if (await launchUrl(uri)) return;
    Logger().error("No mail app available", tag: "report");
  } catch (e) {
    Logger().error("Could not open the mail app: $e", tag: "report");
  }
}
