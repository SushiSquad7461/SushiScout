#!/usr/bin/env python3
"""Import the match results of Parallax, to compare them with scout reports.

    python scripts/parallax.py check 2026cur          download the results and show a summary
    python scripts/parallax.py publish 2026cur        send them to every app
    python scripts/parallax.py remove 2026cur         take them away again

Parallax is the video tracker of FRC Team 2102. It publishes its results at
https://parallax.team2102.org/events. This script reads that data only. It holds no
Parallax code, because that code has the AGPL-3.0 license.

`--file` reads a file and downloads nothing. It accepts both formats of Parallax:
  - the download of the website (`parallax.showcase.event_export`)
  - the scouting export (`frc-vision-scorer.scouting-export`)

The results go to `vision_results/{event key}`. They never go into a scout report.
`publish` and `remove` need the Google Cloud CLI, as scripts/games.py does."""

import argparse
import json
import math
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import games as store  # noqa: E402  (scripts/games.py: the Firestore calls)

DOWNLOAD = 'https://parallax.team2102.org/download/events/{}.json?sections=summary'
FORMAT = 1
MAX_BYTES = 900_000  # Firestore refuses a document of more than 1 MiB.

# Parallax counts a match only with this many seconds of tracking.
MIN_TRACKED_S = 30

# What the app shows, in this order. The app knows no game, so `scoutKeys` tells it
# which fields of functions/games/frc-2026.json to put next to a value. It adds the
# values of two or more keys.
METRICS = {
    2026: [
        {'key': 'points', 'label': 'Fuel points (estimate)', 'scoutKeys': ['auto_fuel', 'teleop_fuel']},
        {'key': 'shots', 'label': 'Shots seen'},
        {'key': 'cycles', 'label': 'Cycles'},
        {'key': 'avg_speed_mps', 'label': 'Average speed', 'unit': 'm/s', 'scoutKeys': ['drivetrain_speed']},
        {'key': 'def_s', 'label': 'Time on defense', 'unit': 's', 'scoutKeys': ['defense_rating']},
        {'key': 'opp_side_s', 'label': 'Time on opponent side', 'unit': 's'},
    ],
}


class ImportProblem(Exception):
    """The file is not one that this script can read."""


def number(value):
    """A finite number, or None. A missing value must not become 0."""
    ok = isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)
    return value if ok else None


def convert(data, event_key: str) -> dict:
    """The document for the app, from either format of Parallax."""
    if not isinstance(data, dict):
        raise ImportProblem('the file holds no JSON object')
    if data.get('event_key') != event_key:
        raise ImportProblem(f'the file is for event {data.get("event_key")!r}, not {event_key!r}')
    schema = data.get('schema')
    try:
        if schema == 'parallax.showcase.event_export':
            _version(data, 'version', {1})
            year, updated = data['event']['year'], data['event']['generated_at']
            rows = _showcase_rows(data)
        elif schema == 'frc-vision-scorer.scouting-export':
            _version(data, 'schema_version', {2, 3})  # 3 only added keys to 2
            year, updated = data['year'], data['generated_at']
            rows = _export_rows(data)
        else:
            raise ImportProblem(f'unknown schema {schema!r}')
        if year not in METRICS:
            raise ImportProblem(f'no metrics for the {year} game. Add them to METRICS.')
        matches = {}
        for team, row in rows:
            key, team = row['match_key'], int(team)
            if not re.fullmatch(re.escape(event_key) + r'_[a-z]+[0-9]+(m[0-9]+)?', key):
                raise ImportProblem(f'{key!r} is not a match of {event_key}')
            if row['alliance'] not in ('red', 'blue'):
                raise ImportProblem(f'{key}, team {team}: no alliance')
            values = {k: number(row.get(k)) for k in
                      ('tracked_s', *(m['key'] for m in METRICS[year]))}
            matches.setdefault(key, {}).setdefault(str(team), {'alliance': row['alliance']}).update(
                {k: v for k, v in values.items() if v is not None})
    except (KeyError, TypeError, ValueError, AttributeError) as e:
        raise ImportProblem(f'the file does not have the expected shape: {e!r}') from e
    seen = {key for teams in matches.values() for row in teams.values() for key in row}
    metrics = [m for m in METRICS[year] if m['key'] in seen]
    # A lineup alone is no result. It must not replace the results that apps have.
    if not metrics:
        raise ImportProblem('the file holds no match results')
    return {
        'format': FORMAT,
        'eventKey': event_key,
        'source': 'Parallax, FRC Team 2102',
        'updatedAt': str(updated),
        'minTrackedS': MIN_TRACKED_S,
        # The scouting export has no points and no shots.
        'metrics': metrics,
        'matches': matches,
    }


def _version(data, key: str, known: set):
    if data.get(key) not in known:
        raise ImportProblem(f'{key} is {data.get(key)!r}, and this script knows {sorted(known)}')


