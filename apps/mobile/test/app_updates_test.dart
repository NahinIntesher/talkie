import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:talkie/core/app_updates.dart';

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('only a newer published build enables the update and opens the official page', () async {
    var published = 4037;
    final updates = AppUpdates(
      readVersion: () async => 4038,
      client: MockClient((request) async {
        expect(request.url.path, '/api/health');
        expect(request.url.queryParameters['version'], '1');
        expect(request.headers.containsKey('authorization'), isFalse);
        return http.Response(jsonEncode({'version': published}), 200);
      }),
    );
    addTearDown(updates.dispose);
    expect(await updates.check(), UpdateResult.current);
    expect(updates.showBanner, isFalse);
    published = 4038;
    expect(await updates.check(manual: true), UpdateResult.current);
    published = 4039;
    expect(await updates.check(manual: true), UpdateResult.available);
    expect(updates.available, 4039);
    expect(updates.updatePage('bn').path, '/update');
    expect(updates.updatePage('bn').queryParameters, {
      'from': '4038',
      'lang': 'bn',
    });
    updates.dismissBanner();
    expect(updates.showBanner, isFalse);
    expect(updates.available, 4039);
    published = 4040;
    await updates.check(manual: true);
    expect(updates.showBanner, isTrue);
  });

  test(
    'missing and invalid metadata do not produce a false update alert',
    () async {
      final responses = [
        http.Response('{"version":null}', 200),
        http.Response('<html>Busy</html>', 200),
        http.Response('{"version":5000}', 503),
      ];
      final updates = AppUpdates(
        readVersion: () async => 4038,
        client: MockClient((_) async => responses.removeAt(0)),
      );
      addTearDown(updates.dispose);
      for (var i = 0; i < 3; i++) {
        expect(await updates.check(manual: true), UpdateResult.unavailable);
        expect(updates.showBanner, isFalse);
      }
    },
  );
}
