import 'dart:convert';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/data/models/match_report.dart';
import 'package:frontend/data/models/vision_results.dart';
import 'package:frontend/data/repositories/providers.dart';
import 'package:frontend/data/repositories/vision_results_repository.dart';
import 'package:frontend/presentation/screens/match_details.dart';
import 'package:frontend/presentation/theme/app_theme.dart';
import 'package:frontend/presentation/theme/team_brand.dart';

const _brand = TeamBrands.fallback;

final _stored = jsonEncode({
  'format': 1,
  'eventKey': '2026cur',
  'source': 'Test tracker',
  'minTrackedS': 30,
  'metrics': [
    {
      'key': 'points',
      'label': 'Fuel points',
      'scoutKeys': ['auto_fuel', 'teleop_fuel'],
    },
    {
      'key': 'speed',
      'label': 'Average speed',
      'unit': 'm/s',
      'scoutKeys': ['drivetrain_speed'],
    },
    {'key': 'cycles', 'label': 'Cycles'},
  ],
  'matches': {
    '2026cur_qm8': {
      '9991': {
        'alliance': 'red',
        'tracked_s': 111.2,
        'points': 107.4,
        'speed': 1.59,
        'cycles': 0,
      },
      '9992': {'alliance': 'blue', 'tracked_s': 1.5, 'points': 7.1},
      '9994': {'alliance': 'blue', 'cycles': 5},
    },
    '2026cur_sf8m1': {
      '9993': {'alliance': 'red', 'tracked_s': 100, 'cycles': 7},
    },
  },
});

MatchReport _report({
  int match = 8,
  int team = 9991,
  String alliance = 'Red',
  String eventCode = '2026cur',
  String program = 'FRC',
  Map<String, dynamic> gameData = const {
    'auto_fuel': 20,
    'teleop_fuel': 75,
    'drivetrain_speed': 4,
  },
}) => MatchReport(
  id: 'r',
  matchId: 'm',
  matchNumber: match,
  teamNumber: team,
  alliance: alliance,
  scouterName: 'scout',
  gameData: gameData,
  createdAt: DateTime(2026, 5, 1),
  eventId: 'teamA_$eventCode',
  teamId: 'teamA',
  programType: program,
);

Future<void> _show(
  WidgetTester tester,
  MatchReport report, {
  String? stored,
}) async {
  tester.view.physicalSize = const Size(800, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final firestore = FakeFirebaseFirestore();
  await firestore.doc('vision_results/2026cur').set({
    'json': stored ?? _stored,
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        visionResultsProvider.overrideWith(
          (ref, eventKey) => watchVisionResults(firestore, eventKey),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light(_brand),
        home: BrandScope(
          brand: _brand,
          child: MatchDetailsScreen(match: report),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

/// The scout value and the tracker value in the row of [label].
(String, String) _row(WidgetTester tester, String label) {
  final table = tester.widget<Table>(find.byType(Table));
  final rows = [
    for (final row in table.children)
      [
        for (final cell in row.children)
          if (cell is Padding) (cell.child! as Text).data!,
      ],
  ];
  final row = rows.singleWhere((row) => row.first == label);
  return (row[1], row[2]);
}

const _title = 'video tracking';

void main() {
  testWidgets('shows the tracker next to the scout report', (tester) async {
    await _show(tester, _report());
    expect(find.text(_title), findsOneWidget);
    expect(_row(tester, 'Fuel points'), ('95', '107.4'));
    expect(_row(tester, 'Average speed'), ('4 of 5', '1.59 m/s'));
    expect(_row(tester, 'Cycles'), ('–', '0'));
    expect(find.textContaining('Tracked for 111.2 s'), findsOneWidget);
    expect(find.text('Source: Test tracker'), findsOneWidget);
    expect(find.byIcon(Icons.warning_rounded), findsNothing);
  });

  testWidgets('a missing value and a rating of 0 are not zeros', (
    tester,
  ) async {
    await _show(
      tester,
      _report(team: 9992, alliance: 'Blue', gameData: {'drivetrain_speed': 0}),
    );
    expect(_row(tester, 'Fuel points'), ('–', '7.1'));
    expect(_row(tester, 'Average speed'), ('–', '–'));
  });

  testWidgets('warns if the cameras almost never saw the robot', (
    tester,
  ) async {
    await _show(tester, _report(team: 9992, alliance: 'Blue'));
    expect(find.textContaining('almost never saw'), findsOneWidget);
  });

  testWidgets('does not warn if the tracked time is not known', (tester) async {
    await _show(tester, _report(team: 9994, alliance: 'Blue'));
    expect(_row(tester, 'Cycles'), ('–', '5'));
    expect(find.byIcon(Icons.warning_rounded), findsNothing);
    expect(find.textContaining('tracked time is not known'), findsOneWidget);
    expect(find.textContaining('Tracked for'), findsNothing);
  });

  testWidgets('warns if the alliances differ', (tester) async {
    await _show(tester, _report(alliance: 'Blue'));
    expect(find.textContaining('this robot on red'), findsOneWidget);
  });

  testWidgets('names the robots of the match if the team is not one', (
    tester,
  ) async {
    await _show(tester, _report(team: 7461));
    expect(find.textContaining('9991, 9992'), findsOneWidget);
    expect(find.byType(Table), findsNothing);
  });

  testWidgets('does not use a playoff match with the same number', (
    tester,
  ) async {
    await _show(tester, _report(match: 1, team: 9993));
    expect(find.textContaining('No tracking'), findsOneWidget);
  });

  testWidgets('finds the event if the scout typed capitals', (tester) async {
    await _show(tester, _report(eventCode: '2026CUR'));
    expect(find.byType(Table), findsOneWidget);
  });

  testWidgets('shows nothing without results for the event', (tester) async {
    for (final report in [
      _report(eventCode: '2026wabe'),
      _report(program: 'FTC'),
      _report(eventCode: ''),
      _report(eventCode: 'a/b'),
    ]) {
      await _show(tester, report);
      expect(find.text(_title), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('results that the app cannot read do not disturb the report', (
    tester,
  ) async {
    for (final stored in ['{"format": 2}', 'not json']) {
      await _show(tester, _report(), stored: stored);
      expect(find.text(_title), findsNothing);
      expect(find.text('scouted by scout'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  test('an unknown format is refused', () {
    expect(() => VisionResults.parse('{"format": 2}'), throwsFormatException);
  });
}
