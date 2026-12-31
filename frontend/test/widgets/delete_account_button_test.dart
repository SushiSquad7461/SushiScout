import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/auth/auth_exceptions.dart';
import 'package:frontend/core/auth/auth_state.dart';
import 'package:frontend/data/local/preferences.dart';
import 'package:frontend/data/repositories/rejected_writes.dart';
import 'package:frontend/presentation/providers/auth_provider.dart';
import 'package:frontend/presentation/widgets/delete_account_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuth extends AuthNotifier {
  _FakeAuth({this.teamId});

  final String? teamId;
  String? nameAtDelete;
  int calls = 0;
  bool appleFails = false;
  bool? keptAppleAccess;
  Future<void> Function() answer = () async {};

  @override
  AuthState build() => AuthState(
    status: teamId == null
        ? AuthStatus.needsTeamSelection
        : AuthStatus.authenticated,
    userId: 'alice',
    currentTeamId: teamId,
  );

  @override
  Future<void> deleteAccount({bool keepAppleAccess = false}) async {
    calls++;
    keptAppleAccess = keepAppleAccess;
    if (appleFails && !keepAppleAccess) throw const AppleRevokeFailed();
    nameAtDelete = ref.read(settingsProvider)[PrefKeys.scouterName];
    await answer();
    state = const AuthState(status: AuthStatus.unauthenticated);
  }
}

