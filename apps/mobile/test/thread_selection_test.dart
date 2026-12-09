import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:talkie/chat/chat.dart';
import 'package:talkie/chat/models.dart';
import 'package:talkie/core/prefs.dart';
import 'package:talkie/core/session.dart';
import 'package:talkie/screens/attachments.dart';
import 'package:talkie/screens/bubble.dart';
import 'package:talkie/screens/chats.dart';
import 'package:talkie/screens/thread.dart';
import 'package:talkie/status/status.dart';
import 'package:talkie/ui/chat_theme.dart';
import 'package:talkie/ui/format.dart';
import 'package:talkie/ui/theme.dart';
import 'package:talkie/ui/widgets.dart';

class _TestChat extends Chat {
  _TestChat() : super(Session()..user = {'id': '1'});

  final deleted = <String>[];
  final reactions = <String>[];
  final loadedProfileIds = <String>[];
  final profileResults = <String, Profile>{};
  final pinChanges = <({List<String> ids, bool pinned, int? seconds})>[];

  void replaceMessages(String conversationId, List<ChatMessage> messages) {
    threads[conversationId]!.items = messages;
    notifyListeners();
  }

  @override
  Future<void> open(String? conversationId, {bool floating = false}) async {}

  @override
  Future<void> loadProfiles(Iterable<String> ids, {bool refresh = false}) async {
    loadedProfileIds.addAll(ids);
    for (final id in ids) {
      final profile = profileResults[id];
      if (profile != null) profiles[id] = profile;
    }
    notifyListeners();
  }

  @override
  Future<void> react(String conversationId, String messageId, String? emoji) async {
    reactions.add('$messageId:$emoji');
  }

  @override
  Future<void> deleteMessage(String conversationId, String messageId, String scope) async {
    deleted.add('$messageId:$scope');
  }

  @override
  Future<void> changePins(String conversationId, List<String> ids, {required bool pinned, int? seconds}) async {
    pinChanges.add((ids: ids, pinned: pinned, seconds: seconds));
    final entries = pins.putIfAbsent(conversationId, () => []);
    if (pinned) {
      entries.addAll(ids.map((id) => ChatPin(id)));
    } else {
      entries.removeWhere((pin) => ids.contains(pin.id));
    }
    notifyListeners();
  }
}

class _TestStatuses extends Statuses {
  _TestStatuses(super.chat);

  @override
  Future<void> load() async {}
}

