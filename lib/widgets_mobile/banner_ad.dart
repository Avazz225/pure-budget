import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:flutter/material.dart';
import 'package:jne_household_app/consent_manager.dart';
import 'package:jne_household_app/design/theme.dart';
import 'dart:io';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:flutter/foundation.dart';
import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/logger.dart';

class MainBanner extends StatefulWidget {
  const MainBanner({super.key});

  @override
  MainBannerState createState() => MainBannerState();
}

class MainBannerState extends State<MainBanner> {
  final _consentManager = ConsentManager();
  var _isMobileAdsInitializeCalled = false;
  BannerAd? _bannerAd;
  bool _failed = false;

  final String _adUnitId = Platform.operatingSystem == "android" ? androidAppUnitId : iosAppUnitId;

  @override
  void initState() {
    super.initState();

    _consentManager.gatherConsent((consentGatheringError) {
      if (consentGatheringError != null) {
        // Consent not obtained in current session.
        Logger().debug(
          "${consentGatheringError.errorCode}: ${consentGatheringError.message}",
          tag: "bannerAd"
        );
      }

      // Attempt to initialize the Mobile Ads SDK.
      _initializeMobileAdsSDK(consentAsked: true);
    });

    // This sample attempts to load ads using consent obtained in the previous session.
    _initializeMobileAdsSDK();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _bannerAd;
    if (ad == null && _failed) return const SizedBox.shrink();
    // the page continues below the navigation bar and must not show here
    return ColoredBox(color: context.pb.surface, child: SafeArea(
      top: false,
      child: ad == null
        ? SizedBox(
            height: 50,
            child: Center(child: Text(I18n.translate("adLoading"), style: TextStyle(fontSize: 13, color: context.pb.mute))),
          )
        : Center(heightFactor: 1, child: SizedBox(width: ad.size.width.toDouble(), height: ad.size.height.toDouble(), child: AdWidget(ad: ad))),
    ));
  }

  /// Loads and shows a banner ad.
  ///
  /// Dimensions of the ad are determined by the width of the screen.
  void _loadAd() async {
    // Only load an ad if the Mobile Ads SDK has gathered consent aligned with
    // the app's configured messages.
    var canRequestAds = await _consentManager.canRequestAds();
    if (!canRequestAds) {
      return;
    }

    if (!mounted) {
      return;
    }

    // Get an AnchoredAdaptiveBannerAdSize before loading the ad.
    final size = await AdSize.getLargeAnchoredAdaptiveBannerAdSize(
      MediaQuery.sizeOf(context).width.truncate(),
    );

    if (size == null) {
      // Unable to get width of anchored banner.
      if (mounted) setState(() => _failed = true);
      return;
    }

    if (kDebugMode) {
      MobileAds.instance.updateRequestConfiguration(
        RequestConfiguration(
          testDeviceIds: ["525CB608F91AC3F1FE28085F51467095", "95040acbb0f58062af700e06b51fe291"], // Deine ID aus dem Log
        ),
      );
    }

    BannerAd(
      adUnitId: _adUnitId,
      request: const AdRequest(),
      size: size,
      listener: BannerAdListener(
        // Called when an ad is successfully received.
        onAdLoaded: (ad) {
          if (!mounted) {
            ad.dispose();
            return;
          }
          setState(() => _bannerAd = ad as BannerAd);
        },
        // Called when an ad request failed.
        onAdFailedToLoad: (ad, err) {
          Logger().debug("Ad failed to load: ${err.code} ${err.message}", tag: "bannerAd");
          // a failed refresh keeps the ad that is shown
          if (ad == _bannerAd) return;
          ad.dispose();
          if (mounted) setState(() => _failed = true);
        },
      ),
    ).load();
  }

  /// Initialize the Mobile Ads SDK if the SDK has gathered consent aligned with
  /// the app's configured messages.
  ///
  /// Without permission after asking (offline, declined, ads blocked) there will
  /// be no ad, so the space is given back instead of loading forever.
  void _initializeMobileAdsSDK({bool consentAsked = false}) async {
    if (_isMobileAdsInitializeCalled) {
      return;
    }

    if (await _consentManager.canRequestAds() && !_isMobileAdsInitializeCalled) {
      _isMobileAdsInitializeCalled = true;

      // Initialize the Mobile Ads SDK.
      MobileAds.instance.initialize();

      // Load an ad.
      _loadAd();
    } else if (consentAsked && !_isMobileAdsInitializeCalled && mounted) {
      setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _bannerAd?.dispose();
    super.dispose();
  }
}
