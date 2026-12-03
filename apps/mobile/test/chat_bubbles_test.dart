import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talkie/core/chat_bubbles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(bubbleChannel, null);
  });

  test('unavailable Android bubble features leave the fallback available', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await bubbleStatus('1001'), (
      supported: false, enabled: false, notifications: false, allowed: false,
    ));
  });

  test('enabling bubbles is explicit and scoped to the signed-in device', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(bubbleChannel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'status' => {'supported': true, 'enabled': false, 'notifications': true, 'allowed': false},
        _ => null,
      };
    });
    final state = await bubbleStatus('1001');
    expect(state.supported, isTrue);
    expect(state.allowed, isFalse);
    expect(calls.map((call) => call.method), ['status']);
    await setChatBubbles(null, true);
    await setChatBubbles('wrong-device', true);
    await setChatBubbles('1001', true);
    expect(calls.map((call) => call.method), ['status', 'enable']);
    expect(calls.last.arguments, {'device': '1001'});
  });

  test('adding a chat head from the panel does not mark it unread', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(bubbleChannel, (call) async {
      calls.add(call);
      return true;
    });
    expect(await showChatHead(device: 'bad-id', conversation: '12', title: 'Maya', unread: false), isFalse);
    expect(calls, isEmpty);
    expect(await showChatHead(device: '1001', conversation: '12', title: 'Maya', unread: false), isTrue);
    expect(calls.single.arguments, {'device': '1001', 'conversation': '12', 'title': 'Maya', 'unread': false});
  });

  test('either mode change refreshes both settings rows', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(bubbleChannel, (call) async {
      methods.add(call.method);
      return null;
    });
    var refreshes = 0;
    void refresh() => refreshes++;
    floatingModeChanges.addListener(refresh);
    addTearDown(() => floatingModeChanges.removeListener(refresh));
    await setChatBubbles('1001', true);
    await setChatHeads('1001', true);
    await setChatHeads('1001', false);
    expect(methods, ['enable', 'headsEnable', 'headsDisable']);
    expect(refreshes, 3);
  });
}
