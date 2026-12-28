import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// The switch for Sign in with Apple, on all platforms. While it is off, the app
/// shows no Apple button.
///
/// Before you change the default to true, do all the steps in
/// docs/OPERATIONS.md, "Turn on Sign in with Apple". Without them, the button
/// shows and each sign-in fails.
const appleSignInEnabled = bool.fromEnvironment(
  'APPLE_SIGN_IN',
  // ignore: avoid_redundant_argument_values, this is the line to change
  defaultValue: false,
);

/// The identifier of the Services ID in the Apple Developer account. Windows
/// sends it to Apple. The Apple provider in the Firebase console needs the same
/// one, or Firebase refuses the token.
const appleServicesId = 'com.sushiscout.frontend.signin';

/// The function `apple_sign_in_callback` in functions/main.py. The Services ID
/// must list this address as a return URL.
const appleCallbackUrl =
    'https://us-central1-sushiscout26-a8f5d.cloudfunctions.net/apple_sign_in_callback';

enum AppleFlow {
  /// The Firebase plugin: Apple's own window on iOS and macOS, and a browser
  /// tab on Android.
  plugin,

  /// The page goes to Apple and comes back. An installed web app on an iPhone
  /// cannot use a pop-up window: its answer never arrives.
  redirect,

  /// The browser of the computer. The Firebase plugin has only an empty
  /// function for this on Windows.
  browser,
}

/// Null if there is no Sign in with Apple. The app does not run on Linux.
AppleFlow? appleFlowFor({
  required bool enabled,
  required bool isWeb,
  required TargetPlatform platform,
}) {
  if (!enabled) return null;
  // First, because the platform in a browser is the one of the computer.
  if (isWeb) return AppleFlow.redirect;
  return switch (platform) {
    TargetPlatform.iOS ||
    TargetPlatform.macOS ||
    TargetPlatform.android => AppleFlow.plugin,
    TargetPlatform.windows => AppleFlow.browser,
    TargetPlatform.linux || TargetPlatform.fuchsia => null,
  };
}

AppleFlow? get appleFlow => appleFlowFor(
  enabled: appleSignInEnabled,
  isWeb: kIsWeb,
  platform: defaultTargetPlatform,
);

/// Puts Firebase's sign-in page on [host], the address of the web app.
///
/// Safari, Chrome, and Firefox keep the storage of two sites apart. With the
/// page on another site, the answer of a redirect gets lost. Firebase Hosting
/// has the page on both addresses of the project. Apple must know each one as a
/// return URL, so other hosts keep the default.
FirebaseOptions withOwnAuthDomain(FirebaseOptions options, String host) {
  final project = options.projectId;
  final isOurs = host == '$project.web.app' || host == '$project.firebaseapp.com';
  return isOurs ? options.copyWith(authDomain: host) : options;
}
