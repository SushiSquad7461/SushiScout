import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:url_launcher/url_launcher.dart';

import 'apple_sign_in_config.dart';
import 'auth_exceptions.dart';

const appleAuthorizeUrl = 'https://appleid.apple.com/auth/authorize';

/// What Firebase needs from Apple. Never log it.
class AppleBrowserResult {
  const AppleBrowserResult({
    required this.idToken,
    required this.rawNonce,
    this.name,
  });

  final String idToken;
  final String rawNonce;

  /// Apple sends the name only at the first sign-in of a person.
  final String? name;
}

/// Sign in with Apple in the browser of the computer, for Windows.
///
/// 1. The app listens on a free port of 127.0.0.1, and opens the page of Apple.
/// 2. Apple's page posts the answer to [appleCallbackUrl], because Apple refuses
///    127.0.0.1 as a return address.
/// 3. That function tells the browser to post the same form to the port.
///
/// The state proves that the answer is for this sign-in. The nonce protects the
/// token: Firebase accepts the token only with the secret behind the nonce, and
/// that secret never leaves the app.
class AppleBrowserSignIn {
  AppleBrowserSignIn({
    Future<bool> Function(Uri url)? openPage,
    Duration limit = const Duration(minutes: 5),
  }) : _openPage = openPage ?? _openInBrowser,
       _limit = limit;

  /// More than Apple ever sends.
  static const _maxFormBytes = 64 * 1024;

  final Future<bool> Function(Uri url) _openPage;
  final Duration _limit;
  Completer<AppleBrowserResult>? _running;

  static Future<bool> _openInBrowser(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);

  /// 32 random bytes, as 43 characters.
  static String _randomText() {
    final random = Random.secure();
    final bytes = List.generate(32, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  /// Ends the sign-in that waits for the browser, if there is one.
  void cancel() {
    final running = _running;
    if (running != null && !running.isCompleted) {
      running.completeError(const AppleSignInCancelled());
    }
  }

  /// Throws [AppleSignInCancelled] if the person cancels, here or in the browser.
  Future<AppleBrowserResult> signIn() async {
    cancel();
    final answer = Completer<AppleBrowserResult>();
    _running = answer;
    // A cancel can come before the code below listens.
    answer.future.ignore();

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final state = '${server.port}.${_randomText()}';
      final rawNonce = _randomText();
      server.listen((request) => _receive(request, state, rawNonce, answer));
      if (!await _open(state, rawNonce)) {
        throw const AuthException("Couldn't open your browser. Try again.");
      }
      return await answer.future.timeout(
        _limit,
        onTimeout: () => throw const AuthException(
          'The sign-in with Apple took too long. Try again.',
        ),
      );
    } finally {
      unawaited(server.close());
    }
  }

  Future<bool> _open(String state, String rawNonce) async {
    final query = {
      'client_id': appleServicesId,
      'redirect_uri': appleCallbackUrl,
      // Apple does not support a request for the ID token alone. The app does
      // not use the code.
      'response_type': 'code id_token',
      'response_mode': 'form_post',
      'scope': 'name email',
      'state': state,
      'nonce': sha256.convert(utf8.encode(rawNonce)).toString(),
    };
    // Not `queryParameters`: that writes a space as a plus.
    final text = [
      for (final MapEntry(:key, :value) in query.entries)
        '$key=${Uri.encodeComponent(value)}',
    ].join('&');
    try {
      return await _openPage(Uri.parse('$appleAuthorizeUrl?$text'));
    } catch (_) {
      return false;
    }
  }

  /// Each page and program on this computer can send a request to the port. So
  /// a wrong one gets no answer, and the sign-in goes on.
  static Future<void> _receive(
    HttpRequest request,
    String state,
    String rawNonce,
    Completer<AppleBrowserResult> answer,
  ) async {
    final form = await _formOf(request);
    final isOurs = form != null && form['state'] == state;
    try {
      final response = request.response
        ..statusCode = isOurs ? HttpStatus.ok : HttpStatus.notFound
        ..persistentConnection = false;
      response.headers
        ..contentType = ContentType.html
        ..set(HttpHeaders.cacheControlHeader, 'no-store')
        ..set('Content-Security-Policy', "default-src 'none'");
      if (isOurs) {
        response.write(
          '<!doctype html><title>SushiScout</title>'
          '<h1>You can close this tab and go back to SushiScout.</h1>',
        );
      }
      await response.close();
    } catch (_) {
      // The browser is gone. The answer is here.
    }
    if (!isOurs || answer.isCompleted) return;

    final idToken = form['id_token'] ?? '';
    if (form['error'] == 'user_cancelled_authorize') {
      answer.completeError(const AppleSignInCancelled());
    } else if (form.containsKey('error') || idToken.isEmpty) {
      answer.completeError(
        const AuthException("Couldn't sign in with Apple. Try again."),
      );
    } else {
      answer.complete(
        AppleBrowserResult(
          idToken: idToken,
          rawNonce: rawNonce,
          name: _nameFrom(form['user']),
        ),
      );
    }
  }

  /// Null if this is not a form for the port.
  static Future<Map<String, String>?> _formOf(HttpRequest request) async {
    try {
      final body = BytesBuilder(copy: false);
      // Reads all of it. Otherwise the browser shows an error, not our answer.
      await for (final part in request) {
        if (body.length <= _maxFormBytes) body.add(part);
      }
      if (request.method != 'POST' ||
          request.requestedUri.path != '/' ||
          body.length > _maxFormBytes) {
        return null;
      }
      return Uri.splitQueryString(utf8.decode(body.takeBytes()));
    } catch (_) {
      return null;
    }
  }

  /// The name goes through the browser, so it can be anything.
  static String? _nameFrom(String? user) {
    try {
      if (jsonDecode(user ?? '') case {'name': final Map name}) {
        final text = [name['firstName'], name['lastName']]
            .whereType<String>()
            .join(' ')
            .replaceAll(RegExp(r'[\s\x00-\x1f\x7f]+'), ' ')
            .trim();
        if (text.isEmpty) return null;
        return String.fromCharCodes(text.runes.take(100));
      }
    } catch (_) {
      // Not JSON. The person signs in without a name.
    }
    return null;
  }
}