def _showcase_rows(data):
    # The website leaves out a team file that it cannot read. Without the lineup, the
    # app then says that the team was not in its matches.
    for match in data['event']['matches']:
        for alliance in ('red', 'blue'):
            for team in match[alliance]:
                if team is not None:
                    yield team, {'match_key': match['match_key'], 'alliance': alliance}
    for team in data['teams']:
        for row in team['matches']:
            yield team['team_number'], row


def _export_rows(data):
    """One row for each metric. `convert` merges the rows of one robot."""
    readers = {
        'movement': ({1, 2}, lambda r: {'tracked_s': r.get('tracked_s'),
                                        'avg_speed_mps': r.get('avg_speed_mps')}),
        # The website shows one cycle count. It fits auto and teleop together.
        'cycles': ({1}, lambda r: {'cycles': r['cycles_auto'] + r['cycles_teleop']}),
        'defense': ({1}, lambda r: {'opp_side_s': r.get('opp_side_s')}),
    }
    # Every robot of the lineup, so that one without a metric is still listed.
    for match in data['matches']:
        for alliance, teams in match['alliances'].items():
            for team in teams:
                if team is not None:
                    yield team, {'match_key': match['match_key'], 'alliance': alliance}
    for envelope in data['envelopes']:
        versions, read = readers.get(envelope['metric'], (set(), None))
        if read is None:
            continue
        if envelope['metric_version'] not in versions or envelope['schema_version'] != 1:
            print(f'Skipped {envelope["metric"]}: this script does not know its version.',
                  file=sys.stderr)
            continue
        for team, entry in envelope['teams'].items():
            for row in entry['matches']:
                yield team, {'match_key': row['match_key'], 'alliance': row['alliance'], **read(row)}


def load(args) -> dict:
    try:
        if args.file:
            text = Path(args.file).read_text(encoding='utf-8')
        else:
            call = urllib.request.Request(DOWNLOAD.format(args.event),
                                          headers={'User-Agent': 'scouting-import/1'})
            with urllib.request.urlopen(call, timeout=60) as response:
                text = response.read().decode('utf-8')
        results = convert(json.loads(text), args.event)
    except urllib.error.HTTPError as e:
        store.stop(f'the Parallax website said {e.code} for {args.event}.')
    except (OSError, ValueError, ImportProblem) as e:
        store.stop(f'could not read the results: {e}')
    if len(to_json(results).encode()) > MAX_BYTES:
        store.stop('the results are too large for one Firestore document.')
    return results


def to_json(results: dict) -> str:
    return json.dumps(results, separators=(',', ':'), sort_keys=True)


def describe(results: dict):
    rows = [row for teams in results['matches'].values() for row in teams.values()]
    teams = {team for lineup in results['matches'].values() for team in lineup}
    quals = sum('_qm' in key for key in results['matches'])
    tracked = [row['tracked_s'] for row in rows if 'tracked_s' in row]
    barely = sum(seconds < MIN_TRACKED_S for seconds in tracked)
    print(f'{results["eventKey"]}, from {results["source"]}, updated {results["updatedAt"]}\n'
          f'  {len(results["matches"])} matches ({quals} qualification), {len(teams)} teams, '
          f'{len(rows)} robot results\n'
          f'  {barely} robot results have less than {MIN_TRACKED_S} s of tracking, '
          f'and {len(rows) - len(tracked)} do not give the time\n'
          f'  metrics: {", ".join(m["label"] for m in results["metrics"])}\n'
          f'  size: {len(to_json(results).encode()) // 1000} kB')


def check(args):
    describe(load(args))


def publish(args):
    results = load(args)
    describe(results)
    confirm(args, f'Send this to every team in {store.project()}?', 'publish')
    path = f'vision_results/{args.event}'
    store.request('PATCH', '?updateMask.fieldPaths=json',
                  {'fields': {'json': {'stringValue': to_json(results)}}}, path=path)
    stored = store.request('GET', path=path) or {}
    if stored.get('fields', {}).get('json', {}).get('stringValue') != to_json(results):
        store.stop('the server did not store the results.')
    print(f'\nPublished to {path}.')


def remove(args):
    confirm(args, f'Delete vision_results/{args.event} in {store.project()}?', 'remove')
    store.request('DELETE', path=f'vision_results/{args.event}')
    print('\nRemoved. The scout reports did not change.')


def confirm(args, question: str, word: str):
    if not args.yes and input(f'\n{question} Type "{word}": ').strip() != word:
        store.stop('nothing changed.')


def event_key(text: str) -> str:
    if not re.fullmatch(r'20[0-9]{2}[a-z0-9]{1,16}', text):
        raise argparse.ArgumentTypeError('use the key of The Blue Alliance, such as 2026cur')
    return text


def main(argv=None):
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8')
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(required=True, metavar='command')
    for name, run in (('check', check), ('publish', publish), ('remove', remove)):
        command = commands.add_parser(name)
        command.add_argument('event', type=event_key)
        if run is not remove:
            command.add_argument('--file', help='read this file, and download nothing')
        if run is not check:
            command.add_argument('--yes', action='store_true', help='do not ask')
        command.set_defaults(run=run)
    args = parser.parse_args(argv)
    args.run(args)


if __name__ == '__main__':
    main()
