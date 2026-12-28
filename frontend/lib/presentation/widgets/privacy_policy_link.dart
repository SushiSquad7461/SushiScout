import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// A quiet link to the privacy policy. Google Play needs one in the app.
class PrivacyPolicyLink extends StatelessWidget {
  const PrivacyPolicyLink({super.key, this.color});

  /// Google Play and the installed apps use this address. Do not change it.
  static const address = 'sushisquad.org/scout/privacy';

  /// The text color. The default is for a normal surface.
  final Color? color;

  Future<void> _open(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse('https://$address'),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      // The device has no browser. The message below gives the address.
    }
    if (!opened) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Read the privacy policy at $address')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      link: true,
      child: TextButton(
        onPressed: () => _open(context),
        style: TextButton.styleFrom(
          foregroundColor: color ?? theme.colorScheme.onSurfaceVariant,
          textStyle: theme.textTheme.bodySmall,
        ),
        child: const Text('privacy policy'),
      ),
    );
  }
}