void main() {
  final button = find.byType(TextButton).first;
  final field = find.widgetWithText(TextField, 'type delete');
  final confirm = find.widgetWithText(FilledButton, 'delete forever');
  late _FakeAuth auth;
  late ProviderContainer container;

  /// Opens the button on a page above "home", as the settings are.
  Future<void> open(
    WidgetTester tester, {
    String name = '',
    String? teamId = 'teamA',
  }) async {
    SharedPreferences.setMockInitialValues({PrefKeys.scouterName: name});
    final prefs = await SharedPreferences.getInstance();
    auth = _FakeAuth(teamId: teamId);
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => auth),
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: Text('home'))),
      ),
    );
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: DeleteAccountButton()),
            ),
          ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openDialog(WidgetTester tester) async {
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> confirmDelete(WidgetTester tester) async {
    await openDialog(tester);
    await tester.enterText(field, 'Delete '); // a phone keyboard types this
    await tester.pump();
    await tester.tap(confirm);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('says what is deleted and what stays', (tester) async {
    await open(tester);
    await openDialog(tester);
    expect(
      find.textContaining('your name, and your email address'),
      findsOneWidget,
    );
    expect(find.textContaining('transfer or delete it first'), findsOneWidget);
    expect(find.textContaining('without your name'), findsOneWidget);
    expect(find.textContaining('You cannot undo it'), findsOneWidget);
    expect(find.textContaining('stay with your teams'), findsOneWidget);
    expect(find.textContaining('not saved'), findsNothing);
  });

  // Also a team that removed the person.
  testWidgets('says that the name goes from old teams too', (tester) async {
    await open(tester, name: 'Dana', teamId: null);
    await openDialog(tester);
    expect(find.textContaining('teams that you were in'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'my name'));
    await tester.pumpAndSettle();
    expect(find.textContaining('teams that you were in'), findsOneWidget);
    expect(find.textContaining('your name stays'), findsNothing);
  });

  // A team can share a tablet, and the name can be of another scout.
  testWidgets('shows the name of the device that it takes off', (tester) async {
    await open(tester, name: ' Dana ');
    await openDialog(tester);
    expect(find.textContaining('also removes the name "Dana"'), findsOneWidget);
  });

  // The settings need a team, so a person without one cannot correct the name.
  for (final (answer, sent) in [('not my name', ''), ('my name', 'Dana')]) {
    testWidgets('without a team, asks whose name it is: $answer', (
      tester,
    ) async {
      await open(tester, name: 'Dana', teamId: null);
      await openDialog(tester);
      expect(field, findsNothing);
      await tester.tap(find.widgetWithText(TextButton, answer));
      await tester.pumpAndSettle();
      expect(find.textContaining('in the settings first'), findsNothing);
      expect(
        find.textContaining('also removes the name "Dana"'),
        sent.isEmpty ? findsNothing : findsOneWidget,
      );
      expect(container.read(settingsProvider)[PrefKeys.scouterName], 'Dana');

      await tester.enterText(field, 'delete');
      await tester.pump();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(auth.nameAtDelete, sent);
    });
  }

  testWidgets('a cancel of the name question changes nothing', (tester) async {
    await open(tester, name: 'Dana', teamId: null);
    await openDialog(tester);
    await tester.tap(find.widgetWithText(TextButton, 'cancel'));
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(auth.calls, 0);
    expect(container.read(settingsProvider)[PrefKeys.scouterName], 'Dana');
  });

  testWidgets('says nothing about a name that is not there', (tester) async {
    await open(tester, name: ' ');
    await openDialog(tester);
    expect(find.textContaining('also removes the name'), findsNothing);
  });

  testWidgets('does nothing until the word is typed', (tester) async {
    await open(tester);
    await openDialog(tester);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(field, 'delet');
    await tester.pump();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

    await tester.tap(find.widgetWithText(TextButton, 'cancel'));
    await tester.pumpAndSettle();
    expect(auth.calls, 0);
  });

  testWidgets('warns about reports that were not saved', (tester) async {
    await open(tester);
    container
        .read(rejectedWritesProvider.notifier)
        .add(
          RejectedWrite(
            matchId: 'm1',
            kind: MatchWriteKind.create,
            message: 'x',
            retry: () {},
          ),
        );
    await openDialog(tester);
    expect(find.textContaining('1 report was not saved'), findsOneWidget);
  });

  testWidgets('covers the app, then goes to the first screen', (tester) async {
    await open(tester);
    final answer = Completer<void>();
    auth.answer = () => answer.future;
    await confirmDelete(tester);
    expect(find.textContaining('take a moment'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('take a moment'), findsOneWidget);

    answer.complete();
    await tester.pumpAndSettle();
    expect(auth.calls, 1);
    expect(find.text('home'), findsOneWidget);
    expect(find.byType(DeleteAccountButton), findsNothing);
  });

  testWidgets('a refusal shows why, and can be tried again', (tester) async {
    await open(tester);
    auth.answer = () async => throw const AuthException('You own team 254.');
    await confirmDelete(tester);
    await tester.pumpAndSettle();

    expect(find.text('You own team 254.'), findsOneWidget);
    expect(find.textContaining('take a moment'), findsNothing);
    expect(tester.widget<TextButton>(button).onPressed, isNotNull);

    auth.answer = () async {};
    await confirmDelete(tester);
    await tester.pumpAndSettle();
    expect(auth.calls, 2);
    expect(find.text('home'), findsOneWidget);
  });

  // Apple can be unreachable, and a person can lose their Apple account.
  group('if the access to Apple stays', () {
    Future<void> failWithApple(WidgetTester tester) async {
      await open(tester);
      auth.appleFails = true;
      await confirmDelete(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('account.apple.com'), findsOneWidget);
      expect(find.textContaining('take a moment'), findsNothing);
    }

    testWidgets('the person can delete the account anyway', (tester) async {
      await failWithApple(tester);
      expect(auth.keptAppleAccess, isFalse);
      await tester.tap(find.widgetWithText(TextButton, 'delete anyway'));
      await tester.pumpAndSettle();
      expect(auth.calls, 2);
      expect(auth.keptAppleAccess, isTrue);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('a cancel keeps the account', (tester) async {
      await failWithApple(tester);
      await tester.tap(find.widgetWithText(TextButton, 'cancel'));
      await tester.pumpAndSettle();
      expect(auth.calls, 1);
      expect(find.byType(DeleteAccountButton), findsOneWidget);
      expect(find.textContaining('Apple'), findsNothing);
      expect(tester.widget<TextButton>(button).onPressed, isNotNull);
    });

    testWidgets('a refusal after that shows why', (tester) async {
      await failWithApple(tester);
      auth.answer = () async => throw const AuthException('You own team 254.');
      await tester.tap(find.widgetWithText(TextButton, 'delete anyway'));
      await tester.pumpAndSettle();
      expect(find.text('You own team 254.'), findsOneWidget);
    });
  });
}
