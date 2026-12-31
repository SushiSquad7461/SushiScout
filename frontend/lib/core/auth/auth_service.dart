import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, mapEquals;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'apple_browser_sign_in.dart';
import 'apple_sign_in_config.dart';
import 'auth_exceptions.dart';
import 'windows_token.dart' show refusedSession;
import '../../data/models/user_profile.dart';

class AuthService {
  /// Without a network, the Windows plugin never answers. If the answer comes
  /// after this limit, the app still signs the person in.
  static const _answerLimit = Duration(seconds: 20);

  final FirebaseAuth _auth;
  final GoogleSignIn? _googleSignIn;
  final FirebaseFirestore _firestore;
  final AppleFlow? _appleFlow;
  final AppleBrowserSignIn _appleBrowser;

  AuthService({
    FirebaseAuth? auth,
    GoogleSignIn? googleSignIn,
    FirebaseFirestore? firestore,
    AppleFlow? appleFlow,
    AppleBrowserSignIn? appleBrowser,
  })  : _auth = auth ?? FirebaseAuth.instance,
        _googleSignIn = googleSignIn,
        _appleFlow = appleFlow,
        _appleBrowser = appleBrowser ?? AppleBrowserSignIn(),
        _firestore = firestore ?? FirebaseFirestore.instance;

  Stream<User?> get authStateChanges => _auth.authStateChanges();

  User? get currentUser => _auth.currentUser;

  bool get isGoogleSignInSupported => _googleSignIn != null;

