import 'dart:convert';

import 'stored_values.dart';

/// One value that a video tracker measured.
class VisionMetric {
  final String key;
  final String label;
  final String unit;

  /// The report fields to show next to it. They come from the data, because the
  /// app knows no game. Empty if scouts do not record it.
  final List<String> scoutKeys;

  const VisionMetric({
    required this.key,
    required this.label,
    this.unit = '',
    this.scoutKeys = const [],
  });
}

/// What the tracker measured for one robot in one match.
class VisionRobot {
  final String alliance; // 'red' or 'blue'
  final Map<String, Object?> _values;

  const VisionRobot._(this.alliance, this._values);

  /// Null if the tracker has no value. That is not the same as 0.
  num? operator [](String key) => asNum(_values[key]);

  /// Null if the data does not give it. Then the robot can still be well tracked.
  num? get trackedSeconds => this['tracked_s'];
}

/// The results of a video tracker for one event, as `scripts/parallax.py` stores
/// them in `vision_results/{event key}`. They are never part of a scout report.
class VisionResults {
  static const collection = 'vision_results';
  static const _format = 1;

  final String eventKey;
  final String source;

  /// With less tracking than this, the values say little about the robot.
  final num minTrackedSeconds;
  final List<VisionMetric> metrics;
  final Map<String, Map<int, VisionRobot>> _matches;

  const VisionResults._({
    required this.eventKey,
    required this.source,
    required this.minTrackedSeconds,
    required this.metrics,
    required Map<String, Map<int, VisionRobot>> matches,
  }) : _matches = matches;

  /// Throws if the text has another shape or another format.
  factory VisionResults.parse(String text) {
    final data = jsonDecode(text) as Map<String, dynamic>;
    if (data['format'] != _format) {
      throw const FormatException('Unknown format of the vision results');
    }
    return VisionResults._(
      eventKey: data['eventKey'] as String,
      source: data['source'] as String,
      minTrackedSeconds: data['minTrackedS'] as num,
      metrics: [
        for (final metric in (data['metrics'] as List).cast<Map>())
          VisionMetric(
            key: metric['key'] as String,
            label: metric['label'] as String,
            unit: asString(metric['unit']) ?? '',
            scoutKeys: [...(metric['scoutKeys'] as List? ?? const []).cast()],
          ),
      ],
      matches: {
        for (final MapEntry(key: match, value: robots)
            in (data['matches'] as Map<String, dynamic>).entries)
          match: {
            for (final MapEntry(key: team, value: robot)
                in (robots as Map<String, dynamic>).entries)
              int.parse(team): VisionRobot._(
                (robot as Map<String, dynamic>)['alliance'] as String,
                robot,
              ),
          },
      },
    );
  }

  /// The robots of a qualification match by team number. Null if the tracker has
  /// no result for the match. Scout reports have only qualification matches.
  Map<int, VisionRobot>? qualification(int matchNumber) =>
      _matches['${eventKey}_qm$matchNumber'];
}
