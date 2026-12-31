"""Tests for scripts/parallax.py. The numbers here are not from Parallax."""

import copy
import importlib.util
import io
import json
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

from services import games

_SCRIPT = Path(__file__).parents[2] / 'scripts' / 'parallax.py'
_spec = importlib.util.spec_from_file_location('parallax_script', _SCRIPT)
script = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(script)


def showcase():
    """The shape of the website's download, with ?sections=summary."""
    def row(match, alliance, **values):
        return {'match_key': f'2026cur_{match}', 'alliance': alliance, 'station': 1,
                'tracked_s': 100.5, 'avg_speed_mps': 1.2, 'cycles': 4, 'opp_side_s': 0.0,
                'points': 55.5, 'shots': 60, 'def_s': 3.0, **values}
    return {
        'schema': 'parallax.showcase.event_export', 'version': 1, 'event_key': '2026cur',
        'sections': ['summary'],
        'event': {'year': 2026, 'generated_at': '2026-12-22T21:30:32+00:00', 'matches': [
            {'match_key': '2026cur_qm1', 'red': [9991, None, None], 'blue': [9992, None, None]},
            {'match_key': '2026cur_sf4m1', 'red': [None] * 3, 'blue': [9991, None, None]}]},
        'teams': [
            {'team_number': 9991, 'matches': [row('qm1', 'red'), row('sf4m1', 'blue')]},
            {'team_number': 9992, 'matches': [row('qm1', 'blue', tracked_s=1.5, avg_speed_mps=None)]},
        ]}


def scouting_export():
    """The shape of docs/scouting-export in the Parallax repository."""
    def envelope(metric, version, **values):
        return {'schema_version': 1, 'metric': metric, 'metric_version': version, 'teams': {
            '9991': {'matches': [{'match_key': '2026cur_qm1', 'alliance': 'red', **values}]}}}
    return {
        'schema': 'frc-vision-scorer.scouting-export', 'schema_version': 3,
        'event_key': '2026cur', 'year': 2026, 'generated_at': '2026-11-20T23:04:11+00:00',
        'matches': [{'match_key': '2026cur_qm1',
                     'alliances': {'red': [9991, None, None], 'blue': [9992, None, None]}}],
        'envelopes': [
            envelope('auto_paths', 2),
            envelope('defense', 1, opp_side_s=2.3),
            envelope('movement', 2, tracked_s=108.2, avg_speed_mps=1.4),
            envelope('cycles', 1, cycles_auto=2, cycles_teleop=3),
        ]}


