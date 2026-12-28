import 'package:flutter/material.dart';

/// The Sign in with Apple button, for a dark background.
///
/// It has the font, the text size, and the corners of the other sign-in buttons.
/// Apple allows that. But App Review compares the button with the rules of Apple,
/// so do not change the title, its capital letters, the logo file, or the black
/// and white. The button must not be smaller than the other sign-in buttons.
/// The rules:
/// https://developer.apple.com/design/human-interface-guidelines/sign-in-with-apple
class AppleSignInButton extends StatelessWidget {
  const AppleSignInButton({super.key, required this.onPressed});

  /// Null turns the button off, for example during a sign-in.
  final VoidCallback? onPressed;

  static const _height = 60.0;

  /// In the button of Apple, the logo file is 2.3 times as high as the text.
  static const _logoSize = 40.0;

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
                width: _logoSize,
                height: _logoSize,
                excludeFromSemantics: true,
              ),
              const Text('Sign in with Apple'),
            ],
          ),
        ),
      ),
    );
  }
}
