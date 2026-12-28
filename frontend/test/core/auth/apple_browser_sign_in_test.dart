import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/auth/apple_browser_sign_in.dart';
import 'package:frontend/core/auth/apple_sign_in_config.dart';
import 'package:frontend/core/auth/auth_exceptions.dart';
import 'package:http/http.dart' as http;

void main() {
  /// The page that the app opened last.
  late Uri page;
  late AppleBrowserSignIn apple;

  setUp(() {
    apple = AppleBrowserSignIn(
      openPage: (url) async {
        page = url;
        return true;
      },
    );
  });

  String state() => page.queryParameters['state']!;
  Uri address([String path = '/']) =>
      Uri.parse('http://127.0.0.1:${state().split('.').first}$path');

  /// What the browser sends after the redirect of the function.
  Future<http.Response> answer(Map<String, String> form, {Uri? to}) =>
      http.post(to ?? address(), body: form);

  Future<Future<AppleBrowserResult>> start() async {
    final result = apple.signIn();
    unawaited(result.then((_) {}, onError: (_) {}));
    await pumpEventQueue(times: 100);
    return result;
  }

  Future<void> expectClosed() async {
    await expectLater(answer({}), throwsA(isA<Exception>()));
  }

  test('opens the page of Apple with the right request', () async {
    final result = await start();
    expect('${page.origin}${page.path}', appleAuthorizeUrl);
    expect(page.queryParameters, {
      'client_id': appleServicesId,
      'redirect_uri': appleCallbackUrl,
      // Apple does not support a request for the ID token alone.
      'response_type': 'code id_token',
      // Apple needs this one if the request has a scope.
      'response_mode': 'form_post',
      'scope': 'name email',
      'state': state(),
      'nonce': page.queryParameters['nonce'],
    });
    // Must match _APPLE_STATE in functions/main.py.
    expect(state(), matches(RegExp(r'^[0-9]{5}\.[A-Za-z0-9_-]{43}$')));
    expect(address().port, inInclusiveRange(49152, 65535));
    // Some servers read a plus as a plus.
    expect(page.query, isNot(contains('+')));

    apple.cancel();
    await expectLater(result, throwsA(isA<AppleSignInCancelled>()));
  });

  test('returns the token with the secret of its nonce', () async {
    final result = await start();
    final response = await answer({
      'state': state(),
      'code': 'code',
      'id_token': 'token',
      'user': jsonEncode({
        'name': {'firstName': ' Zoë ', 'lastName': 'Li'},
        'email': 'zoe@example.com',
      }),
    });

    expect(response.statusCode, 200);
    expect(response.body, contains('go back to SushiScout'));
    expect(response.headers['cache-control'], 'no-store');
    for (final private in ['token', 'Zo', 'zoe@example.com']) {
      expect(response.body, isNot(contains(private)));
    }
    final done = await result;
    expect(done.idToken, 'token');
    expect(done.name, 'Zoë Li');
    expect(
      sha256.convert(utf8.encode(done.rawNonce)).toString(),
      page.queryParameters['nonce'],
    );
    await expectClosed();
  });

  test('each sign-in has a new secret and a new state', () async {
    final seen = <String>{};
    for (var i = 0; i < 3; i++) {
      final result = await start();
      seen.addAll([state().split('.').last, page.queryParameters['nonce']!]);
      apple.cancel();
      await expectLater(result, throwsA(isA<AppleSignInCancelled>()));
    }
    expect(seen, hasLength(6));
  });

  test('ignores an answer that is not for this sign-in', () async {
    final result = await start();
    final port = state().split('.').first;
    for (final form in [
      <String, String>{},
      {'id_token': 'evil'},
      {'state': '', 'id_token': 'evil'},
      {'state': '$port.${'x' * 43}', 'id_token': 'evil'},
      {'state': '${state()}x', 'id_token': 'evil'},
      {'state': 'x', 'error': 'user_cancelled_authorize'},
    ]) {
      expect((await answer(form)).statusCode, 404, reason: '$form');
    }
    final good = {'state': state(), 'id_token': 'token'};
    // Only the form of the function counts. An address stays in the history.
    expect(
      (await http.get(address().replace(queryParameters: good))).statusCode,
      404,
    );
    expect((await http.put(address(), body: good)).statusCode, 404);
    expect((await http.get(address('/favicon.ico'))).statusCode, 404);
    expect((await answer(good, to: address('/other'))).statusCode, 404);
    expect((await http.post(address(), body: '%zz=%')).statusCode, 404);
    expect((await http.post(address(), body: [0xff, 0xfe])).statusCode, 404);
    expect(
      (await answer({...good, 'user': 'x' * (1 << 20)})).statusCode,
      404,
    );

    await answer(good);
    expect((await result).idToken, 'token');
  });

  test('other computers cannot reach the port', () async {
    final result = await start();
    final addresses = [
      for (final i in await NetworkInterface.list()) ...i.addresses,
    ].where((a) => a.type == InternetAddressType.IPv4 && !a.isLoopback);
    for (final a in addresses) {
      await expectLater(
        Socket.connect(a, address().port),
        throwsA(isA<SocketException>()),
      );
    }
    apple.cancel();
    await expectLater(result, throwsA(isA<AppleSignInCancelled>()));
  });

  // Windows keeps some of these ports for itself, and programs use others.
  test('takes another port if one is not free', () async {
    final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(taken.close);
    final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final freePort = free.port;
    await free.close();
    final ports = [taken.port, taken.port, freePort];
    apple = AppleBrowserSignIn(
      openPage: (url) async {
        page = url;
        return true;
      },
      nextPort: () => ports.removeAt(0),
    );
    final result = await start();
    expect(address().port, freePort);
    apple.cancel();
    await expectLater(result, throwsA(isA<AppleSignInCancelled>()));
  });

  test('says so if no port is free', () async {
    final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(taken.close);
    apple = AppleBrowserSignIn(
      openPage: (_) async => true,
      nextPort: () => taken.port,
    );
    await expectLater(
      apple.signIn(),
      throwsA(
        isA<AuthException>().having(
          (e) => userMessageFor(e),
          'message',
          "Couldn't sign in with Apple. Try again.",
        ),
      ),
    );
  });

  // A program on this computer can open a connection and send nothing more.
  test('a stalled request does not stop the sign-in or stay open', () async {
    apple = AppleBrowserSignIn(
      openPage: (url) async {
        page = url;
        return true;
      },
      readLimit: const Duration(milliseconds: 100),
    );
    final result = await start();
    final port = address().port;
    Future<(Socket, Future<String>)> stall(String text) async {
      final socket = await Socket.connect('127.0.0.1', port);
      final all = utf8.decoder.bind(socket).join().catchError((_) => '');
      socket.write(text);
      await socket.flush();
      return (socket, all);
    }

    // Half a form gets an answer after the limit.
    final (_, halfForm) = await stall(
      'POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 500\r\n\r\nstate=',
    );
    expect(
      await halfForm.timeout(const Duration(seconds: 5)),
      startsWith('HTTP/1.1 404'),
    );

    // Half a header never becomes a request. It ends with the sign-in.
    final (_, halfHeader) = await stall('POST / HTTP/1.1\r\nHost:');
    final page200 = await answer({'state': state(), 'id_token': 'token'});
    expect(page200.body, contains('go back to SushiScout'));
    expect((await result).idToken, 'token');
    await halfHeader.timeout(const Duration(seconds: 5));
  });

  test('a cancel on the page of Apple is a cancel', () async {
    final result = await start();
    await answer({'state': state(), 'error': 'user_cancelled_authorize'});
    await expectLater(result, throwsA(isA<AppleSignInCancelled>()));
    await expectClosed();
  });

  test('any other answer of Apple is a failure without its text', () async {
    for (final form in [
      {'error': 'invalid_request'},
      {'id_token': ''},
      <String, String>{},
    ]) {
      final result = await start();
      await answer({'state': state(), ...form});
      await expectLater(
        result,
        throwsA(
          isA<AuthException>()
              .having((e) => e, 'type', isNot(isA<AppleSignInCancelled>()))
              .having((e) => e.message, 'message', isNot(contains('invalid'))),
        ),
      );
    }
  });

  test('a cancel in the app closes the port', () async {
    final result = await start();
    apple.cancel();
    await expectLater(result, throwsA(isA<AppleSignInCancelled>()));
    await expectClosed();
    apple.cancel(); // nothing runs now
  });

  test('a new sign-in ends the old one', () async {
    final first = await start();
    final second = await start();
    await expectLater(first, throwsA(isA<AppleSignInCancelled>()));
    await answer({'state': state(), 'id_token': 'token'});
    expect((await second).idToken, 'token');
  });

  test('stops if nobody finishes the sign-in', () async {
    apple = AppleBrowserSignIn(
      openPage: (url) async {
        page = url;
        return true;
      },
      limit: const Duration(milliseconds: 50),
    );
    final result = apple.signIn();
    await expectLater(
      result,
      throwsA(
        isA<AuthException>().having((e) => e.message, 'message', contains('too long')),
      ),
    );
    await expectClosed();
  });

  for (final (name, open) in [
    ('refuses', (Uri _) async => false),
    ('throws', (Uri _) async => throw Exception('no browser')),
  ]) {
    test('says so if the computer $name to open a browser', () async {
      await expectLater(
        AppleBrowserSignIn(openPage: open).signIn(),
        throwsA(
          isA<AuthException>().having(
            (e) => userMessageFor(e),
            'message',
            "Couldn't open your browser. Try again.",
          ),
        ),
      );
    });
  }

  group('the name', () {
    Future<String?> nameFrom(String user) async {
      final result = await start();
      await answer({'state': state(), 'id_token': 'token', 'user': user});
      return (await result).name;
    }

    test('can have one part only', () async {
      expect(await nameFrom('{"name":{"firstName":"Zoë"}}'), 'Zoë');
      expect(
        await nameFrom('{"name":{"firstName":null,"lastName":"Li"}}'),
        'Li',
      );
    });

    // Apple sends it only one time. It comes from the browser, so it can be
    // anything, and it must never stop the sign-in.
    test('is null if it is missing or wrong', () async {
      for (final user in [
        '',
        'x',
        '[]',
        '{}',
        '{"name":"Zoë"}',
        '{"name":{"firstName":1}}',
        '{"name":{"firstName":" ","lastName":""}}',
      ]) {
        expect(await nameFrom(user), isNull, reason: user);
      }
    });

    test('is short and has no control characters', () async {
      expect(
        await nameFrom(jsonEncode({
          'name': {'firstName': 'A\n\u0000B', 'lastName': 'x' * 500},
        })),
        allOf(startsWith('A B x'), hasLength(100)),
      );
    });
  });
}
