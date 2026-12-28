import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/auth/apple_sign_in_config.dart';
import 'package:frontend/core/auth/auth_exceptions.dart';
import 'package:frontend/core/auth/auth_service.dart';
import 'package:frontend/core/auth/auth_state.dart';
import 'package:frontend/data/repositories/auth_repository.dart';
import 'package:frontend/presentation/providers/auth_provider.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import 'auth_provider_email_test.mocks.dart';

class _Credential extends Fake implements UserCredential {}

class _User extends Fake implements User {
  @override
  String get uid => 'alice';
  @override
  String? get email => 'alice@example.com';
  @override
  String? get displayName => 'Alice';
  @override
  String? get photoURL => null;
}

@GenerateNiceMocks([MockSpec<AuthService>(), MockSpec<AuthRepository>()])
void main() {
  late ProviderContainer container;
  late MockAuthService mockAuthService;
  late MockAuthRepository mockAuthRepository;

  setUp(() {
    mockAuthService = MockAuthService();
    mockAuthRepository = MockAuthRepository();
    container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWithValue(mockAuthService),
        authRepositoryProvider.overrideWithValue(mockAuthRepository),
      ],
    );
    addTearDown(container.dispose);

    when(
      mockAuthRepository.authStateChanges,
    ).thenAnswer((_) => const Stream.empty());
  });

  AuthState state() => container.read(authProvider);
  AuthNotifier notifier() => container.read(authProvider.notifier);

  group('signInWithApple', () {
    void serviceAnswers(Future<void> Function() answer) =>
        when(mockAuthService.signInWithApple()).thenAnswer((_) => answer());

    test('a sign-in without an auth event opens the app', () async {
      serviceAnswers(() async {});
      when(
        mockAuthRepository.getCurrentUserProfile(),
      ).thenAnswer((_) async => null);
      await notifier().signInWithApple();
      expect(state().status, AuthStatus.needsTeamSelection);
    });

    // "loading" replaces the login screen, which has the cancel button.
    test('keeps the login screen until there is an answer', () async {
      final answer = Completer<void>();
      serviceAnswers(() => answer.future);
      final seen = <AuthStatus>[];
      container.listen(authProvider, (_, next) => seen.add(next.status));
      final done = notifier().signInWithApple();
      await pumpEventQueue();
      expect(state().status, AuthStatus.unauthenticated);
      answer.completeError(const AppleSignInCancelled());
      await done;
      expect(seen, isNot(contains(AuthStatus.loading)));
    });

    test('a cancel shows no error, and removes an old one', () async {
      serviceAnswers(() async => throw const AuthExceptionOtherSignIn());
      await notifier().signInWithApple();
      expect(state().errorMessage, contains('that you did before'));

      serviceAnswers(() async => throw const AppleSignInCancelled());
      await notifier().signInWithApple();
      expect(state().status, AuthStatus.unauthenticated);
      expect(state().errorMessage, isNull);
    });

    test('a failure does not close an app that is signed in', () async {
      final users = StreamController<User?>();
      addTearDown(users.close);
      when(mockAuthRepository.authStateChanges).thenAnswer((_) => users.stream);
      when(mockAuthRepository.currentUser).thenReturn(_User());
      when(
        mockAuthRepository.getCurrentUserProfile(),
      ).thenAnswer((_) async => null);
      for (final error in const [
        AuthExceptionNetworkError(),
        AppleSignInCancelled(),
      ]) {
        serviceAnswers(() async {
          users.add(_User());
          await pumpEventQueue();
          throw error;
        });
        await notifier().signInWithApple();
        expect(state().userId, 'alice');
        expect(state().hasError, isFalse);
      }
    });

    test('a cancel in the app reaches the service', () {
      notifier().cancelAppleSignIn();
      verify(mockAuthService.cancelAppleSignIn()).called(1);
    });
  });

  // The web app starts again when the page comes back from Apple.
  group('the answer of a redirect', () {
    late StreamController<User?> users;

    setUp(() {
      users = StreamController<User?>();
      addTearDown(users.close);
      when(mockAuthRepository.authStateChanges).thenAnswer((_) => users.stream);
      container = ProviderContainer(
        overrides: [
          appleFlowProvider.overrideWithValue(AppleFlow.redirect),
          authServiceProvider.overrideWithValue(mockAuthService),
          authRepositoryProvider.overrideWithValue(mockAuthRepository),
        ],
      );
      addTearDown(container.dispose);
    });

    // The browser can send the two in either order.
    for (final failsFirst in [true, false]) {
      test('a refusal is on the login screen, first: $failsFirst', () async {
        final answer = Completer<void>();
        when(
          mockAuthService.finishAppleRedirect(),
        ).thenAnswer((_) => answer.future);
        container.listen(authProvider, (_, _) {});
        void fail() => answer.completeError(const AuthExceptionOtherSignIn());

        if (failsFirst) fail();
        await pumpEventQueue();
        users.add(null);
        await pumpEventQueue();
        if (!failsFirst) fail();
        await pumpEventQueue();
        expect(state().status, AuthStatus.error);
        expect(state().errorMessage, contains('that you did before'));

        // A later sign-out does not show it again.
        users.add(null);
        await pumpEventQueue();
        expect(state().status, AuthStatus.unauthenticated);
      });
    }

    // The sign-in worked, and only the profile failed.
    for (final failsFirst in [true, false]) {
      test('an old failure stays away, first: $failsFirst', () async {
        when(mockAuthRepository.currentUser).thenReturn(_User());
        when(
          mockAuthRepository.getCurrentUserProfile(),
        ).thenAnswer((_) async => null);
        final answer = Completer<void>();
        when(
          mockAuthService.finishAppleRedirect(),
        ).thenAnswer((_) => answer.future);
        container.listen(authProvider, (_, _) {});
        void fail() => answer.completeError(const AuthExceptionNetworkError());

        if (failsFirst) fail();
        await pumpEventQueue();
        users.add(_User());
        await pumpEventQueue();
        if (!failsFirst) fail();
        await pumpEventQueue();
        expect(state().status, AuthStatus.needsTeamSelection);

        when(mockAuthRepository.currentUser).thenReturn(null);
        users.add(null);
        await pumpEventQueue();
        expect(state().status, AuthStatus.unauthenticated);
        expect(state().errorMessage, isNull);
      });
    }

    test('a failure does not close an app that is signed in', () async {
      when(mockAuthRepository.currentUser).thenReturn(_User());
      when(
        mockAuthRepository.getCurrentUserProfile(),
      ).thenAnswer((_) async => null);
      final answer = Completer<void>();
      when(
        mockAuthService.finishAppleRedirect(),
      ).thenAnswer((_) => answer.future);
      container.listen(authProvider, (_, _) {});
      users.add(_User());
      await pumpEventQueue();
      answer.completeError(const AuthExceptionNetworkError());
      await pumpEventQueue();
      expect(state().status, AuthStatus.needsTeamSelection);
    });
  });

  group('signInWithEmailAndPassword', () {
    void serviceAnswers(Future<UserCredential> Function() answer) => when(
      mockAuthService.signInWithEmailAndPassword(
        email: anyNamed('email'),
        password: anyNamed('password'),
      ),
    ).thenAnswer((_) => answer());

    test('signs in with the given email and password', () async {
      serviceAnswers(() async => _Credential());

      await notifier().signInWithEmailAndPassword(
        'test@example.com',
        'ValidPass1',
      );

      verify(
        mockAuthService.signInWithEmailAndPassword(
          email: 'test@example.com',
          password: 'ValidPass1',
        ),
      ).called(1);
      expect(state().hasError, isFalse);
    });

    // Firebase sends no event for this, because the person did not change.
    test('a sign-in after a failed profile load opens the app', () async {
      serviceAnswers(() async => _Credential());
      when(
        mockAuthRepository.getCurrentUserProfile(),
      ).thenAnswer((_) async => null);
      await notifier().signInWithEmailAndPassword('test@example.com', 'x');
      expect(state().status, AuthStatus.needsTeamSelection);
    });

    // The auth event already loaded the profile, and the person taps "create
    // team" before the sign-in ends. A second load would show the form again.
    test('a sign-in with an auth event loads the profile once', () async {
      final user = _User();
      final users = StreamController<User?>();
      addTearDown(users.close);
      when(mockAuthRepository.authStateChanges).thenAnswer((_) => users.stream);
      when(
        mockAuthRepository.getCurrentUserProfile(),
      ).thenAnswer((_) async => null);
      serviceAnswers(() async {
        users.add(user);
        await pumpEventQueue();
        return _Credential();
      });
      await notifier().signInWithEmailAndPassword('test@example.com', 'x');
      verify(mockAuthRepository.getCurrentUserProfile()).called(1);
    });

    // The first try got no answer in time, so the person tried again. Then the
    // late answer to the first try signs them in, and the second try fails.
    test('a failure does not close an app that is signed in', () async {
      final users = StreamController<User?>();
      addTearDown(users.close);
      when(mockAuthRepository.authStateChanges).thenAnswer((_) => users.stream);
      when(mockAuthRepository.currentUser).thenReturn(_User());
      when(
        mockAuthRepository.getCurrentUserProfile(),
      ).thenAnswer((_) async => null);
      serviceAnswers(() async {
        users.add(_User());
        await pumpEventQueue();
        throw const AuthExceptionNetworkError();
      });
      await notifier().signInWithEmailAndPassword('test@example.com', 'x');
      expect(state().status, AuthStatus.needsTeamSelection);
      expect(state().userId, 'alice');
    });

    test('a refusal shows its message and stops the spinner', () async {
      serviceAnswers(() async => throw const AuthExceptionWrongPassword());

      await notifier().signInWithEmailAndPassword('test@example.com', 'wrong');

      expect(state().status, AuthStatus.error);
      expect(state().errorMessage, 'Incorrect email or password');
    });

    // "loading" replaces the login screen, and the typed email is lost.
    test('keeps the login screen until the server answers', () async {
      serviceAnswers(() async => throw const AuthExceptionWrongPassword());
      await notifier().signInWithEmailAndPassword('test@example.com', 'wrong');

      final answer = Completer<UserCredential>();
      serviceAnswers(() => answer.future);
      when(
        mockAuthRepository.getCurrentUserProfile(),
      ).thenAnswer((_) => Completer<Never>().future);
      unawaited(notifier().signInWithEmailAndPassword('test@example.com', 'x'));
      expect(state().status, AuthStatus.unauthenticated);
      expect(state().errorMessage, isNull);

      answer.complete(_Credential());
      await pumpEventQueue();
      expect(state().status, AuthStatus.loading);
    });

    test('an unexpected error stops the spinner', () async {
      serviceAnswers(() async => throw StateError('boom'));

      await notifier().signInWithEmailAndPassword('test@example.com', 'x');

      expect(state().status, AuthStatus.error);
      expect(
        state().errorMessage,
        'Sign in failed: An unexpected error occurred. Please try again.',
      );
    });

    // The service puts the text of any other error in this exception.
    test('no network shows no technical text', () async {
      serviceAnswers(
        () async => throw const AuthExceptionNetworkError(
          '[cloud_firestore/unavailable] The client is offline.',
        ),
      );

      await notifier().signInWithEmailAndPassword('test@example.com', 'x');

      expect(
        state().errorMessage,
        'Network connection error. Please check your internet and try again.',
      );
    });
  });

  group('signInWithGoogle', () {
    test('a sign-in after a failed profile load opens the app', () async {
      when(
        mockAuthRepository.getCurrentUserProfile(),
      ).thenAnswer((_) async => null);
      await notifier().signInWithGoogle();
      expect(state().status, AuthStatus.needsTeamSelection);
    });

    test('a closed Google window stops the spinner', () async {
      when(
        mockAuthRepository.signInWithGoogle(),
      ).thenAnswer((_) async => throw const AuthException('Sign in cancelled'));

      await notifier().signInWithGoogle();

      expect(state().status, AuthStatus.error);
      expect(state().errorMessage, 'Sign in cancelled');
    });

    test('an unexpected error stops the spinner', () async {
      when(
        mockAuthRepository.signInWithGoogle(),
      ).thenAnswer((_) async => throw StateError('boom'));

      await notifier().signInWithGoogle();

      expect(state().status, AuthStatus.error);
      expect(
        state().errorMessage,
        'Sign in failed: An unexpected error occurred. Please try again.',
      );
    });

    test('no network shows no technical text', () async {
      when(mockAuthRepository.signInWithGoogle()).thenAnswer(
        (_) async => throw const AuthExceptionNetworkError(
          'PlatformException(network_error, ApiException: 7: , null, null)',
        ),
      );

      await notifier().signInWithGoogle();

      expect(
        state().errorMessage,
        'Network connection error. Please check your internet and try again.',
      );
    });
  });

  group('sendPasswordResetEmail', () {
    test('asks for a reset of the given email', () async {
      await notifier().sendPasswordResetEmail('test@example.com');

      verify(
        mockAuthService.sendPasswordResetEmail('test@example.com'),
      ).called(1);
    });

    test('throws on failure and leaves the auth state alone', () async {
      when(
        mockAuthService.sendPasswordResetEmail(any),
      ).thenThrow(const AuthExceptionNetworkError());
      final before = state();

      await expectLater(
        notifier().sendPasswordResetEmail('test@example.com'),
        throwsA(isA<AuthExceptionNetworkError>()),
      );

      expect(state(), same(before));
    });
  });
}
