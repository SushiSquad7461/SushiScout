import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/auth/apple_browser_sign_in.dart';
import 'package:frontend/core/auth/apple_sign_in_config.dart';
import 'package:frontend/core/auth/auth_exceptions.dart';
import 'package:frontend/core/auth/auth_service.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:mock_exceptions/mock_exceptions.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import 'auth_service_test.mocks.dart';

class _GoogleTokens extends Fake implements GoogleSignInAuthentication {
  @override
  String? get accessToken => 'google-access';
  @override
  String? get idToken => 'google-id';
}

class _GoogleAccount extends Fake implements GoogleSignInAccount {
  @override
  Future<GoogleSignInAuthentication> get authentication async =>
      _GoogleTokens();
}

class _FakeGoogleSignIn extends Fake implements GoogleSignIn {
  _FakeGoogleSignIn({this.account});

  /// Null when the person closes the Google window.
  final GoogleSignInAccount? account;
  bool signedOut = false;

  @override
  Future<GoogleSignInAccount?> signIn() async => account;

  @override
  Future<GoogleSignInAccount?> signOut() async {
    signedOut = true;
    return null;
  }
}

Matcher _authError(String message) =>
    isA<AuthException>().having((e) => e.message, 'message', message);

@GenerateNiceMocks([
  MockSpec<FirebaseAuth>(),
  MockSpec<UserCredential>(),
  MockSpec<User>(),
  MockSpec<IdTokenResult>(),
])
class _AppleCredential extends Fake implements UserCredential {
  _AppleCredential({String? code, String? accessToken})
    : additionalUserInfo = AdditionalUserInfo(
        isNewUser: false,
        authorizationCode: code,
      ),
      credential = AppleAuthProvider.credential(accessToken ?? '');

  @override
  User? get user => null;
  @override
  final AdditionalUserInfo? additionalUserInfo;
  @override
  final AuthCredential? credential;
}

/// The browser of a Windows computer.
class _Browser extends Fake implements AppleBrowserSignIn {
  _Browser(this.answer);

  final Future<AppleBrowserResult> Function() answer;
  int cancels = 0;

  @override
  Future<AppleBrowserResult> signIn() => answer();
  @override
  void cancel() => cancels++;
}

class _NetworkCalls extends Fake implements FirebaseFirestore {
  final calls = <String>[];

  @override
  Future<void> disableNetwork() async => calls.add('disable');

  @override
  Future<void> enableNetwork() async => calls.add('enable');
}

