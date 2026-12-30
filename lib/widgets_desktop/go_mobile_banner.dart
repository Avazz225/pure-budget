import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// Points desktop users to the mobile apps until they close it.
class GoMobileBanner extends StatelessWidget {
  const GoMobileBanner({super.key});

  Widget _store(String asset, String platform, String link) => IconButton(
    icon: Image.asset(asset, height: 40),
    tooltip: I18n.translate("openVersion", placeholders: {"platform": I18n.translate(platform)}),
    onPressed: () => launchUrl(Uri.parse(link)),
  );

  @override
  Widget build(BuildContext context) {
    final designState = context.watch<DesignState>();
    if (designState.goMobileBannerDismissed) return const SizedBox.shrink();

    return Material(
      color: context.pb.surface,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 16,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(I18n.translate("goMobile"), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                      Text(I18n.translate("mobileAd"), style: TextStyle(fontSize: 14, color: context.pb.mute)),
                    ],
                  ),
                  Wrap(
                    children: [
                      _store('assets/icons/Download_on_the_App_Store_Badge_US-UK_RGB_blk_092917.png', "ios", appStoreLink),
                      // App Review rejects Mac apps that point to other platforms (guideline 2.3.10)
                      if (defaultTargetPlatform != TargetPlatform.macOS)
                        _store('assets/icons/GetItOnGooglePlay_Badge_Web_color_English.png', "android", playStoreLink),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded),
              tooltip: I18n.translate("dismissBannerForever"),
              onPressed: () => designState.updateGoMobileBannerDismissed(true),
            ),
          ],
        ),
      ),
    );
  }
}
