import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/presentation/widgets/privacy_policy_link.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _Launcher extends UrlLauncherPlatform {
  _Launcher(this.result);

  /// What the platform answers. An exception means that it throws.
  final Object result;
  final opened = <(String, PreferredLaunchMode)>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add((url, options.mode));
    if (result is Exception) throw result;
    return result as bool;
  }
}

void main() {
  final real = UrlLauncherPlatform.instance;
  tearDown(() => UrlLauncherPlatform.instance = real);

  for (final result in [true, false, Exception('no browser')]) {
    testWidgets('opens the policy, or shows its address: $result', (
      tester,
    ) async {
      final launcher = _Launcher(result);
      UrlLauncherPlatform.instance = launcher;
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: PrivacyPolicyLink())),
      );
      await tester.tap(find.text('privacy policy'));
      await tester.pump();

      expect(launcher.opened, [
        (
          'https://sushisquad.org/scout/privacy',
          PreferredLaunchMode.externalApplication,
        ),
      ]);
      expect(
        find.textContaining('sushisquad.org/scout/privacy'),
        result == true ? findsNothing : findsOneWidget,
      );
    });
  }
}