void main() {
  late AuthService authService;
  late MockFirebaseAuth mockAuth;
  late MockUser user;
  late MockUserCredential credential;
  late FakeFirebaseFirestore firestore;

  setUp(() {
    mockAuth = MockFirebaseAuth();
    firestore = FakeFirebaseFirestore();
    authService = AuthService(auth: mockAuth, firestore: firestore);

    user = MockUser();
    when(user.uid).thenReturn('alice');
    when(user.email).thenReturn('alice@example.com');
    when(user.displayName).thenReturn('Alice');
    credential = MockUserCredential();
    when(credential.user).thenReturn(user);
  });

  Future<Map<String, dynamic>?> userDocument() async =>
      (await firestore.doc('users/alice').get()).data();

  group('signInWithEmailAndPassword', () {
    void firebaseAnswers(Future<UserCredential> Function() answer) => when(
      mockAuth.signInWithEmailAndPassword(
        email: anyNamed('email'),
        password: anyNamed('password'),
      ),
    ).thenAnswer((_) => answer());

    Future<void> signIn() => authService.signInWithEmailAndPassword(
      email: 'alice@example.com',
      password: 'ValidPass1',
    );

    // Sign-in only checks that a password is there. Firebase decides if it is
    // right, and its reset page accepts any 6 characters.
    test('rejects an empty password without calling Firebase', () async {
      await expectLater(
        authService.signInWithEmailAndPassword(
          email: 'test@example.com',
          password: '',
        ),
        throwsA(_authError('Please enter your password')),
      );
      verifyNever(
        mockAuth.signInWithEmailAndPassword(
          email: anyNamed('email'),
          password: anyNamed('password'),
        ),
      );
    });

    for (final email in [
      '',
      'not-an-email',
      '@example.com',
      'scout@',
      'scout@example',
      'two words@example.com',
      'a@b@example.com',
    ]) {
      test('throws AuthExceptionInvalidEmail for "$email"', () async {
        await expectLater(
          authService.signInWithEmailAndPassword(
            email: email,
            password: 'ValidPass1',
          ),
          throwsA(isA<AuthExceptionInvalidEmail>()),
        );
        verifyNever(
          mockAuth.signInWithEmailAndPassword(
            email: anyNamed('email'),
            password: anyNamed('password'),
          ),
        );
      });
    }

    for (final (email, password) in [
      ('scout+frc@gmail.com', 'ValidPass1'),
      ("o'brien@team-7461.org", 'ValidPass1'),
      ('zoë@example.co.uk', 'ValidPass1'),
      ('test@example.com', 'sushi1'),
      ('test@example.com', 'alllowercase'),
    ]) {
      test('passes $email with password "$password" to Firebase', () async {
        firebaseAnswers(() async => credential);

        await authService.signInWithEmailAndPassword(
          email: email,
          password: password,
        );
        verify(
          mockAuth.signInWithEmailAndPassword(email: email, password: password),
        ).called(1);
      });
    }

    for (final (code, message) in [
      ('wrong-password', 'Incorrect email or password'),
      ('user-not-found', 'Incorrect email or password'),
      // What Firebase sends for a wrong email or password when email
      // enumeration protection is on.
      ('invalid-credential', 'Incorrect email or password'),
      // What the Windows plugin sends for the same answer.
      ('unknown-error', 'Incorrect email or password'),
      ('invalid-email', 'Please enter a valid email address'),
      ('user-disabled', 'This account has been disabled'),
      ('too-many-requests', 'Too many failed attempts. Please try again later'),
      ('network-request-failed', 'Network error. Please check your connection'),
      ('some-new-code', 'Authentication failed'),
    ]) {
      test('Firebase code $code reads "$message"', () async {
        firebaseAnswers(
          () async => throw FirebaseAuthException(
            code: code,
            message: 'technical text',
          ),
        );
        await expectLater(signIn(), throwsA(_authError(message)));
      });
    }

    // The Windows plugin does this without a network.
    testWidgets('no answer is a network error', (tester) async {
      firebaseAnswers(() => Completer<UserCredential>().future);
      Object? error;
      unawaited(signIn().then((_) {}, onError: (Object e) => error = e));
      await tester.pump(const Duration(seconds: 19));
      expect(error, isNull);
      await tester.pump(const Duration(seconds: 1));
      expect(error, isA<AuthExceptionNetworkError>());
    });

    test('any other failure is a network error', () async {
      firebaseAnswers(() async => throw Exception('socket closed'));
      await expectLater(signIn(), throwsA(isA<AuthExceptionNetworkError>()));
    });

    // Nothing shows the picture, so the app does not store its link. A sign-in
    // removes the link that version 1.2.0 or older stored.
    for (final stored in [null, 'https://example.org/old.png']) {
      test('does not store the picture link, stored before: $stored', () async {
        when(user.photoURL).thenReturn('https://example.org/a.png');
        firebaseAnswers(() async => credential);
        if (stored != null) {
          await firestore.doc('users/alice').set({
            'email': 'alice@example.com',
            'photoURL': stored,
          });
        }
        await signIn();
        final data = (await userDocument())!;
        expect(data['email'], 'alice@example.com');
        expect(data.containsKey('photoURL'), isFalse);
      });
    }

    // The rules refuse a new user document with any membership in it.
    test('the first sign-in creates a user document with no teams', () async {
      firebaseAnswers(() async => credential);
      await signIn();

      final data = (await userDocument())!;
      expect(data['email'], 'alice@example.com');
      expect(data['displayName'], 'Alice');
      expect(data['teamMemberships'], isEmpty);
      expect(data, isNot(contains('currentTeamId')));
    });

    // delete_account can stop after it deleted the profile. The rules then refuse
    // a new one for 70 minutes, and the person must reach the delete button.
    test('a refused user document does not stop the sign-in', () async {
      firebaseAnswers(() async => credential);
      whenCalling(Invocation.method(#set, null))
          .on(firestore.doc('users/alice'))
          .thenThrow(
            FirebaseException(
              plugin: 'cloud_firestore',
              code: 'permission-denied',
            ),
          );
      await signIn();
      expect(await userDocument(), isNull);
    });

    test('another failure of the user document is still an error', () async {
      firebaseAnswers(() async => credential);
      whenCalling(Invocation.method(#set, null))
          .on(firestore.doc('users/alice'))
          .thenThrow(
            FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'),
          );
      await expectLater(signIn(), throwsA(isA<AuthExceptionNetworkError>()));
    });

    test('a later sign-in keeps the teams', () async {
      await firestore.doc('users/alice').set({
        'email': 'alice@example.com',
        'displayName': 'Alice',
        'currentTeamId': 'teamA',
        'teamMemberships': {'teamA': 'admin', 'teamB': 'member'},
      });
      firebaseAnswers(() async => credential);
      await signIn();

      final data = (await userDocument())!;
      expect(data['currentTeamId'], 'teamA');
      expect(data['teamMemberships'], {'teamA': 'admin', 'teamB': 'member'});
      expect(data['lastLoginAt'], isNotNull);
    });
  });

  group('signInWithGoogle', () {
    AuthService withGoogle(GoogleSignInAccount? account) => AuthService(
      auth: mockAuth,
      firestore: firestore,
      googleSignIn: _FakeGoogleSignIn(account: account),
    );

    test('signs in to Firebase with the Google tokens', () async {
      when(
        mockAuth.signInWithCredential(any),
      ).thenAnswer((_) async => credential);

      await withGoogle(_GoogleAccount()).signInWithGoogle();

      final sent =
          verify(mockAuth.signInWithCredential(captureAny)).captured.single
              as OAuthCredential;
      expect(sent.accessToken, 'google-access');
      expect(sent.idToken, 'google-id');
      expect((await userDocument())!['teamMemberships'], isEmpty);
    });

    test('closing the Google window is not a network error', () async {
      await expectLater(
        withGoogle(null).signInWithGoogle(),
        throwsA(_authError('Sign in cancelled')),
      );
      verifyNever(mockAuth.signInWithCredential(any));
    });

    test('a Firebase refusal reads as a plain message', () async {
      when(
        mockAuth.signInWithCredential(any),
      ).thenThrow(FirebaseAuthException(code: 'user-disabled'));

      await expectLater(
        withGoogle(_GoogleAccount()).signInWithGoogle(),
        throwsA(_authError('This account has been disabled')),
      );
    });

    test('Windows and Linux have no Google sign-in', () async {
      await expectLater(
        authService.signInWithGoogle(),
        throwsA(_authError('Google Sign-In is not supported on this platform')),
      );
    });
  });

  group('signInWithApple', () {
    AuthService service(AppleFlow? flow, {AppleBrowserSignIn? browser}) =>
        AuthService(
          auth: mockAuth,
          firestore: firestore,
          appleFlow: flow,
          appleBrowser: browser,
        );

    void pluginAnswers(Future<UserCredential> Function() answer) =>
        when(mockAuth.signInWithProvider(any)).thenAnswer((_) => answer());

    test('is refused while the switch is off', () async {
      expect(service(null).isAppleSignInSupported, isFalse);
      await expectLater(
        service(null).signInWithApple(),
        throwsA(isA<AuthException>()),
      );
      verifyZeroInteractions(mockAuth);
    });

    test('asks the plugin for the name and the email address', () async {
      pluginAnswers(() async => credential);
      await service(AppleFlow.plugin).signInWithApple();

      final provider =
          verify(mockAuth.signInWithProvider(captureAny)).captured.single
              as AppleAuthProvider;
      expect(provider.scopes, ['email', 'name']);
      expect((await userDocument())!['displayName'], 'Alice');
    });

    // Apple gives no name after the first time, and a person can hide the
    // address. The rules accept both.
    test('works without a name and an email address', () async {
      when(user.email).thenReturn(null);
      when(user.displayName).thenReturn(null);
      pluginAnswers(() async => credential);
      await service(AppleFlow.plugin).signInWithApple();

      final data = (await userDocument())!;
      expect(data['email'], '');
      expect(data['displayName'], isNull);
      expect(data['teamMemberships'], isEmpty);
    });

    test('a later sign-in without a name keeps the stored one', () async {
      await firestore.doc('users/alice').set({
        'email': 'alice@example.com',
        'displayName': 'Alice',
        'teamMemberships': {'teamA': 'member'},
      });
      when(user.displayName).thenReturn(null);
      pluginAnswers(() async => credential);
      await service(AppleFlow.plugin).signInWithApple();

      final data = (await userDocument())!;
      expect(data['displayName'], 'Alice');
      expect(data['teamMemberships'], {'teamA': 'member'});
    });

    // A sign-in with a late answer creates no profile. A join or a create then
    // makes one with only the teams in it.
    test('a later sign-in fills an empty profile', () async {
      for (final empty in [
        <String, Object?>{},
        {'email': '', 'displayName': ''},
        {'email': null, 'displayName': null},
      ]) {
        await firestore.doc('users/alice').set({
          ...empty,
          'teamMemberships': {'teamA': 'member'},
        });
        pluginAnswers(() async => credential);
        await service(AppleFlow.plugin).signInWithApple();

        final data = (await userDocument())!;
        expect(data['email'], 'alice@example.com', reason: '$empty');
        expect(data['displayName'], 'Alice', reason: '$empty');
        expect(data['teamMemberships'], {'teamA': 'member'});
      }
    });

    test('a later sign-in never changes a stored value', () async {
      await firestore.doc('users/alice').set({
        'email': 'old@example.com',
        'displayName': 'Old',
      });
      pluginAnswers(() async => credential);
      await service(AppleFlow.plugin).signInWithApple();
      final data = (await userDocument())!;
      expect(data['email'], 'old@example.com');
      expect(data['displayName'], 'Old');
    });

    test('a later sign-in stores no empty value', () async {
      await firestore.doc('users/alice').set({
        'teamMemberships': {'teamA': 'member'},
      });
      when(user.email).thenReturn(null);
      when(user.displayName).thenReturn('');
      pluginAnswers(() async => credential);
      await service(AppleFlow.plugin).signInWithApple();
      final data = (await userDocument())!;
      expect(data.containsKey('email'), isFalse);
      expect(data.containsKey('displayName'), isFalse);
    });

    for (final code in [
      'canceled', // iOS and macOS
      'web-context-canceled', // Android
      'user-cancelled', // the page of Apple
      'redirect-cancelled-by-user',
      'popup-closed-by-user',
    ]) {
      test('$code is a cancel', () async {
        pluginAnswers(() async => throw FirebaseAuthException(code: code));
        await expectLater(
          service(AppleFlow.plugin).signInWithApple(),
          throwsA(isA<AppleSignInCancelled>()),
        );
        expect(await userDocument(), isNull);
      });
    }

    for (final code in [
      'account-exists-with-different-credential',
      // What the Windows plugin sends.
      'account-exists-with-different-credentials',
      'email-already-in-use',
    ]) {
      test('$code tells the person to sign in as before', () async {
        pluginAnswers(
          () async => throw FirebaseAuthException(
            code: code,
            email: 'alice@example.com',
            credential: AppleAuthProvider.credential('secret'),
          ),
        );
        await expectLater(
          service(AppleFlow.plugin).signInWithApple(),
          throwsA(isA<AuthExceptionOtherSignIn>()),
        );
        // Never joined by the app: the address proves nothing here.
        verifyNever(mockAuth.signInWithCredential(any));
        verifyNever(user.linkWithCredential(any));
      });
    }

    for (final (error, message) in <(Object, String)>[
      (
        FirebaseAuthException(code: 'network-request-failed'),
        'Network error. Please check your connection',
      ),
      (
        FirebaseAuthException(code: 'user-disabled'),
        'This account has been disabled',
      ),
      (FirebaseAuthException(code: 'unknown', message: 'secret'), 'Authentication failed'),
      (Exception('secret'), "Couldn't sign in with Apple. Try again."),
    ]) {
      test('a failure reads "$message"', () async {
        pluginAnswers(() async => throw error);
        await expectLater(
          service(AppleFlow.plugin).signInWithApple(),
          throwsA(_authError(message)),
        );
      });
    }

    // With a school address, Firebase gives the account to Apple. Google then
    // gets this answer.
    test('Google tells a person who used Apple to do that again', () async {
      when(mockAuth.signInWithCredential(any)).thenThrow(
        FirebaseAuthException(code: 'account-exists-with-different-credential'),
      );
      for (final (flow, message) in [
        (
          AppleFlow.plugin,
          'An account with this email address already exists. Sign in with Apple.',
        ),
        (null, 'Authentication failed'), // as before
      ]) {
        await expectLater(
          AuthService(
            auth: mockAuth,
            firestore: firestore,
            googleSignIn: _FakeGoogleSignIn(account: _GoogleAccount()),
            appleFlow: flow,
          ).signInWithGoogle(),
          throwsA(_authError(message)),
        );
      }
    });

    group('on Windows', () {
      const answer = AppleBrowserResult(idToken: 'token', rawNonce: 'raw');

      setUp(() {
        when(
          mockAuth.signInWithCredential(any),
        ).thenAnswer((_) async => credential);
      });

      test('gives Firebase the token and the secret of the nonce', () async {
        await service(
          AppleFlow.browser,
          browser: _Browser(() async => answer),
        ).signInWithApple();

        final sent =
            verify(mockAuth.signInWithCredential(captureAny)).captured.single
                as OAuthCredential;
        expect(sent.providerId, 'apple.com');
        // The Windows plugin ignores the method 'apple.com'.
        expect(sent.signInMethod, 'oauth');
        expect(sent.idToken, 'token');
        expect(sent.rawNonce, 'raw');
        verifyNever(mockAuth.signInWithProvider(any));
        verifyNever(user.updateDisplayName(any));
        expect((await userDocument())!['displayName'], 'Alice');
      });

      // The token holds no name, so Firebase does not know it.
      test('stores the name that only the browser sent', () async {
        when(user.displayName).thenReturn(null);
        // The name is a help. The person is signed in already.
        when(user.updateDisplayName(any)).thenThrow(Exception('no network'));
        await service(
          AppleFlow.browser,
          browser: _Browser(
            () async => const AppleBrowserResult(
              idToken: 'token',
              rawNonce: 'raw',
              name: 'Zoë Li',
            ),
          ),
        ).signInWithApple();

        verify(user.updateDisplayName('Zoë Li')).called(1);
        expect((await userDocument())!['displayName'], 'Zoë Li');
      });

      test('a cancel stays a cancel', () async {
        final browser = _Browser(
          () async => throw const AppleSignInCancelled(),
        );
        final apple = service(AppleFlow.browser, browser: browser);
        await expectLater(
          apple.signInWithApple(),
          throwsA(isA<AppleSignInCancelled>()),
        );
        verifyNever(mockAuth.signInWithCredential(any));

        apple.cancelAppleSignIn();
        expect(browser.cancels, 1);
      });

      // Apple never sends the name again.
      testWidgets('a late answer of Firebase keeps the name', (tester) async {
        final late = Completer<UserCredential>();
        when(user.displayName).thenReturn(null);
        when(mockAuth.currentUser).thenReturn(user);
        when(
          mockAuth.signInWithCredential(any),
        ).thenAnswer((_) => late.future);
        Object? error;
        unawaited(
          service(
            AppleFlow.browser,
            browser: _Browser(
              () async => const AppleBrowserResult(
                idToken: 'token',
                rawNonce: 'raw',
                name: 'Zoë Li',
              ),
            ),
          ).signInWithApple().catchError((Object e) => error = e),
        );
        await tester.pump(const Duration(seconds: 20));
        expect(error, isA<AuthExceptionNetworkError>());
        late.complete(credential);
        await tester.pumpAndSettle();
        verify(user.updateDisplayName('Zoë Li')).called(1);
        expect((await userDocument())!['displayName'], 'Zoë Li');
      });

      // The plugin never answers without a network.
      testWidgets('no answer of Firebase is a network error', (tester) async {
        when(
          mockAuth.signInWithCredential(any),
        ).thenAnswer((_) => Completer<UserCredential>().future);
        Object? error;
        unawaited(
          service(AppleFlow.browser, browser: _Browser(() async => answer))
              .signInWithApple()
              .catchError((Object e) => error = e),
        );
        await tester.pump(const Duration(seconds: 20));
        expect(error, isA<AuthExceptionNetworkError>());
      });
    });

    group('in a browser', () {
      // The page goes away. If it is still here, the person came back.
      testWidgets('leaves the page, and ends if it does not', (tester) async {
        when(
          mockAuth.signInWithRedirect(any),
        ).thenAnswer((_) => Completer<void>().future);
        Object? error;
        unawaited(
          service(AppleFlow.redirect)
              .signInWithApple()
              .catchError((Object e) => error = e),
        );
        await tester.pump(const Duration(seconds: 29));
        expect(error, isNull);
        await tester.pump(const Duration(seconds: 1));
        expect(error, isA<AppleSignInCancelled>());
      });

      void redirectAnswers(Future<UserCredential> Function() answer) =>
          when(mockAuth.getRedirectResult()).thenAnswer((_) => answer());

      test('creates the profile when the page comes back', () async {
        redirectAnswers(() async => credential);
        await service(AppleFlow.redirect).finishAppleRedirect();
        expect((await userDocument())!['email'], 'alice@example.com');
      });

      test('does nothing at a normal start', () async {
        redirectAnswers(() async => _AppleCredential());
        await service(AppleFlow.redirect).finishAppleRedirect();
        expect((await firestore.collection('users').get()).docs, isEmpty);
      });

      test('a cancel is not a failure', () async {
        redirectAnswers(
          () async => throw FirebaseAuthException(code: 'user-cancelled'),
        );
        await service(AppleFlow.redirect).finishAppleRedirect();
      });

      test('a refusal reads as a plain message', () async {
        redirectAnswers(
          () async => throw FirebaseAuthException(
            code: 'account-exists-with-different-credential',
          ),
        );
        await expectLater(
          service(AppleFlow.redirect).finishAppleRedirect(),
          throwsA(isA<AuthExceptionOtherSignIn>()),
        );
      });

      test('no other platform looks for an answer', () async {
        for (final flow in [null, AppleFlow.plugin, AppleFlow.browser]) {
          await service(flow).finishAppleRedirect();
        }
        verifyNever(mockAuth.getRedirectResult());
      });
    });
  });

  /// The session of a person who signed in with [providers].
  void signedInWith(List<String> providers) {
    final token = MockIdTokenResult();
    when(token.claims).thenReturn({
      // The plugins give nested maps with untyped keys.
      'firebase': <Object?, Object?>{
        'identities': <Object?, Object?>{
          for (final provider in providers) provider: ['x'],
        },
      },
    });
    when(mockAuth.currentUser).thenReturn(user);
    when(user.getIdTokenResult(any)).thenAnswer((_) async => token);
  }

  AuthService appleService(AppleFlow? flow) =>
      AuthService(auth: mockAuth, firestore: firestore, appleFlow: flow);

  group('hasAppleAccess', () {
    test('is true only for a person who used Apple', () async {
      for (final flow in AppleFlow.values) {
        signedInWith(['email', 'apple.com']);
        expect(await appleService(flow).hasAppleAccess(), isTrue);
        signedInWith(['email', 'google.com']);
        expect(await appleService(flow).hasAppleAccess(), isFalse);
      }
    });

    // The person can use Apple for the first time on another device. The token
    // on this device does not know that for up to an hour.
    test('does not trust the token on the device', () async {
      signedInWith(['google.com']);
      final old = await user.getIdTokenResult();
      signedInWith(['google.com', 'apple.com']);
      when(user.getIdTokenResult(false)).thenAnswer((_) async => old);
      expect(await appleService(AppleFlow.plugin).hasAppleAccess(), isTrue);
    });

    // The answer to an earlier delete got lost, and the account is gone. The
    // server must get the second call, or the person never gets an answer.
    test('uses the old token if the account is gone', () async {
      for (final (providers, used) in [
        (['google.com'], isFalse),
        (['apple.com'], isTrue),
      ]) {
        signedInWith(providers);
        when(user.getIdTokenResult(true)).thenAnswer(
          (_) async => throw FirebaseAuthException(code: 'user-not-found'),
        );
        expect(await appleService(AppleFlow.browser).hasAppleAccess(), used);
      }
    });

    test('asks nobody while the switch is off', () async {
      signedInWith(['apple.com']);
      expect(await appleService(null).hasAppleAccess(), isFalse);
      verifyZeroInteractions(mockAuth);
      verifyNever(user.getIdTokenResult(any));
    });

    test('is false if nobody is signed in', () async {
      when(mockAuth.currentUser).thenReturn(null);
      expect(await appleService(AppleFlow.plugin).hasAppleAccess(), isFalse);
    });

    testWidgets('no answer is a network error', (tester) async {
      when(mockAuth.currentUser).thenReturn(user);
      when(
        user.getIdTokenResult(any),
      ).thenAnswer((_) => Completer<IdTokenResult>().future);
      Object? error;
      unawaited(
        appleService(AppleFlow.browser).hasAppleAccess().then<void>(
          (_) {},
          onError: (Object e) => error = e,
        ),
      );
      await tester.pump(const Duration(seconds: 20));
      expect(error, isA<AuthExceptionNetworkError>());
    });
  });

  group('revokeAppleAccess', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    late AuthService service;
    setUp(() {
      service = appleService(AppleFlow.plugin);
      when(mockAuth.currentUser).thenReturn(user);
    });

    void appleAnswers(Future<UserCredential> Function() answer) => when(
      user.reauthenticateWithProvider(any),
    ).thenAnswer((_) => answer());

    final failure = throwsA(isA<AppleRevokeFailed>());

    for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
      test('gives Apple a new code on $platform', () async {
        debugDefaultTargetPlatformOverride = platform;
        appleAnswers(() async => _AppleCredential(code: 'code'));
        await service.revokeAppleAccess();
        verify(mockAuth.revokeTokenWithAuthorizationCode('code')).called(1);
        verifyNever(mockAuth.revokeAccessToken(any));
      });
    }

    test('gives Apple a new access token on Android', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      appleAnswers(() async => _AppleCredential(accessToken: 'token'));
      await service.revokeAppleAccess();
      verify(mockAuth.revokeAccessToken('token')).called(1);
      verifyNever(mockAuth.revokeTokenWithAuthorizationCode(any));
    });

    test('fails at once on Windows and the web, which cannot do it', () async {
      for (final flow in [AppleFlow.browser, AppleFlow.redirect]) {
        await expectLater(appleService(flow).revokeAppleAccess(), failure);
      }
      verifyNever(user.reauthenticateWithProvider(any));
    });

    test('fails if the person cancels, or Apple gives no code', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      appleAnswers(() async => throw FirebaseAuthException(code: 'canceled'));
      await expectLater(service.revokeAppleAccess(), failure);
      appleAnswers(() async => _AppleCredential());
      await expectLater(service.revokeAppleAccess(), failure);
      verifyNever(mockAuth.revokeTokenWithAuthorizationCode(any));
    });

    test('fails if Apple refuses the code', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      appleAnswers(() async => _AppleCredential(code: 'code'));
      when(
        mockAuth.revokeTokenWithAuthorizationCode(any),
      ).thenThrow(FirebaseAuthException(code: 'internal-error'));
      await expectLater(service.revokeAppleAccess(), failure);
    });

    // The person types a password in this window, so the limit is long.
    testWidgets('fails if the window of Apple never answers', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      appleAnswers(() => Completer<UserCredential>().future);
      Object? error;
      unawaited(
        service.revokeAppleAccess().catchError((Object e) => error = e),
      );
      await tester.pump(const Duration(minutes: 4));
      expect(error, isNull);
      await tester.pump(const Duration(minutes: 1));
      expect(error, isA<AppleRevokeFailed>());
      debugDefaultTargetPlatformOverride = null;
    });

    // Without a credential of Apple, the plugin for iOS and macOS takes the
    // next sign-in for the same check, and it never answers.
    group('a sign-in after a check that failed', () {
      final needsRestart = throwsA(
        _authError(
          'Close SushiScout and open it again. Then sign in with Apple.',
        ),
      );

      setUp(
        () => when(
          mockAuth.signInWithProvider(any),
        ).thenAnswer((_) async => credential),
      );

      for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
        test('needs a restart after a cancel on $platform', () async {
          debugDefaultTargetPlatformOverride = platform;
          for (final code in ['canceled', 'failed', 'not-handled', 'unknown']) {
            appleAnswers(() async => throw FirebaseAuthException(code: code));
            await expectLater(service.revokeAppleAccess(), failure);
            await expectLater(service.signInWithApple(), needsRestart);
          }
          verifyNever(mockAuth.signInWithProvider(any));

          // The plugin forgets the check after a good one.
          appleAnswers(() async => _AppleCredential(code: 'code'));
          await service.revokeAppleAccess();
          await service.signInWithApple();
        });

        test('works after a refusal of Firebase on $platform', () async {
          debugDefaultTargetPlatformOverride = platform;
          for (final code in ['user-mismatch', 'network-request-failed']) {
            appleAnswers(() async => throw FirebaseAuthException(code: code));
            await expectLater(service.revokeAppleAccess(), failure);
            await service.signInWithApple();
          }
          when(
            mockAuth.revokeTokenWithAuthorizationCode(any),
          ).thenThrow(FirebaseAuthException(code: 'internal-error'));
          appleAnswers(() async => _AppleCredential(code: 'code'));
          await expectLater(service.revokeAppleAccess(), failure);
          await service.signInWithApple();
        });
      }

      test('works after a cancel on Android', () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        appleAnswers(
          () async => throw FirebaseAuthException(code: 'web-context-canceled'),
        );
        await expectLater(service.revokeAppleAccess(), failure);
        await service.signInWithApple();
      });
    });
  });

  // Scouts share tablets. If the Google session stays, the next person signs in
  // as the last one with no account choice.
  test('signOut ends the Firebase session and the Google session', () async {
    final google = _FakeGoogleSignIn();
    await AuthService(
      auth: mockAuth,
      firestore: firestore,
      googleSignIn: google,
    ).signOut();

    verify(mockAuth.signOut()).called(1);
    expect(google.signedOut, isTrue);
  });

  group('forceRefreshClaims', () {
    // Without `true`, Firebase returns the cached token. A new member then has
    // no claim, and the rules refuse every read for up to an hour.
    test('asks the server for a new token and returns its claims', () async {
      final token = MockIdTokenResult();
      when(token.claims).thenReturn({
        'teams': {'teamA': 'member'},
      });
      when(mockAuth.currentUser).thenReturn(user);
      when(user.getIdTokenResult(any)).thenAnswer((_) async => token);

      expect(await authService.forceRefreshClaims(), {
        'teams': {'teamA': 'member'},
      });
      expect(verify(user.getIdTokenResult(captureAny)).captured, [true]);
    });

    // The Windows plugin gives the token only.
    test('reads the claims from the token if the plugin gives none', () async {
      const payload = {
        'name': 'Zoë?>',
        'teams': {'teamA': 'member'},
      };
      final part = base64Url.encode(utf8.encode(jsonEncode(payload)));
      final token = MockIdTokenResult();
      when(token.claims).thenReturn(null);
      // A real token has no padding.
      when(token.token).thenReturn('head.${part.replaceAll('=', '')}.sign');
      when(mockAuth.currentUser).thenReturn(user);
      when(user.getIdTokenResult(any)).thenAnswer((_) async => token);

      expect(await authService.forceRefreshClaims(), payload);
      await authService.refreshStaleClaims({'teamA': 'member'});
      expect(verify(user.getIdTokenResult(captureAny)).captured, [true, false]);
    });

    group('connects Firestore again with the new token', () {
      tearDown(() => debugDefaultTargetPlatformOverride = null);

      Future<List<String>> callsOn(
        TargetPlatform platform, {
        bool reconnect = true,
      }) async {
        debugDefaultTargetPlatformOverride = platform;
        final network = _NetworkCalls();
        final token = MockIdTokenResult();
        when(token.claims).thenReturn({'teams': <String, String>{}});
        when(mockAuth.currentUser).thenReturn(user);
        when(user.getIdTokenResult(any)).thenAnswer((_) async {
          network.calls.add('token');
          return token;
        });
        await AuthService(
          auth: mockAuth,
          firestore: network,
        ).forceRefreshClaims(reconnect: reconnect);
        return network.calls;
      }

      test('on Windows', () async {
        expect(await callsOn(TargetPlatform.windows), [
          'token',
          'disable',
          'enable',
        ]);
      });

      test('not after a leave', () async {
        expect(await callsOn(TargetPlatform.windows, reconnect: false), [
          'token',
        ]);
      });

      test('not on a phone, which does it by itself', () async {
        expect(await callsOn(TargetPlatform.android), ['token']);
      });
    });

    test('has no claims when nobody is signed in', () async {
      when(mockAuth.currentUser).thenReturn(null);
      expect(await authService.forceRefreshClaims(), isEmpty);
    });
  });

  group('refreshStaleClaims', () {
    /// Whether a token with [claims] is refreshed, for a teamA admin.
    Future<bool> refreshes(Map<String, dynamic>? claims) async {
      final token = MockIdTokenResult();
      when(mockAuth.currentUser).thenReturn(user);
      when(token.claims).thenReturn(claims);
      when(user.getIdTokenResult(any)).thenAnswer((_) async => token);

      await authService.refreshStaleClaims({'teamA': 'admin'});
      return verify(user.getIdTokenResult(captureAny)).captured.contains(true);
    }

    test('refreshes after a promotion', () async {
      expect(
        await refreshes({
          'teams': {'teamA': 'member'},
        }),
        isTrue,
      );
    });

    test('refreshes after a removal from another team', () async {
      expect(
        await refreshes({
          'teams': {'teamA': 'admin', 'teamB': 'member'},
        }),
        isTrue,
      );
    });

    test('refreshes a token with no teams', () async {
      expect(await refreshes({}), isTrue);
      expect(await refreshes(null), isTrue);
    });

    test('keeps a token that is up to date', () async {
      // The web plugin returns nested maps with untyped keys.
      expect(
        await refreshes({
          'teams': <Object?, Object?>{'teamA': 'admin'},
        }),
        isFalse,
      );
    });
  });

  group('sendPasswordResetEmail', () {
    void firebaseThrows(Object error) => when(
      mockAuth.sendPasswordResetEmail(email: anyNamed('email')),
    ).thenThrow(error);

    for (final email in ['test@example.com', 'scout+frc@gmail.com']) {
      test('asks Firebase to write to $email', () async {
        await authService.sendPasswordResetEmail(email);
        verify(mockAuth.sendPasswordResetEmail(email: email)).called(1);
      });
    }

    for (final email in ['', 'not-an-email']) {
      test('refuses "$email" without calling Firebase', () async {
        await expectLater(
          authService.sendPasswordResetEmail(email),
          throwsA(isA<AuthExceptionInvalidEmail>()),
        );
        verifyNever(mockAuth.sendPasswordResetEmail(email: anyNamed('email')));
      });
    }

    testWidgets('no answer is a network error', (tester) async {
      when(
        mockAuth.sendPasswordResetEmail(email: anyNamed('email')),
      ).thenAnswer((_) => Completer<void>().future);
      Object? error;
      unawaited(
        authService
            .sendPasswordResetEmail('test@example.com')
            .catchError((Object e) => error = e),
      );
      await tester.pump(const Duration(seconds: 20));
      expect(error, isA<AuthExceptionNetworkError>());
    });

    // An error here would tell a stranger which emails have an account.
    test('treats user-not-found like success', () async {
      firebaseThrows(FirebaseAuthException(code: 'user-not-found'));
      await expectLater(
        authService.sendPasswordResetEmail('test@example.com'),
        completes,
      );
    });

    test('maps other Firebase errors to a plain message', () async {
      firebaseThrows(FirebaseAuthException(code: 'network-request-failed'));
      await expectLater(
        authService.sendPasswordResetEmail('test@example.com'),
        throwsA(_authError('Network error. Please check your connection')),
      );
    });

    test('maps too-many-requests to AuthExceptionTooManyAttempts', () async {
      firebaseThrows(FirebaseAuthException(code: 'too-many-requests'));
      await expectLater(
        authService.sendPasswordResetEmail('test@example.com'),
        throwsA(isA<AuthExceptionTooManyAttempts>()),
      );
    });

    test('hides the text of an unknown error', () async {
      firebaseThrows(Exception('socket closed'));
      await expectLater(
        authService.sendPasswordResetEmail('test@example.com'),
        throwsA(_authError('Please check your connection and try again')),
      );
    });
  });
}
