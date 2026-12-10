import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:talkie/call/calls.dart';
import 'package:talkie/core/app_updates.dart';
import 'package:talkie/core/prefs.dart';
import 'package:talkie/core/session.dart';
import 'package:talkie/main.dart';
import 'package:talkie/screens/app_update.dart';

class _TestCalls extends ChangeNotifier implements Calls {
  @override
  CallPhase? phase;

  void setPhase(CallPhase value) {
    phase = value;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  void useAndroid() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  }

  test('an optional update stays optional offline and cannot replace valid policy with an invalid minimum', () async {
    useAndroid();
    final responses = [
      http.Response('{"version":4042,"minimumSupportedBuild":4041}', 200),
      http.Response('{"version":4042,"minimumSupportedBuild":4043}', 200),
    ];
    final updates = AppUpdates(readVersion: () async => 4041, client: MockClient((_) async => responses.removeAt(0)));
    addTearDown(updates.dispose);
    expect(await updates.check(), UpdateResult.available);
    expect(updates.required, isFalse);
    expect(await updates.check(manual: true), UpdateResult.unavailable);
    expect(updates.required, isFalse);
    final offline = AppUpdates(readVersion: () async => 4041, client: MockClient((_) async => http.Response('', 503)));
    addTearDown(offline.dispose);
    expect(await offline.check(), UpdateResult.unavailable);
    expect(offline.available, 4042);
    expect(offline.required, isFalse);
  });

  test('only a newer published build enables the update and opens the official page', () async {
    useAndroid();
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
    expect(updates.available, isNull);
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
    published = 4040;
    await updates.check(manual: true);
    expect(updates.available, 4040);
  });

  test('raising the minimum alone makes an already advertised update mandatory', () async {
    useAndroid();
    var minimum = 4060;
    final client = MockClient((_) async => http.Response(jsonEncode({
      'version': 4061,
      'versionName': '0.1.11',
      'minimumSupportedBuild': minimum,
    }), 200));
    final previous = AppUpdates(readVersion: () async => 4060, client: client);
    addTearDown(previous.dispose);
    expect(await previous.check(), UpdateResult.available);
    expect(previous.required, isFalse);

    minimum = 4061;
    expect(await previous.check(manual: true), UpdateResult.available);
    expect(previous.available, 4061);
    expect(previous.required, isTrue);

    final current = AppUpdates(
      readVersion: () async => 4061,
      client: MockClient((_) async => http.Response('', 503)),
    );
    addTearDown(current.dispose);
    expect(await current.check(), UpdateResult.unavailable);
    expect(current.required, isFalse);
  });

  test('an update confirmed on the server stays required across an offline restart', () async {
    useAndroid();
    final online = AppUpdates(
      readVersion: () async => 4040,
      client: MockClient((_) async => http.Response('{"version":4041}', 200)),
    );
    addTearDown(online.dispose);
    expect(await online.check(), UpdateResult.available);

    AppUpdates offline(int installed) => AppUpdates(
      readVersion: () async => installed,
      client: MockClient((_) async => http.Response('', 503)),
    );
    final old = offline(4040);
    final upgraded = offline(4041);
    addTearDown(old.dispose);
    addTearDown(upgraded.dispose);
    expect(await old.check(), UpdateResult.unavailable);
    expect(old.available, 4041);
    expect(await upgraded.check(), UpdateResult.unavailable);
    expect(upgraded.available, isNull);
  });

  testWidgets(
    'startup waits for the version check and a required update replaces the app root',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 580);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final firstResponse = Completer<http.Response>();
      final calls = _TestCalls();
      addTearDown(calls.dispose);
      var published = 4040;
      var requests = 0;
      final updates = AppUpdates(
        readVersion: () async => 4040,
        client: MockClient(
          (_) async => ++requests == 1
              ? firstResponse.future
              : http.Response('{"version":$published}', 200),
        ),
      );
      addTearDown(updates.dispose);
      unawaited(updates.check());
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: Prefs()..locale = 'en'),
            ChangeNotifierProvider.value(value: updates),
            ChangeNotifierProvider<Calls>.value(value: calls),
          ],
          child: const MandatoryUpdateGate(
            waitForInitialCheck: true,
            child: MaterialApp(home: Scaffold(body: Text('Chat route'))),
          ),
        ),
      );
      expect(find.byType(StartupSplash), findsOneWidget);
      expect(find.text('Checking for updates…'), findsNothing);
      expect(find.text('Chat route'), findsNothing);
      firstResponse.complete(http.Response('{"version":4040}', 200));
      await tester.pumpAndSettle();
      expect(find.text('Chat route'), findsOneWidget);

      calls.setPhase(CallPhase.active);
      published = 4041;
      await updates.check(manual: true);
      await tester.pumpAndSettle();
      expect(find.text('Chat route'), findsOneWidget);
      expect(find.text('Update required'), findsNothing);
      calls.setPhase(CallPhase.ended);
      await tester.pumpAndSettle();
      expect(find.text('Update required'), findsOneWidget);
      expect(find.text('Update now'), findsOneWidget);
      expect(find.text('Chat route'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Update required'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('update check and session restore share the same startup splash', (tester) async {
    final response = Completer<http.Response>();
    final updates = AppUpdates(readVersion: () async => 4040, client: MockClient((_) => response.future));
    final session = Session();
    final prefs = Prefs()..theme = ThemeMode.dark;
    addTearDown(updates.dispose);
    addTearDown(session.dispose);
    addTearDown(prefs.dispose);
    final check = updates.check();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: updates),
        ChangeNotifierProvider.value(value: session),
        ChangeNotifierProvider.value(value: prefs),
      ],
      child: const TalkieApp(),
    ));
    final splash = find.byType(StartupSplash);
    expect(tester.getSize(find.descendant(of: splash, matching: find.byType(Image))), const Size.square(48));
    final first = tester.element(splash);
    response.complete(http.Response('{"version":4040}', 200));
    await check;
    await tester.pumpAndSettle();
    expect(tester.element(splash), same(first));
    expect(find.byType(MaterialApp), findsOneWidget);
  });

  test(
    'missing and invalid metadata do not produce a false update alert',
    () async {
      useAndroid();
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
        expect(updates.available, isNull);
      }
    },
  );
}
