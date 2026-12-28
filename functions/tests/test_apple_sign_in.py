"""Tests for apple_sign_in_callback, the return address of Sign in with Apple on
Windows. It is public and has no sign-in, so these tests are its only gate."""

import unittest
from unittest.mock import patch
from urllib.parse import urlencode, urlsplit

from flask import Request
from werkzeug.test import EnvironBuilder

with patch('firebase_admin.initialize_app'):
    import main

RANDOM = 'aZ09-_' * 7 + 'x'  # 43 characters, as 32 random bytes in base64url
APPLE = 'https://appleid.apple.com'


def _call(state=None, *, method='POST', origin=APPLE, body=None, query='',
          content_type='application/x-www-form-urlencoded'):
    if body is None:
        body = urlencode({'state': state, 'code': 'secret-code', 'id_token': 'secret-token',
                          'user': '{"email":"scout@example.com"}'})
    headers = {} if origin is None else {'Origin': origin}
    environ = EnvironBuilder(method=method, data=body, headers=headers, query_string=query,
                             content_type=content_type).get_environ()
    return main.apple_sign_in_callback(Request(environ))


class TestAppleSignInCallback(unittest.TestCase):
    def assertRefused(self, response, status=400):
        self.assertEqual(response.status_code, status)
        self.assertNotIn('Location', response.headers)

    def test_sends_the_browser_back_to_the_app(self):
        response = _call(f'50123.{RANDOM}')
        # 307 makes the browser send the same form again. A 302 needs the token
        # in the address, and the browser keeps addresses in its history.
        self.assertEqual(response.status_code, 307)
        self.assertEqual(response.headers['Location'], 'http://127.0.0.1:50123/')
        self.assertEqual(response.headers['Cache-Control'], 'no-store')

    def test_the_answer_holds_nothing_from_the_request(self):
        response = _call(f'50123.{RANDOM}')
        answer = f'{response.headers}{response.get_data(as_text=True)}'
        for private in ('secret-code', 'secret-token', 'scout@example.com', RANDOM):
            self.assertNotIn(private, answer)

    def test_a_cancelled_sign_in_goes_back_too(self):
        body = urlencode({'state': f'50123.{RANDOM}', 'error': 'user_cancelled_authorize'})
        self.assertEqual(_call(body=body).headers['Location'], 'http://127.0.0.1:50123/')

    def test_only_a_port_of_this_computer_can_be_the_target(self):
        for port in ('1024', '49152', '65535'):
            with self.subTest(port=port):
                target = urlsplit(_call(f'{port}.{RANDOM}').headers['Location'])
                self.assertEqual((target.scheme, target.netloc, target.path, target.query),
                                 ('http', f'127.0.0.1:{port}', '/', ''))

    def test_any_other_state_is_refused(self):
        for state in (
                '', RANDOM, '50123', '50123.', f'.{RANDOM}',
                f'80.{RANDOM}', f'1023.{RANDOM}', f'65536.{RANDOM}', f'99999.{RANDOM}',
                f'050123.{RANDOM}', f'0443.{RANDOM}', f'-5012.{RANDOM}', f'+5012.{RANDOM}',
                f'５０１２３.{RANDOM}',  # full-width digits
                f'50123.{RANDOM}\n', f'\n50123.{RANDOM}', f'50123.{RANDOM}\r\nX-Evil: 1',
                f'50123.{RANDOM[:-1]}', f'50123.{RANDOM}x', f'50123.{RANDOM[:-1]}/',
                f'50123@evil.example.{RANDOM}', f'evil.example:50123.{RANDOM}',
                f'50123.evil.example/{RANDOM}', f'50123 .{RANDOM}'):
            with self.subTest(state=state):
                self.assertRefused(_call(state))

    def test_two_states_are_refused(self):
        good = f'50123.{RANDOM}'
        self.assertRefused(_call(body=urlencode([('state', good), ('state', good)])))

    def test_the_state_must_be_in_the_form(self):
        good = f'50123.{RANDOM}'
        self.assertRefused(_call(body='', query=urlencode({'state': good})))
        self.assertRefused(_call(body='{"state": "' + good + '"}', content_type='application/json'))

    def test_only_a_post_is_accepted(self):
        for method in ('GET', 'HEAD', 'PUT', 'DELETE', 'OPTIONS'):
            with self.subTest(method=method):
                self.assertRefused(_call(f'50123.{RANDOM}', method=method), 405)

    def test_only_a_page_of_apple_is_accepted(self):
        good = f'50123.{RANDOM}'
        # A browser sends "null", or nothing, if the page hides its address.
        for origin in (APPLE, 'https://account.apple.com', 'null', None):
            with self.subTest(origin=origin):
                self.assertEqual(_call(good, origin=origin).status_code, 307)
        for origin in ('https://evil.example', 'http://appleid.apple.com',
                       'https://appleid.apple.com.evil.example', 'https://evilapple.com',
                       'https://evil.example/.apple.com', 'https://appleid.apple.com:8443', ''):
            with self.subTest(origin=origin):
                self.assertRefused(_call(good, origin=origin), 403)

    def test_it_stores_and_logs_nothing(self):
        no_work = AssertionError('the function did some work')
        with patch('main.get_db', side_effect=no_work), patch('main.logger') as logger, \
                patch('builtins.print') as printed:
            _call(f'50123.{RANDOM}')
            _call('bad')
        self.assertEqual(logger.mock_calls, [])
        printed.assert_not_called()


if __name__ == '__main__':
    unittest.main()
