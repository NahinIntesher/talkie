import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:talkie/chat/chat.dart';
import 'package:talkie/chat/models.dart';
import 'package:talkie/core/prefs.dart';
import 'package:talkie/core/session.dart';
import 'package:talkie/screens/thread.dart';

class _TestChat extends Chat {
  _TestChat() : super(Session()..user = {'id': '1'});

  final deleted = <String>[];
  final reactions = <String>[];

  @override
  Future<void> open(String? conversationId, {bool floating = false}) async {}

  @override
  Future<void> react(String conversationId, String messageId, String? emoji) async {
    reactions.add('$messageId:$emoji');
  }

  @override
  Future<void> deleteMessage(String conversationId, String messageId, String scope) async {
    deleted.add('$messageId:$scope');
  }
}

void main() {
  testWidgets('jump to latest returns to the newest message after scrolling back', (tester) async {
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2', 'active': false});
    chat.threads['10'] = Thread()
      ..loaded = true
      ..items = [
        for (var i = 1; i <= 40; i++)
          ChatMessage(id: '${100 + i}', conversationId: '10', senderId: '1', senderDeviceId: '3',
            kind: 'text', createdAt: '2026-12-03T10:00:00Z', body: {'text': 'Message $i'}),
      ];
    await tester.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider<Chat>.value(value: chat), ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en')],
      child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
    ));
    final jump = find.byTooltip('Jump to latest message');
    expect(jump, findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, 460));
    await tester.pumpAndSettle();
    expect(jump, findsOneWidget);
    await tester.tap(jump);
    await tester.pumpAndSettle();
    expect(jump, findsNothing);
    expect(find.text('Message 40').hitTestable(), findsOneWidget);
  });

  testWidgets('long press starts selection and subsequent taps toggle messages', (tester) async {
    final chat = _TestChat();
    final prefs = Prefs()..locale = 'en';
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2', 'active': false});
    chat.threads['10'] = Thread()
      ..loaded = true
      ..items = [
        for (final (id, text) in [('11', 'First message'), ('12', 'Second message')])
          ChatMessage(
            id: id,
            conversationId: '10',
            senderId: '1',
            senderDeviceId: '3',
            kind: 'text',
            createdAt: DateTime.now().toUtc().toIso8601String(),
            body: {'text': text},
          ),
      ];
    await tester.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider<Chat>.value(value: chat), ChangeNotifierProvider<Prefs>.value(value: prefs)],
      child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
    ));

    final first = find.text('First message');
    final second = find.text('Second message');
    await tester.longPress(first);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.byTooltip('React 👍'), findsOneWidget);
    await tester.tapAt(tester.getCenter(second));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.byTooltip('React 👍'), findsNothing);
    await tester.tapAt(tester.getCenter(first));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsNothing);
    expect(first, findsOneWidget);

    await tester.longPress(first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('React 👍'));
    await tester.pumpAndSettle();
    expect(chat.reactions, ['11:👍']);
    expect(find.text('1 selected'), findsNothing);

    await tester.longPress(second);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(first));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('For me'));
    await tester.pumpAndSettle();
    expect(chat.deleted, ['11:me', '12:me']);
    expect(find.text('2 selected'), findsNothing);
  });
}
