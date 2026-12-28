import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/auth/apple_sign_in_config.dart';

void main() {
  test('is off until somebody turns it on', () {
    expect(appleSignInEnabled, isFalse);
    expect(appleFlow, isNull);
  });

  group('the way to sign in', () {
    AppleFlow? flow(
      TargetPlatform platform, {
      bool enabled = true,
      bool isWeb = false,
    }) => appleFlowFor(enabled: enabled, isWeb: isWeb, platform: platform);

    test('is the plugin where the plugin works', () {
      for (final platform in [
        TargetPlatform.iOS,
        TargetPlatform.macOS,
        TargetPlatform.android,
      ]) {
        expect(flow(platform), AppleFlow.plugin, reason: '$platform');
      }
    });

    test('is the browser on Windows', () {
      expect(flow(TargetPlatform.windows), AppleFlow.browser);
    });

    // In a browser, the platform is the one of the computer.
    test('is a redirect in each browser', () {
      for (final platform in TargetPlatform.values) {
        expect(flow(platform, isWeb: true), AppleFlow.redirect);
      }
    });

    test('does not exist on Linux', () {
      expect(flow(TargetPlatform.linux), isNull);
    });

    test('does not exist while the switch is off', () {
      for (final platform in TargetPlatform.values) {
        expect(flow(platform, enabled: false), isNull);
        expect(flow(platform, enabled: false, isWeb: true), isNull);
      }
    });
  });

  test('Apple accepts only an https return address with a domain', () {
    final url = Uri.parse(appleCallbackUrl);
    expect(url.scheme, 'https');
    expect(url.host, endsWith('.cloudfunctions.net'));
    // The name of the function in functions/main.py.
    expect(url.path, '/apple_sign_in_callback');
  });

  group('the sign-in page of the web app', () {
    const options = FirebaseOptions(
      apiKey: 'key',
      appId: 'app',
      messagingSenderId: '1',
      projectId: 'demo',
      authDomain: 'demo.firebaseapp.com',
    );

    // Safari and Chrome give another site no access to the stored sign-in.
    test('has the address of the app', () {
      for (final host in ['demo.web.app', 'demo.firebaseapp.com']) {
        final changed = withOwnAuthDomain(options, host);
        expect(changed.authDomain, host);
        expect(changed.projectId, 'demo');
      }
    });

    test('does not change on a host that Apple does not know', () {
      for (final host in [
        'localhost',
        '',
        'demo--preview.web.app',
        'evil.web.app',
      ]) {
        expect(
          withOwnAuthDomain(options, host).authDomain,
          'demo.firebaseapp.com',
          reason: host,
        );
      }
    });
  });
}