  Future<UserCredential> signInWithGoogle() async {
    if (_googleSignIn == null) {
      throw const AuthException('Google Sign-In is not supported on this platform');
    }
    
    try {
      final GoogleSignInAccount? googleUser = await _googleSignIn.signIn();

      if (googleUser == null) {
        throw const AuthException('Sign in cancelled');
      }

      final GoogleSignInAuthentication googleAuth =
          await googleUser.authentication;

      final credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );

      final userCredential = await _auth.signInWithCredential(credential);
      
      await _ensureUserDocument(userCredential.user!);
      
      return userCredential;
    } on FirebaseAuthException catch (e) {
      if (isAppleSignInSupported && _otherSignInCodes.contains(e.code)) {
        throw const AuthExceptionUseApple();
      }
      throw AuthException(_getAuthErrorMessage(e.code), code: e.code);
    } catch (e) {
      if (e is AuthException) rethrow;
      throw AuthExceptionNetworkError(e.toString());
    }
  }

  Future<void> signOut() async {
    await _auth.signOut();
    await _googleSignIn?.signOut();
  }

  bool get isAppleSignInSupported => _appleFlow != null;

  static AppleAuthProvider _appleProvider() =>
      AppleAuthProvider().addScope('email').addScope('name');

  /// Throws [AppleSignInCancelled] if the person cancels.
  ///
  /// In a browser, this leaves the page. [finishAppleRedirect] does the rest
  /// when the page comes back.
  Future<void> signInWithApple() async {
    if (_applePluginIsStuck) {
      throw const AuthException(
        'Close SushiScout and open it again. Then sign in with Apple.',
      );
    }
    await _guardApple(() async {
      switch (_appleFlow) {
        case null:
          throw const AuthException(
            'Sign in with Apple does not work on this device',
          );
        case AppleFlow.plugin:
          final result = await _auth.signInWithProvider(_appleProvider());
          await _ensureUserDocument(result.user!);
        case AppleFlow.redirect:
          await _auth
              .signInWithRedirect(_appleProvider())
              // The page is still here, so the person came back without an
              // answer. An installed web app can keep the page alive.
              .timeout(
                const Duration(seconds: 30),
                onTimeout: () => throw const AppleSignInCancelled(),
              );
        case AppleFlow.browser:
          await _signInWithAppleInBrowser();
      }
    });
  }

  Future<void> _signInWithAppleInBrowser() async {
    final answer = await _appleBrowser.signIn();
    // Not `AppleAuthProvider.credentialWithIDToken`: the Windows plugin does
    // not know its sign-in method, and sends an empty credential.
    final signIn = _auth.signInWithCredential(
      OAuthProvider('apple.com').credential(
        idToken: answer.idToken,
        rawNonce: answer.rawNonce,
      ),
    );
    final UserCredential result;
    try {
      result = await signIn.timeout(_answerLimit);
    } on TimeoutException {
      // A late answer still signs the person in, and Apple never sends the name
      // again. So store it then.
      unawaited(
        signIn
            .then((late) => _storeAppleProfile(late.user!, answer.name))
            .catchError((_) {}),
      );
      rethrow;
    }
    await _storeAppleProfile(result.user!, answer.name);
  }

  Future<void> _storeAppleProfile(User user, String? name) async {
    if (name != null && (user.displayName ?? '').isEmpty) {
      try {
        // The list of the team members shows this one.
        await user.updateDisplayName(name).timeout(_answerLimit);
      } catch (_) {
        // The person is signed in, and the profile below has the name.
      }
    }
    await _ensureUserDocument(user, name: name);
  }

  /// Ends the wait for the browser on Windows.
  void cancelAppleSignIn() => _appleBrowser.cancel();

  /// Call this at each start of the web app. Does nothing if the page does not
  /// come back from Apple.
  Future<void> finishAppleRedirect() async {
    if (_appleFlow != AppleFlow.redirect) return;
    try {
      await _guardApple(() async {
        final user = (await _auth.getRedirectResult()).user;
        if (user != null) await _ensureUserDocument(user);
      });
    } on AppleSignInCancelled {
      // The sign-in screen is open.
    }
  }

  static const _appleCancelCodes = {
    'canceled', // iOS and macOS
    'web-context-canceled', // Android
    'user-cancelled',
    'redirect-cancelled-by-user',
    'popup-closed-by-user',
  };

  static const _otherSignInCodes = {
    'account-exists-with-different-credential',
    'account-exists-with-different-credentials', // Windows
    'email-already-in-use',
  };

  /// Gives each failure a plain message. The error of Firebase can hold the
  /// token and the email address, so it goes no further than this.
  Future<void> _guardApple(Future<void> Function() signIn) async {
    try {
      await signIn();
    } on AuthException {
      rethrow;
    } on TimeoutException {
      throw const AuthExceptionNetworkError();
    } on FirebaseAuthException catch (e) {
      if (_appleCancelCodes.contains(e.code)) {
        throw const AppleSignInCancelled();
      }
      if (_otherSignInCodes.contains(e.code)) {
        throw const AuthExceptionOtherSignIn();
      }
      throw AuthException(_getAuthErrorMessage(e.code), code: e.code);
    } on FirebaseException catch (e) {
      // Firestore, for the profile.
      if (e.code == 'unavailable') throw const AuthExceptionNetworkError();
      throw const AuthException("Couldn't sign in with Apple. Try again.");
    } catch (_) {
      throw const AuthException("Couldn't sign in with Apple. Try again.");
    }
  }

  /// After a check without a credential from Apple, the plugin for iOS and macOS
  /// takes the next sign-in for the same check. With nobody signed in, it never
  /// answers.
  bool _applePluginIsStuck = false;

  /// What that plugin sends if Apple gave it no credential. The last two can also
  /// come from Firebase, after the credential. A restart too many is better than
  /// a sign-in that never ends.
  static const _noAppleCredentialCodes = {
    'canceled',
    'failed',
    'invalid-response',
    'not-handled',
    'unknown',
    'invalid-credential',
    'operation-not-allowed',
  };

  /// A person can type a password and a code in the window of Apple.
  static const _appleWindowLimit = Duration(minutes: 5);

  /// Whether this person gave SushiScout access to their Apple account. Always
  /// false while the switch is off.
  Future<bool> hasAppleAccess() async {
    if (!isAppleSignInSupported) return false;
    final user = _auth.currentUser;
    if (user == null) return false;
    // Not `providerData`: that list is empty on Windows. A new token, because the
    // person can use Apple or create a team on another device, and the old token
    // does not know that for up to an hour. `requireNoOwnedTeam` needs it too.
    Future<IdTokenResult> tokenOf({required bool isNew}) =>
        user.getIdTokenResult(isNew).timeout(
          _answerLimit,
          onTimeout: () => throw const AuthExceptionNetworkError(),
        );
    IdTokenResult token;
    try {
      token = await tokenOf(isNew: true);
    } on FirebaseAuthException catch (e) {
      if (!refusedSession.contains(e.code)) rethrow;
      // An earlier delete can have worked, with its answer lost. The server
      // accepts the old token, and gives that answer again.
      token = await tokenOf(isNew: false);
    }
    final identities =
        (_claimsOf(token)['firebase'] as Map?)?['identities'] as Map?;
    return identities != null && identities.containsKey('apple.com');
  }

  /// Takes back the access to the Apple account. Call this only if
  /// [hasAppleAccess], and before the account is deleted.
  ///
  /// Apple needs a new code for this, so the person signs in with Apple again.
  /// Throws [AppleRevokeFailed] if that does not work. The plugins for Windows
  /// and the web cannot do it.
  Future<void> revokeAppleAccess() async {
    final user = _auth.currentUser;
    if (user == null) return;
    if (_appleFlow != AppleFlow.plugin) throw const AppleRevokeFailed();

    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    final UserCredential result;
    try {
      result = await user
          .reauthenticateWithProvider(_appleProvider())
          .timeout(_appleWindowLimit);
      _applePluginIsStuck = false;
    } catch (e) {
      _applePluginIsStuck =
          !isAndroid &&
          (e is! FirebaseAuthException ||
              _noAppleCredentialCodes.contains(e.code));
      throw const AppleRevokeFailed();
    }
    final secret = isAndroid
        ? result.credential?.accessToken
        : result.additionalUserInfo?.authorizationCode;
    if (secret == null) throw const AppleRevokeFailed();
    try {
      await (isAndroid
              ? _auth.revokeAccessToken(secret)
              : _auth.revokeTokenWithAuthorizationCode(secret))
          .timeout(_answerLimit);
    } catch (_) {
      throw const AppleRevokeFailed();
    }
  }

  /// [name] is for a sign-in that gives Firebase no name.
  Future<void> _ensureUserDocument(User user, {String? name}) async {
    final userRef = _firestore.collection('users').doc(user.uid);
    final doc = await userRef.get();

    final email = user.email ?? '';
    final known = user.displayName ?? '';
    final displayName = known.isEmpty ? name ?? user.displayName : known;

    if (!doc.exists) {
      try {
        await userRef.set({
          'email': email,
          'displayName': displayName,
          'teamMemberships': {},
          'createdAt': Timestamp.fromDate(DateTime.now()),
          'lastLoginAt': Timestamp.fromDate(DateTime.now()),
        });
      } on FirebaseException catch (e) {
        // An account deletion stopped after it deleted the profile, and the
        // rules refuse a new one for 70 minutes. Without a profile, the app
        // opens the team screen, where the person can delete the account again.
        if (e.code != 'permission-denied') rethrow;
      }
    } else {
      // A join can make a profile with only the teams in it, if the answer to the
      // sign-in came too late.
      bool lacks(String field) => (doc.data()?[field] ?? '') == '';
      await userRef.update({
        if (email.isNotEmpty && lacks('email')) 'email': email,
        if ((displayName ?? '').isNotEmpty && lacks('displayName'))
          'displayName': displayName,
        'lastLoginAt': Timestamp.fromDate(DateTime.now()),
        // Version 1.2.0 and older stored this link, and nothing showed it.
        'photoURL': FieldValue.delete(),
      });
    }
  }

  /// Force-refreshes the ID token and returns its custom claims. Used after
  /// a team create/join so the new `teams` claim takes effect immediately.
  ///
  /// A new connection makes other reads fail at that moment. Without
  /// [reconnect], Firestore on Windows keeps the old one. That is enough if the
  /// person only lost a team.
  Future<Map<String, dynamic>> forceRefreshClaims({
    bool reconnect = true,
  }) async {
    final user = _auth.currentUser;
    if (user == null) return const {};
    return _claimsOf(await _newToken(user, reconnect: reconnect));
  }

  /// The Windows plugin gives the token only, so this reads the claims from it.
  /// The server checks the token, so the app does not have to.
  static Map<String, dynamic> _claimsOf(IdTokenResult result) {
    final claims = result.claims;
    if (claims != null) return claims;
    final parts = result.token?.split('.') ?? const [];
    if (parts.length != 3) return const {};
    final payload = base64Url.decode(base64Url.normalize(parts[1]));
    return jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
  }

  /// Refreshes the ID token if its `teams` claim does not match
  /// [memberships], which come from the server.
  ///
  /// An admin can promote or remove this person from another device. The token
  /// on this device keeps the old role for up to an hour, so without this a new
  /// admin sees the admin tools and the server refuses each one.
  Future<void> refreshStaleClaims(Map<String, String> memberships) async {
    final user = _auth.currentUser;
    if (user == null) return;
    final claims = _claimsOf(await user.getIdTokenResult());
    final teams = Map<String, dynamic>.from((claims['teams'] as Map?) ?? {});
    if (!mapEquals<String, dynamic>(teams, memberships)) {
      await _newToken(user);
    }
  }

  /// On Windows, Firestore keeps its open connection with the old token, and
  /// the server then refuses a new team. The other platforms connect again by
  /// themselves.
  Future<IdTokenResult> _newToken(User user, {bool reconnect = true}) async {
    final result = await user.getIdTokenResult(true);
    if (reconnect &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.windows) {
      try {
        await _firestore.disableNetwork();
      } finally {
        await _firestore.enableNetwork();
      }
    }
    return result;
  }

  Future<UserProfile?> getUserProfile(
    String uid, {
    bool fromServer = false,
  }) async {
    final doc = await _firestore
        .collection('users')
        .doc(uid)
        .get(
          GetOptions(
            source: fromServer ? Source.server : Source.serverAndCache,
          ),
        );
    if (doc.exists) {
      return UserProfile.fromFirestore(doc);
    }
    return null;
  }

  String _getAuthErrorMessage(String code) {
    switch (code) {
      case 'user-disabled':
        return 'This account has been disabled';
      case 'operation-not-allowed':
        return 'Operation not allowed';
      case 'network-request-failed':
        return 'Network error. Please check your connection';
      default:
        return 'Authentication failed';
    }
  }

  Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    if (!_isValidEmail(email)) {
      throw const AuthExceptionInvalidEmail();
    }

    // No strength rule here: the account exists already, and Firebase's own
    // reset page accepts simpler passwords than a rule in the app would.
    if (password.isEmpty) {
      throw const AuthException('Please enter your password');
    }

    try {
      final credential = await _auth
          .signInWithEmailAndPassword(email: email, password: password)
          .timeout(_answerLimit);

      await _ensureUserDocument(credential.user!);

      return credential;
    } on FirebaseAuthException catch (e) {
      // The Windows plugin does not know Firebase's answer to a wrong email or
      // password, and sends this code instead. A missing network has its own.
      if (e.code == 'unknown-error') throw const AuthExceptionWrongPassword();
      throw _mapFirebaseAuthException(e);
    } catch (e) {
      if (e is AuthException) rethrow;
      throw AuthExceptionNetworkError(e.toString());
    }
  }

  /// Catches typing mistakes only. Firebase decides if an address is real, so
  /// this must not reject a valid one, such as `scout+frc@gmail.com`.
  static bool _isValidEmail(String email) {
    return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email);
  }

  AuthException _mapFirebaseAuthException(FirebaseAuthException e) {
    switch (e.code) {
      // One message for all three, so it does not say which emails have an
      // account.
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return const AuthExceptionWrongPassword();
      case 'too-many-requests':
        return const AuthExceptionTooManyAttempts();
      case 'invalid-email':
        return const AuthExceptionInvalidEmail();
      default:
        return AuthException(_getAuthErrorMessage(e.code), code: e.code);
    }
  }

  /// Sends a reset link. Returns normally when no account has this email: an
  /// error would tell a stranger which emails have one.
  Future<void> sendPasswordResetEmail(String email) async {
    if (!_isValidEmail(email)) {
      throw const AuthExceptionInvalidEmail();
    }

    try {
      await _auth.sendPasswordResetEmail(email: email).timeout(_answerLimit);
    } on FirebaseAuthException catch (e) {
      if (e.code == 'user-not-found') return;
      throw _mapFirebaseAuthException(e);
    } catch (_) {
      throw const AuthExceptionNetworkError(
        'Please check your connection and try again',
      );
    }
  }
}
