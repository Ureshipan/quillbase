import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quillbase/oauth.dart';
import 'package:quillbase/repository.dart';

import 'oauth_test.dart' show device, reply;

void main() {
  test(
    'pause for browser, survive dropped connection, timeout, 503 and slow_down',
    () async {
      final delays = <int>[];
      final activity = Completer<void>();
      final waiting = Completer<void>();
      var polls = 0;
      final flow = OAuth(
        wait: (t) async => delays.add(t.inSeconds),
        waitForApp: () {
          if (!waiting.isCompleted) waiting.complete();
          return activity.future;
        },
        transport: MockClient((req) async {
          if (req.url.path.endsWith('/code')) return reply(device);
          expect(req.bodyFields['device_code'], 'device');
          switch (++polls) {
            case 1:
              throw const SocketException('network changed');
            case 2:
              throw TimeoutException('read');
            case 3:
              return http.Response('<html>busy</html>', 503);
            case 4:
              return reply({'error': 'authorization_pending'}, 400);
            case 5:
              return reply({'error': 'slow_down', 'interval': '12'}, 429);
            default:
              return reply({'access_token': 'ok', 'expires_in': '28800'});
          }
        }),
      );
      addTearDown(flow.close);
      final future = flow.authorize(await flow.start());
      await waiting.future;
      expect(polls, 0);
      activity.complete();
      final access = await future;
      expect(access.token, 'ok');
      expect(access.expires, isNotNull);
      expect(delays, [5, 10, 20, 40, 5, 12]);
    },
  );

  test('never send a late request after phone returns with expired or cancelled login', () async {
    for (final cancel in [true, false]) {
      var now = DateTime.utc(2026, 1);
      late final OAuth flow;
      flow = OAuth(
        now: () => now,
        wait: (_) async {},
        waitForApp: () async {
          if (cancel) {
            flow.close();
          } else {
            now = now.add(const Duration(hours: 1));
          }
        },
        transport: MockClient((req) async {
          expect(req.url.path, '/login/device/code');
          return reply(device);
        }),
      );
      await expectLater(
        flow.authorize(await flow.start()),
        throwsA(
          isA<Problem>().having(
            (e) => e.message,
            'reason',
            contains(cancel ? 'отменён' : 'истёк'),
          ),
        ),
      );
      flow.close();
    }
  });

  test(
    'retry profile only with the redeemed access and stop on rejection',
    () async {
      final waits = <int>[];
      var profiles = 0;
      final flow = OAuth(
        wait: (t) async => waits.add(t.inSeconds),
        transport: MockClient((_) async => fail('no second OAuth grant')),
      );
      final api = Github(
        'test',
        transport: MockClient((req) async {
          expect(req.headers['authorization'], 'Bearer test');
          expect(req.url.toString(), 'https://api.github.com/user');
          if (++profiles == 1) throw http.ClientException('broken connection');
          if (profiles == 2) return http.Response('unavailable', 502);
          if (profiles == 3) return reply({'login': 'tester'});
          return reply({}, 401);
        }),
      );
      addTearDown(flow.close);
      addTearDown(api.client.close);
      expect(await flow.profile(api), 'tester');
      await expectLater(flow.profile(api), throwsA(isA<Problem>()));
      expect(profiles, 4);
      expect(waits, [2, 4]);
    },
  );

  test(
    'stop retrying the profile without revealing credentials in failures',
    () async {
      var tries = 0;
      final flow = OAuth(wait: (_) async {});
      final api = Github(
        'test',
        transport: MockClient((req) async {
          tries++;
          throw http.ClientException('fake-sensitive-value');
        }),
      );
      addTearDown(flow.close);
      addTearDown(api.client.close);
      await expectLater(
        flow.profile(api),
        throwsA(isA<http.ClientException>()),
      );
      expect(tries, 3);
      for (final e in [
        const FormatException('fake-sensitive-value'),
        http.ClientException('fake-sensitive-value'),
        const HandshakeException('fake-sensitive-value'),
        TimeoutException('fake-sensitive-value'),
      ]) {
        final message = loginError(e, 'api.github.com');
        expect(message, contains('api.github.com'));
        expect(message, isNot(contains('fake-sensitive-value')));
      }
    },
  );
}