void main() {
  setUpAll(() => initializeDateFormatting('en'));

  for (final group in [false, true]) {
    testWidgets('reaction badge opens a filterable list of people (group: $group)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final chat = _TestChat();
      chat.conversations['10'] = Conversation({'id': '10', 'kind': group ? 'group' : 'direct', 'peerId': '2'});
      chat.profileResults['2'] = Profile({'id': '2', 'displayName': 'Nadia'});
      chat.profileResults['3'] = Profile({'id': '3', 'displayName': 'Rafi'});
      final message = ChatMessage(id: '11', conversationId: '10', senderId: '1', senderDeviceId: '4',
        kind: 'text', createdAt: '2026-12-09T10:00:00Z', body: {'text': 'OK'},
        reactions: [Reaction('👍', ['2', '1']), if (group) Reaction('❤️', ['3'])],
      );
      chat.threads['10'] = Thread()..loaded = true..items = [message];
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<Chat>.value(value: chat),
          ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
        ],
        child: MaterialApp(theme: buildTheme(group ? Brightness.dark : Brightness.light, bangla: false),
          home: const ThreadScreen(conversationId: '10')),
      ));
      await tester.pumpAndSettle();
      final badge = tester.getRect(find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == 'See reactions',
      ));
      await tester.tapAt(badge.bottomCenter - const Offset(0, 3));
      await tester.pumpAndSettle();
      Finder inSheet(String label) => find.descendant(of: find.byType(BottomSheet), matching: find.text(label));
      expect(find.text(group ? '3 reactions' : '2 reactions'), findsOneWidget);
      expect(inSheet('Nadia'), findsOneWidget);
      expect(chat.loadedProfileIds, contains('2'));
      if (group) {
        expect(inSheet('Rafi'), findsOneWidget);
        await tester.tap(inSheet('❤️ 1'));
        await tester.pumpAndSettle();
        expect(inSheet('Nadia'), findsNothing);
        expect(inSheet('Rafi'), findsOneWidget);
        message.reactions = [Reaction('👍', ['2', '1'])];
        chat.replaceMessages('10', [message]);
        await tester.pumpAndSettle();
        expect(inSheet('Nadia'), findsOneWidget);
      }
      await tester.tap(find.text('Tap to remove'));
      expect(chat.reactions, ['11:null']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a deleted message notice can be selected and removed for me', (tester) async {
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2'});
    chat.threads['10'] = Thread()..loaded = true..items = [
      ChatMessage(id: '11', conversationId: '10', senderId: '2', senderDeviceId: '3', kind: 'text',
        createdAt: '2026-12-09T10:00:00Z').deletedNotice('2026-12-09T10:01:00Z'),
    ];
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
    ));
    await tester.longPress(find.text('This message was deleted'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('For everyone'), findsNothing);
    await tester.tap(find.text('For me'));
    await tester.pumpAndSettle();
    expect(chat.deleted, ['11:me']);
  });

  testWidgets('Bangla message text has regular weight and keeps combining marks in the same span', (tester) async {
    const text = 'বাংলা যুক্তাক্ষর @নামি, a@নাম, @নাম, @আমার নাম ও @ALL';
    final prefs = Prefs()..locale = 'en';
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'group', 'active': true});
    chat.members['10'] = [Member('1', 'member'), Member('2', 'member'), Member('3', 'member')];
    chat.profiles['1'] = Profile({'id': '1', 'displayName': 'আমার নাম'});
    chat.profiles['2'] = Profile({'id': '2', 'displayName': 'নাম'});
    chat.threads['10'] = Thread()..loaded = true..items = [
      ChatMessage(id: '11', conversationId: '10', senderId: '1', senderDeviceId: '3',
        kind: 'text', createdAt: '2026-12-03T10:01:00Z', body: {'text': text}),
    ];
    await tester.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider<Chat>.value(value: chat), ChangeNotifierProvider<Prefs>.value(value: prefs)],
      child: MaterialApp(theme: buildTheme(Brightness.dark, bangla: false),
        home: const ThreadScreen(conversationId: '10')),
    ));
    final message = find.byWidgetPredicate((widget) => widget is Text && widget.textSpan?.toPlainText() == text);
    final widget = tester.widget<Text>(message);
    final span = widget.textSpan! as TextSpan;
    expect(widget.style?.fontWeight, FontWeight.w400);
    expect(widget.style?.letterSpacing, 0);
    expect(widget.style?.color, Colors.white);
    final parts = span.children!.cast<TextSpan>();
    expect(parts.map((part) => part.text), ['বাংলা যুক্তাক্ষর @নামি, a@নাম, ', '@নাম', ', ', '@আমার নাম', ' ও ', '@ALL']);
    for (final part in [parts[1], parts[3], parts[5]]) {
      expect(part.style?.fontWeight, FontWeight.w700);
      expect(part.style?.color, isNot(widget.style?.color));
    }
    expect(parts[1].style?.background, isNull);
    expect(parts[3].style?.background?.color.toARGB32(), 0xff493612);
    expect(parts[5].style?.background?.color.toARGB32(), 0xff493612);
    expect(tester.takeException(), isNull);
  });

  testWidgets('outgoing plain text stays regular as a pending message becomes sent', (tester) async {
    const text = 'বাংলা মেসেজ, sent with regular text';
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2'});
    ChatMessage message(String id, {String? local}) => ChatMessage(
      id: id, local: local, conversationId: '10', senderId: '1', senderDeviceId: '3',
      kind: 'text', createdAt: '2026-12-09T10:00:00Z', body: {'text': text},
    );
    chat.threads['10'] = Thread()..loaded = true..items = [message('local:send', local: 'sending')];
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: MaterialApp(theme: buildTheme(Brightness.dark, bangla: false),
        home: const ThreadScreen(conversationId: '10')),
    ));
    TextStyle? actualStyle() => tester.widget<RichText>(find.byWidgetPredicate(
      (widget) => widget is RichText && widget.text.toPlainText() == text,
    )).text.style;
    expect(actualStyle()?.fontWeight, FontWeight.w400);
    chat.replaceMessages('10', [message('11')]);
    await tester.pump();
    expect(actualStyle()?.fontWeight, FontWeight.w400);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home uses larger regular contact names for both read and unread chats', (tester) async {
    final chat = _TestChat()..ready = true;
    chat.profiles['2'] = Profile({'id': '2', 'displayName': 'Read contact'});
    chat.profiles['3'] = Profile({'id': '3', 'displayName': 'Unread contact'});
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2'});
    chat.conversations['11'] = Conversation({'id': '11', 'kind': 'direct', 'peerId': '3', 'unreadCount': 9});
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
        ChangeNotifierProvider<Statuses>(create: (_) => _TestStatuses(chat)),
      ],
      child: const MaterialApp(home: Scaffold(body: ChatsScreen())),
    ));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text('Talkie')).style?.color, Colors.black);
    for (final name in ['Read contact', 'Unread contact']) {
      final style = tester.widget<Text>(find.text(name)).style!;
      expect(style.fontSize, 18);
      expect(style.fontWeight, FontWeight.w400);
    }
    expect(find.text('9'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final group in [false, true]) {
    testWidgets('chat cards keep photo time inside the album and group-only avatars ($group)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final chat = _TestChat();
      final prefs = Prefs()..locale = 'en';
      chat.conversations['10'] = Conversation({
        'id': '10', 'kind': group ? 'group' : 'direct', 'peerId': '2', 'active': false,
      });
      final album = ChatMessage(id: '12', conversationId: '10', senderId: '2', senderDeviceId: '3',
        kind: 'image', createdAt: '2026-12-03T10:01:00Z', body: {
          'attachments': [for (var i = 0; i < 5; i++) {'mediaId': 'local-$i', 'name': '$i.jpg'}],
        });
      chat.threads['10'] = Thread()..loaded = true..items = [
        ChatMessage(id: '11', conversationId: '10', senderId: '2', senderDeviceId: '3',
          kind: 'text', createdAt: '2026-12-03T10:00:00Z', body: {'text': 'First message'}),
        album,
        ChatMessage(id: '13', conversationId: '10', senderId: '1', senderDeviceId: '3',
          kind: 'document', local: 'sending', createdAt: '2026-12-03T10:02:00Z', body: {
            'attachments': [{'mediaId': 'local-pdf', 'name': 'Report.pdf', 'mime': 'application/pdf'}],
          }),
      ];
      await tester.pumpWidget(MultiProvider(
        providers: [ChangeNotifierProvider<Chat>.value(value: chat), ChangeNotifierProvider<Prefs>.value(value: prefs)],
        child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
      ));
      await tester.pump();
      final avatar = find.descendant(of: find.byType(MessageBubble), matching: find.byType(Avatar));
      expect(avatar, group ? findsOneWidget : findsNothing);
      expect(find.text('+2'), findsOneWidget);
      final grid = tester.getRect(find.byType(PhotoAlbum));
      final stamp = tester.getRect(find.text(clock(album.time, prefs)));
      expect(grid.contains(stamp.center), isTrue);
      expect(stamp.center.dx, greaterThan(grid.center.dx));
      expect(find.text('PDF'), findsOneWidget);
      expect(find.text('Sending…'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final count in [2, 3]) {
    testWidgets('a $count-item mixed album fills both columns', (tester) async {
      final prefs = Prefs()..locale = 'en';
      final album = ChatMessage(id: '12', conversationId: '10', senderId: '2',
        senderDeviceId: '3', kind: 'image', createdAt: '2026-12-03T10:01:00Z', body: {
          'attachments': [
            for (var i = 0; i < count; i++)
              {'mediaId': 'local-$i', 'name': 'Media $i', 'mime': i == 1 ? 'video/mp4' : 'image/jpeg'},
          ],
        });
      await tester.pumpWidget(ChangeNotifierProvider<Prefs>.value(value: prefs, child: MaterialApp(
        home: Scaffold(body: Center(child: PhotoAlbum(message: album, attachments: album.attachments))),
      )));
      final grid = tester.getRect(find.byType(PhotoAlbum));
      final left = tester.getRect(find.byKey(const ValueKey<dynamic>('local-0')));
      final right = tester.getRect(find.byKey(const ValueKey<dynamic>('local-1')));
      expect(left.height, grid.height);
      expect(right.left, greaterThan(left.right));
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      if (count == 3) {
        final bottom = tester.getRect(find.byKey(const ValueKey<dynamic>('local-2')));
        expect(bottom.left, right.left);
        expect(bottom.bottom, grid.bottom);
        expect(right.height, bottom.height);
      } else {
        expect(right.height, grid.height);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('direction marks are part of the first direct message outline', (tester) async {
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2'});
    chat.threads['10'] = Thread()..loaded = true..items = [
      for (final (id, sender, body) in [
        ('11', '2', 'Incoming first'),
        ('12', '2', 'Incoming next'),
        ('13', '1', 'Outgoing first'),
      ])
        ChatMessage(id: id, conversationId: '10', senderId: sender, senderDeviceId: '3',
          kind: 'text', createdAt: '2026-12-03T10:00:00Z', body: {'text': body}),
    ];
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
    ));

    for (final (body, incoming, first) in [
      ('Incoming first', true, true),
      ('Incoming next', true, false),
      ('Outgoing first', false, true),
    ]) {
      final card = find.ancestor(
        of: find.text(body),
        matching: find.byWidgetPredicate(
          (widget) => widget is DecoratedBox && widget.decoration is ShapeDecoration,
        ),
      );
      final decoration = tester.widget<DecoratedBox>(card).decoration as ShapeDecoration;
      final bounds = Offset.zero & tester.getSize(card);
      final edge = incoming ? bounds.left : bounds.right;
      final outward = incoming ? -1.0 : 1.0;
      final path = decoration.shape.getOuterPath(bounds);
      expect(path.contains(Offset(edge + outward * 3, 2)), first, reason: body);
      expect(path.contains(Offset(edge - outward, 3)), first, reason: body);
      if (first) expect(decoration.shape.preferPaintInterior, isFalse);
    }
  });

  testWidgets('home search releases focus without clearing the query', (tester) async {
    final chat = _TestChat()..ready = true;
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: const MaterialApp(home: Scaffold(body: ChatsScreen())),
    ));
    final search = find.byType(TextField);
    final field = tester.widget<TextField>(search);
    await tester.enterText(search, 'Test query');
    await tester.pump();
    expect(field.focusNode!.hasFocus, isTrue);

    await tester.tapAt(tester.getBottomLeft(search) + const Offset(4, 115));
    await tester.pump();
    expect(field.focusNode!.hasFocus, isFalse);

    await tester.tap(search);
    await tester.pump();
    expect(field.focusNode!.hasFocus, isTrue);
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding();
    await tester.pump();
    expect(field.focusNode!.hasFocus, isFalse);

    await tester.tap(search);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(field.focusNode!.hasFocus, isFalse);
    expect(field.controller!.text, 'Test query');
    expect(search, findsOneWidget);
  });

  testWidgets('a conversation doodle replaces the default wallpaper and can be reset', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final chat = _TestChat();
    final prefs = Prefs()..locale = 'en';
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2', 'active': false});
    chat.threads['10'] = Thread()..loaded = true;
    await prefs.setChatTheme('1', null, 'press');
    await tester.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider<Chat>.value(value: chat), ChangeNotifierProvider<Prefs>.value(value: prefs)],
      child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
    ));

    Finder wallpaper(String name) => find.byWidgetPredicate((widget) {
      final decoration = widget is DecoratedBox ? widget.decoration : null;
      final image = decoration is BoxDecoration ? decoration.image?.image : null;
      return image is AssetImage && image.assetName == 'assets/chat-wallpapers/$name.png';
    });

    expect(wallpaper('press'), findsOneWidget);
    final threadContext = tester.element(find.byType(ThreadScreen));
    final picker = showChatThemePicker(threadContext, '1', conversation: '10');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Night Orbit'), 180,
        scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)));
    await tester.tap(find.text('Night Orbit'));
    await tester.pumpAndSettle();
    await picker;
    expect(prefs.chatTheme('1', '10'), 'orbit');
    expect(wallpaper('orbit'), findsOneWidget);
    expect(wallpaper('press'), findsNothing);

    final reset = showChatThemePicker(threadContext, '1', conversation: '10');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use default theme'));
    await tester.pumpAndSettle();
    await reset;
    expect(prefs.chatTheme('1', '10'), isNull);
    expect(wallpaper('press'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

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
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 48);
    tester.view.viewPadding = tester.view.padding;
    addTearDown(tester.view.reset);
    final chat = _TestChat();
    final prefs = Prefs()..locale = 'en';
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2'});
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
    final composer = find.byType(TextField);
    final composerRect = tester.getRect(composer);
    final firstPosition = tester.getCenter(first);
    final secondPosition = tester.getCenter(second);
    expect(composerRect.bottom, lessThanOrEqualTo(692));
    await tester.longPress(first);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.byTooltip('React 👍'), findsOneWidget);
    expect(tester.getRect(composer), composerRect);
    expect(tester.getCenter(first), firstPosition);
    expect(tester.getCenter(second), secondPosition);
    expect(composer.hitTestable(), findsNothing);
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
    expect(tester.getRect(composer), composerRect);
    expect(composer.hitTestable(), findsOneWidget);

    await tester.longPress(first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('React 👍'));
    await tester.pumpAndSettle();
    expect(chat.reactions, ['11:👍']);
    expect(find.text('1 selected'), findsNothing);

    await tester.longPress(second);
    await tester.pumpAndSettle();
    await tester.tapAt(Offset(22, firstPosition.dy));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('For me'));
    await tester.pumpAndSettle();
    expect(chat.deleted, ['11:me', '12:me']);
    expect(find.text('2 selected'), findsNothing);
  });

  testWidgets('full-screen media keeps its viewport inside system navigation', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(740, 360);
    tester.view.padding = const FakeViewPadding(top: 24, right: 48, bottom: 48);
    tester.view.viewPadding = tester.view.padding;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: MediaViewer(attachment: {'mediaId': 'unavailable'}, video: false),
    ));
    await tester.pump();
    final safe = find.byWidgetPredicate((widget) => widget is SafeArea && !widget.top && widget.child is Center);
    final bounds = tester.getRect(find.descendant(of: safe, matching: find.byType(Center)).first);
    expect(bounds.right, 692);
    expect(bounds.bottom, 312);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ready documents show Download while pending documents cannot be saved', (tester) async {
    final chat = _TestChat();
    final message = ChatMessage(id: '11', conversationId: '10', senderId: '2', senderDeviceId: '3',
      kind: 'document', createdAt: '2026-12-09T10:00:00Z');
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: MaterialApp(home: Scaffold(body: Column(children: [
        AttachmentView(message: message, mine: false,
          attachment: const {'mediaId': '41', 'name': 'notes.pdf', 'mime': 'application/pdf', 'key': 'ready'}),
        AttachmentView(message: message, mine: true,
          attachment: const {'mediaId': '42', 'name': 'pending.pdf', 'mime': 'application/pdf'}),
      ]))),
    ));
    expect(find.byTooltip('Download'), findsOneWidget);
    expect(find.text('Sending…'), findsOneWidget);
    await tester.tap(find.byTooltip('Download'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Couldn’t save. Try again.'), findsOneWidget);
    final button = find.ancestor(of: find.byTooltip('Download'), matching: find.byType(IconButton));
    expect(tester.widget<IconButton>(button).onPressed, isNotNull);
  });

  testWidgets('the full-screen image viewer provides a Gallery action', (tester) async {
    await tester.pumpWidget(ChangeNotifierProvider<Prefs>.value(
      value: Prefs()..locale = 'en',
      child: const MaterialApp(home: MediaViewer(
        attachment: {'mediaId': '41', 'name': 'photo.jpg', 'key': 'ready'}, video: false,
      )),
    ));
    await tester.pump();
    expect(find.byTooltip('Save to Gallery'), findsOneWidget);
  });

  testWidgets('selected messages can be pinned together with a duration and unpinned', (tester) async {
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'group', 'active': true});
    chat.threads['10'] = Thread()..loaded = true..items = [
      for (final id in ['41', '42'])
        ChatMessage(id: id, conversationId: '10', senderId: '1', senderDeviceId: '3',
          kind: 'text', createdAt: '2026-12-09T10:00:00Z', body: {'text': 'Message $id'}),
    ];
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
    ));
    Future<void> selectBoth() async {
      final first = find.text('Message 41', findRichText: true).last;
      final second = find.text('Message 42', findRichText: true).last;
      await tester.longPress(first);
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(second));
      await tester.pumpAndSettle();
    }
    await selectBoth();
    await tester.tap(find.byTooltip('Pin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('For 24 hours'));
    await tester.tap(find.text('Pin'));
    await tester.pumpAndSettle();
    expect(chat.pinChanges.single.ids, ['41', '42']);
    expect(chat.pinChanges.single.pinned, isTrue);
    expect(chat.pinChanges.single.seconds, 86400);
    expect(find.byTooltip('View pinned messages'), findsOneWidget);
    await selectBoth();
    await tester.tap(find.byTooltip('Unpin'));
    await tester.pumpAndSettle();
    expect(chat.pinChanges.last.ids, ['41', '42']);
    expect(chat.pinChanges.last.pinned, isFalse);
    expect(chat.pinChanges.last.seconds, isNull);
    expect(find.byTooltip('View pinned messages'), findsNothing);
  });
}
