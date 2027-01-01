import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/presentation/theme/app_theme.dart';

double _width(String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

void main() {
  // The real file, because a font without `tnum` ignores the feature silently.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final bytes = File('assets/fonts/SushiSans-Regular.ttf').readAsBytesSync();
    final loader = FontLoader('SushiSans')
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  });

  const style = TextStyle(fontFamily: 'SushiSans', fontSize: 100);

  test('every tabular digit of Sushi Sans has the same width', () {
    final widths = {
      for (var digit = 0; digit <= 9; digit++)
        _width('$digit' * 4, style.merge(AppTheme.tabular)),
    };
    expect(widths, hasLength(1));
  });

  test('digits stay proportional without the feature', () {
    expect(_width('1111', style), lessThan(_width('0000', style)));
  });
}
