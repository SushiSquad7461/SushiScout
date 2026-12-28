import 'package:flutter/material.dart';

/// The Sign in with Apple button, for a dark background.
///
/// App Review compares it with the rules of Apple. So do not change the title,
/// its capital letters, the logo file, or the black and white. The button must
/// not be smaller than the other sign-in buttons. The rules:
/// https://developer.apple.com/design/human-interface-guidelines/sign-in-with-apple
class AppleSignInButton extends StatelessWidget {
  const AppleSignInButton({super.key, required this.onPressed});

  /// Null turns the button off, for example during a sign-in.
  final VoidCallback? onPressed;

  static const _height = 60.0;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: _height,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: Colors.black,
          disabledBackgroundColor: Colors.white60,
          disabledForegroundColor: Colors.black,
          padding: const EdgeInsets.symmetric(horizontal: 24),
        ),
        // A narrow screen or a large text makes the logo and the title smaller
        // together.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // The file has the margin of Apple around the logo.
              Image.asset(
                'assets/apple/logo_black.png',
                width: _height * 0.75,
                height: _height * 0.75,
                excludeFromSemantics: true,
              ),
              const Text(
                'Sign in with Apple',
                // Apple: 43% of the height.
                style: TextStyle(
                  fontSize: _height * 0.43,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