class TestConvert(unittest.TestCase):

    def refuses(self, data, words, event='2026cur'):
        with self.assertRaisesRegex(script.ImportProblem, words):
            script.convert(data, event)

    def test_the_download_of_the_website(self):
        results = script.convert(showcase(), '2026cur')
        self.assertEqual(set(results['matches']), {'2026cur_qm1', '2026cur_sf4m1'})
        self.assertEqual(results['matches']['2026cur_qm1']['9991'], {
            'alliance': 'red', 'tracked_s': 100.5, 'avg_speed_mps': 1.2, 'cycles': 4,
            'opp_side_s': 0.0, 'points': 55.5, 'shots': 60, 'def_s': 3.0})

    def test_a_team_that_the_website_left_out_is_still_in_the_match(self):
        data = showcase()
        del data['teams'][1]
        robots = script.convert(data, '2026cur')['matches']['2026cur_qm1']
        self.assertEqual(robots['9992'], {'alliance': 'blue'})

    def test_a_lineup_without_a_metric_is_no_result(self):
        self.refuses({**scouting_export(), 'envelopes': []}, 'no match results')

    def test_a_missing_value_does_not_become_zero(self):
        robot = script.convert(showcase(), '2026cur')['matches']['2026cur_qm1']['9992']
        self.assertNotIn('avg_speed_mps', robot)

    def test_the_scouting_export(self):
        results = script.convert(scouting_export(), '2026cur')
        self.assertEqual(results['matches'], {'2026cur_qm1': {
            '9991': {'alliance': 'red', 'tracked_s': 108.2, 'avg_speed_mps': 1.4, 'cycles': 5,
                     'opp_side_s': 2.3},
            '9992': {'alliance': 'blue'}}})
        self.assertEqual([m['key'] for m in results['metrics']],
                         ['cycles', 'avg_speed_mps', 'opp_side_s'])

    def test_a_metric_of_a_new_version_is_skipped(self):
        data = scouting_export()
        data['envelopes'][1]['metric_version'] = 9
        with redirect_stderr(io.StringIO()) as said:
            robot = script.convert(data, '2026cur')['matches']['2026cur_qm1']['9991']
        self.assertNotIn('opp_side_s', robot)
        self.assertIn('defense', said.getvalue())

    def test_it_refuses_what_it_does_not_know(self):
        for data in (showcase(), scouting_export()):
            for change, words in (
                    ({'schema': 'other'}, 'unknown schema'),
                    ({'version': 2, 'schema_version': 4}, 'version is'),
                    ({'event_key': '2026cascmp'}, 'for event')):
                with self.subTest(schema=data['schema'], change=change):
                    self.refuses({**data, **change}, words)
        self.refuses([], 'no JSON object')
        self.refuses({**showcase(), 'teams': []}, 'no match results')
        self.refuses({**showcase(), 'teams': [{'team_number': 1}]}, 'expected shape')

    def test_it_refuses_a_match_of_another_event(self):
        data = copy.deepcopy(showcase())
        data['teams'][0]['matches'][0]['match_key'] = '2026cascmp_qm1'
        self.refuses(data, 'not a match of')

    def test_it_refuses_another_season(self):
        self.refuses({**showcase(), 'event': {**showcase()['event'], 'year': 2025}}, '2025 game')

    def test_the_scout_fields_exist(self):
        fields = {f['key'] for f in games.load_files().games['frc-2026'].fields}
        used = {key for metric in script.METRICS[2026] for key in metric.get('scoutKeys', [])}
        self.assertLessEqual(used, fields)


class TestCommands(unittest.TestCase):

    def run_script(self, *args, data=None):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'data.json'
            path.write_text(json.dumps(data or showcase()), encoding='utf-8')
            with redirect_stdout(io.StringIO()) as said:
                script.main([args[0], '2026cur', *args[1:],
                             *(['--file', str(path)] if args[0] != 'remove' else [])])
        return said.getvalue()

    def test_check_sends_nothing(self):
        with patch.object(script.store, 'request') as request:
            self.assertIn('2 matches (1 qualification), 2 teams', self.run_script('check'))
        request.assert_not_called()

    def test_an_unknown_tracked_time_does_not_count_as_little_tracking(self):
        data = scouting_export()
        data['envelopes'] = [e for e in data['envelopes'] if e['metric'] != 'movement']
        self.assertIn('0 robot results have less than 30 s of tracking, and 2 do not give the time',
                      self.run_script('check', data=data))

    def test_publish_writes_only_its_own_document(self):
        text = script.to_json(script.convert(showcase(), '2026cur'))
        with patch.object(script.store, 'request',
                          return_value={'fields': {'json': {'stringValue': text}}}) as request:
            self.run_script('publish', '--yes')
        self.assertEqual({call.kwargs['path'] for call in request.call_args_list},
                         {'vision_results/2026cur'})
        self.assertEqual(request.call_args_list[0].args[2],
                         {'fields': {'json': {'stringValue': text}}})

    def test_no_answer_changes_nothing(self):
        for command in ('publish', 'remove'):
            with (self.subTest(command), patch('builtins.input', return_value='no'),
                  patch.object(script.store, 'request') as request):
                with self.assertRaises(SystemExit):
                    self.run_script(command)
                request.assert_not_called()

    def test_the_event_must_be_a_blue_alliance_key(self):
        for event in ('../config', '2026CUR', '2026cur/x', 'cur'):
            with self.subTest(event), redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit):
                    script.main(['remove', event, '--yes'])
