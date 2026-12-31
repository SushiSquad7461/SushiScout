import 'package:flutter/material.dart';

import '../../data/games/game.dart';
import '../../data/models/match_report.dart';
import '../../data/models/stored_values.dart';
import '../../data/models/vision_results.dart';
import '../theme/app_theme.dart';

/// The values of a scout report next to the values of a video tracker, for the same
/// event, match, and team.
class VisionComparison extends StatelessWidget {
  final VisionResults results;
  final MatchReport report;
  final GameDefinition game;

  const VisionComparison({
    super.key,
    required this.results,
    required this.report,
    required this.game,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final faint = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final robots = results.qualification(report.matchNumber);
    final robot = robots?[report.teamNumber];
    final trackedSeconds = robot?.trackedSeconds;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (robots == null)
          Text('No tracking for qualification ${report.matchNumber}.')
        else if (robot == null)
          // Often a wrong team number or a wrong match number in the report.
          Text(
            'Team ${report.teamNumber} is not in this match. The tracker lists '
            '${robots.keys.join(', ')}.',
          )
        else ...[
          if (robot.alliance != report.alliance.toLowerCase())
            _Warning('The tracker has this robot on ${robot.alliance}.'),
          if (trackedSeconds != null &&
              trackedSeconds < results.minTrackedSeconds)
            const _Warning(
              'The cameras almost never saw this robot. Do not trust these '
              'values.',
            ),
          _table(theme, robot),
          const SizedBox(height: AppTheme.spacingSm),
          Text(
            '${trackedSeconds == null ? 'The tracked time is not known.' : 'Tracked for ${_number(trackedSeconds)} s.'} '
            'The tracker loses robots and can mix them up.',
            style: faint,
          ),
        ],
        const SizedBox(height: AppTheme.spacingXs),
        Text('Source: ${results.source}', style: faint),
      ],
    );
  }

  Widget _table(ThemeData theme, VisionRobot robot) {
    final heading = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    Widget cell(String text, TextStyle? style, {bool label = false}) => Padding(
      padding: EdgeInsets.only(
        top: AppTheme.spacingXs,
        bottom: AppTheme.spacingXs,
        left: label ? 0 : AppTheme.spacingSm,
      ),
      child: Text(
        text,
        style: style,
        textAlign: label ? TextAlign.start : TextAlign.end,
      ),
    );

    return Table(
      columnWidths: const {
        0: FlexColumnWidth(2),
        1: FlexColumnWidth(),
        2: FlexColumnWidth(),
      },
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(
          children: [
            const SizedBox.shrink(),
            cell('scout', heading),
            cell('tracker', heading),
          ],
        ),
        for (final metric in results.metrics)
          TableRow(
            children: [
              cell(
                metric.label,
                theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                label: true,
              ),
              cell(_scoutValue(metric), theme.textTheme.bodyMedium),
              cell(switch (robot[metric.key]) {
                final value? => '${_number(value)} ${metric.unit}'.trim(),
                null => _none,
              }, theme.textTheme.bodyMedium),
            ],
          ),
      ],
    );
  }

  /// What the scout recorded for [metric]: a rating, or the sum of the counters.
  String _scoutValue(VisionMetric metric) {
    num? sum;
    for (final field in game.fields) {
      if (!metric.scoutKeys.contains(field.key)) continue;
      final value = asNum(report.gameData[field.key]);
      if (value == null) continue;
      if (field.type == FieldType.rating) {
        return value == 0 ? _none : '${_number(value)} of 5'; // 0 = not rated
      }
      sum = (sum ?? 0) + value;
    }
    return sum == null ? _none : _number(sum);
  }

  static const _none = '–';

  /// Two decimals for a small value, one for a large one, and no zeros at the end.
  static String _number(num value) =>
      '${num.parse(value.toStringAsFixed(value.abs() < 10 ? 2 : 1))}'
          .replaceFirst(RegExp(r'\.0$'), '');
}

class _Warning extends StatelessWidget {
  final String text;

  const _Warning(this.text);

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.spacingSm),
      child: Row(
        children: [
          Icon(Icons.warning_rounded, color: color),
          const SizedBox(width: AppTheme.spacingSm),
          Expanded(
            child: Text(text, style: TextStyle(color: color)),
          ),
        ],
      ),
    );
  }
}
