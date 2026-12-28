import 'dart:async';

import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Has no button, and the back button does nothing: the server is at work.
class ProgressDialog extends StatefulWidget {
  const ProgressDialog({super.key});

  @override
  State<ProgressDialog> createState() => _ProgressDialogState();
}

class _ProgressDialogState extends State<ProgressDialog> {
  bool _slow = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    // On a captive portal, the answer can take minutes.
    _timer = Timer(
      const Duration(seconds: 30),
      () => setState(() => _slow = true),
    );
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: AppTheme.spacingMd),
            Expanded(
              child: Text(
                _slow
                    ? 'The network is slow. You can close the app, and look '
                          'again later.'
                    : 'This can take a moment…',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
