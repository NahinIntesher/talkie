import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart' show FlutterSecureStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:provider/provider.dart';
import 'package:talkie/call/call_overlay.dart' show CallBackdrop;
import 'package:talkie/call/calls.dart';
import 'package:talkie/chat/chat.dart';
import 'package:talkie/chat/emoji.dart';
import 'package:talkie/chat/link_preview.dart';
import 'package:talkie/chat/media.dart';
import 'package:talkie/chat/models.dart';
import 'package:talkie/chat/voice_playback.dart';
import 'package:talkie/core/prefs.dart';
import 'package:talkie/core/session.dart';
import 'package:talkie/meet/meet_screen.dart';
import 'package:talkie/screens/attachments.dart';
import 'package:talkie/screens/bubble.dart';
import 'package:talkie/screens/chat_picker.dart';
import 'package:talkie/screens/chats.dart';
import 'package:talkie/screens/composer.dart';
import 'package:talkie/screens/home.dart';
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
  final pollSelections = <List<int>>[];
  final sentReplies = <(String, String?, String?)>[];
  final loadedProfileIds = <String>[];
  final profileResults = <String, Profile>{};
  final pinChanges = <({List<String> ids, bool pinned, int? seconds})>[];
  final attachmentBatches = <List<Json>>[];

  @override
  Future<void> start({bool loadList = true}) async {}

  @override
  void setTyping(String conversationId, bool active) {}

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
  Future<void> vote(String conversationId, String messageId, List<int> options, {String? pollRevision}) async {
    pollSelections.add([...options]);
    final message = findMessage(conversationId, messageId)!;
    final tallies = {for (final entry in message.pollVotes ?? <MapEntry<int, List<String>>>[])
      entry.key: entry.value.where((id) => id != me).toList()};
    for (final index in options) {
      tallies.putIfAbsent(index, () => []).add(me);
    }
    message.pollVotes = tallies.entries.where((entry) => entry.value.isNotEmpty).toList();
    notifyListeners();
  }

  @override
  Future<void> editPoll(ChatMessage message, String question, List<String> options, bool multiple) async {
    message.body = {'v': 1, 'poll': {'question': question, 'options': options, 'multiple': multiple}};
    notifyListeners();
  }

  @override
  Future<void> sendWithUpload(String conversationId, String kind, Json body,
    Future<({Json? body, List<String> mediaIds})> Function(String localId) prepare, {String? replyToId}) async {
    attachmentBatches.add((body['attachments'] as List).cast<Json>());
  }

  @override
  Future<void> sendText(String conversationId, String text, {String? replyToId, String? replyMediaId, ChatMessage? retry, String? requestId,
    Json? linkPreview, bool omitLinkPreview = false}) async {
    sentReplies.add((text, replyToId, replyMediaId));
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

final class _PickedPdf extends PlatformFile {
  _PickedPdf(this.name);
  @override
  final String name;
  final _bytes = Uint8List.fromList('%PDF-1.7'.codeUnits);
  @override
  Uri get uri => Uri.file(name);
  @override
  XFile get xFile => XFile.fromData(_bytes, name: name, mimeType: 'application/pdf');
  @override
  int lengthSync() => _bytes.length;
  @override
  Future<int> length() async => _bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => _bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(_bytes);
}

class _MultiPdfPicker extends FilePickerPlatform {
  @override
  Future<List<PlatformFile>> pickFiles({String? dialogTitle, String? initialDirectory, FileType type = FileType.any,
    List<String>? allowedExtensions, Function(FilePickerStatus)? onFileLoading, int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(), DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(), LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions()}) async => [_PickedPdf('notes.pdf'), _PickedPdf('slides.pdf')];
}

class _ActiveCall extends ChangeNotifier implements Calls {
  @override
  CallPhase get phase => CallPhase.active;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestStatuses extends Statuses {
  _TestStatuses(super.chat);

  @override
  Future<void> load() async {}
}

void main() {
  setUpAll(() => initializeDateFormatting('en'));

  testWidgets('Share to Talkie uses the sheet handle without a second grip', (tester) async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>(create: (_) => _TestChat()),
        ChangeNotifierProvider<Prefs>(create: (_) => Prefs()..locale = 'en'),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.light, bangla: false),
        home: Scaffold(body: Builder(builder: (context) => TextButton(
          onPressed: () => pickChats(context, title: 'Share to Talkie', preview: 'https://example.org'),
          child: const Text('Share'),
        ))),
      ),
    ));
    await tester.tap(find.text('Share'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final sheet = find.byType(BottomSheet);
    final header = tester.getCenter(find.text('Share to Talkie')).dy;
    expect(header - tester.getTopLeft(sheet).dy, inInclusiveRange(60, 80));
    expect(tester.takeException(), isNull);
  });

  testWidgets('call wallpaper follows the chat doodle and falls back to the default', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = Prefs();
    await prefs.setChatTheme('1', null, 'river');
    await prefs.setChatTheme('1', '10', 'orbit');
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>(create: (_) => _TestChat()),
        ChangeNotifierProvider<Prefs>.value(value: prefs),
      ],
      child: const MaterialApp(home: CallBackdrop(conversationId: '10')),
    ));

    void expectWallpaper(ChatThemePreset preset) {
      final expected = chatWallpaper(preset.colors(Brightness.dark));
      expect(find.byWidgetPredicate((widget) =>
          widget is DecoratedBox && widget.decoration == expected), findsOneWidget);
    }

    expectWallpaper(ChatThemePreset.orbit);
    await prefs.setChatTheme('1', '10', null);
    await tester.pump();
    expectWallpaper(ChatThemePreset.river);
  });

  test('Facebook player uses only validated video identifiers, without tracking parameters', () {
    for (final path in ['reel/123456789/', 'watch/?v=123456789']) {
      final url = Uri.parse('https://m.facebook.com/$path');
      final video = SocialVideo.forLink(url.replace(queryParameters: {...url.queryParameters, 'ref': 'chat'}), null)!;
      final player = video.facebookPlayer!;
      expect(player.origin, 'https://www.facebook.com');
      expect(player.path, '/plugins/video.php');
      expect(player.queryParameters['href'], 'https://www.facebook.com/$path');
    }
    expect(const SocialVideo('facebook-video', '12345&other').facebookPlayer, isNull);
    expect(const SocialVideo('tiktok', '123456789').facebookPlayer, isNull);
  });

  test('social preview only trusts the matching HTTPS provider and video identifiers', () {
    const reel = 'https://www.facebook.com/reel/2202394560311119/';
    const short = 'https://vm.tiktok.com/example/';
    const direct = 'https://www.tiktok.com/@creator/video/6718335390845095173';
    final metadata = {'kind': 'tiktok', 'id': '6718335390845095173'};
    expect(LinkPreview.fromBody({'url': reel, 'title': 'Reel'}, reel)?.socialVideo?.kind, 'facebook-reel');
    expect(LinkPreview.fromBody({'url': short, 'title': 'TikTok', 'socialVideo': metadata}, short)?.socialVideo?.id, metadata['id']);
    expect(SocialVideo.forLink(Uri.parse(direct), {...metadata, 'id': '99999'})?.id, metadata['id']);
    expect(SocialVideo.forLink(Uri.parse('https://example.org/@creator/video/6718335390845095173'), metadata), isNull);
    expect(SocialVideo.forLink(Uri.parse(short), {'kind': 'facebook-reel', 'id': '2202394560311119'}), isNull);
    expect(SocialVideo.forLink(Uri.parse('https://youtu.be/M7lc1UVf-VE'), null)?.provider, 'YouTube');
    expect(SocialVideo.forLink(Uri.parse('https://www.instagram.com/reel/CaSe_Code-1/'), null)?.provider, 'Instagram');
    expect(SocialVideo.forLink(Uri.parse('https://vimeo.com/76979871'), null)?.provider, 'Vimeo');
    expect(SocialVideo.forLink(Uri.parse('https://www.instagram.com.example.org/reel/CaSe_Code-1/'), null), isNull);
  });

  testWidgets('link cards and URLs with captions stay inside a narrow group chat', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final url = 'https://www.youtube.com/watch?v=M7lc1UVf-VE&tracking=${'A' * 180}';
    final chat = _TestChat();
    final conversation = Conversation({'id': '10', 'kind': 'group', 'active': true});
    chat.conversations['10'] = conversation;
    final message = ChatMessage(
      id: '11', conversationId: '10', senderId: '2', senderDeviceId: '3', kind: 'text',
      createdAt: '2026-12-09T10:00:00Z',
      body: {'text': 'Watch this $url', 'linkPreview': {'url': url, 'title': 'Video preview'}},
    );
    await tester.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en')],
      child: MaterialApp(home: Scaffold(body: MessageBubble(message: message, conversation: conversation,
        firstOfRun: true, lastOfRun: true, onReply: () {}, onLongPress: () {}))),
    ));
    final title = find.text('Video preview');
    final caption = find.byWidgetPredicate((widget) => widget is Text && widget.textSpan?.toPlainText().startsWith('Watch this ') == true);
    expect(tester.getRect(title).right, lessThanOrEqualTo(320));
    expect(tester.getRect(caption).right, lessThanOrEqualTo(320));
    expect(tester.getSize(caption).height, greaterThan(40));
    expect(tester.takeException(), isNull);
  });

  testWidgets('live recording bars move between samples without rebuilding the painter', (tester) async {
    final samples = <double>[];
    final sampleCount = ValueNotifier(0);
    addTearDown(sampleCount.dispose);
    await tester.pumpWidget(MaterialApp(home: Center(child: SizedBox(
      width: 160,
      height: 24,
      child: LiveVoiceWaveform(samples: samples, sampleCount: sampleCount, color: Colors.amber),
    ))));
    final paint = find.descendant(of: find.byType(LiveVoiceWaveform), matching: find.byType(CustomPaint));
    final painter = tester.widget<CustomPaint>(paint).painter;
    samples.add(100);
    sampleCount.value = 1;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    RRect barAt(double x) => RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(x, 12), width: 2.32, height: 22.08), const Radius.circular(2),
    );
    expect(paint, paints..rrect(rrect: barAt(160)));
    await tester.pump(const Duration(milliseconds: 32));
    expect(paint, paints..rrect(rrect: barAt(158)));
    expect(tester.widget<CustomPaint>(paint).painter, same(painter));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the first Back on Home during a call dismisses selection without backgrounding the app', (tester) async {
    final chat = _TestChat()..ready = true;
    final calls = _ActiveCall();
    final statuses = _TestStatuses(chat);
    final meeting = MeetingHub(chat);
    final prefs = Prefs()..locale = 'en';
    const channel = MethodChannel('talkie/ongoing');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var backgrounds = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'background') backgrounds++;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2', 'active': true});
    chat.profiles['2'] = Profile({'id': '2', 'displayName': 'Sara'});
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Session>.value(value: chat.session),
        ChangeNotifierProvider<Calls>.value(value: calls),
        ChangeNotifierProvider<Statuses>.value(value: statuses),
        ChangeNotifierProvider<MeetingHub>.value(value: meeting),
        ChangeNotifierProvider<Prefs>.value(value: prefs),
      ],
      child: const MaterialApp(home: HomeScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Sara'));
    await tester.pumpAndSettle();
    expect(tester.state<ChatsScreenState>(find.byType(ChatsScreen)).selecting, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.state<ChatsScreenState>(find.byType(ChatsScreen)).selecting, isFalse);
    expect(backgrounds, 0);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(backgrounds, 1);
  });

  testWidgets('choosing a member immediately formats just the mention in the composer', (tester) async {
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'group', 'active': true});
    chat.members['10'] = [Member('2', 'member')];
    chat.profiles['2'] = Profile({'id': '2', 'displayName': 'আরিফ রহমান', 'username': 'arif'});
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: MaterialApp(home: Scaffold(body: Composer(conversationId: '10', onCancel: () {}))),
    ));
    final editable = find.byType(EditableText);
    await tester.enterText(editable, '@আর');
    await tester.pumpAndSettle();
    await tester.tap(find.text('আরিফ রহমান'));
    await tester.pumpAndSettle();
    final controller = tester.widget<EditableText>(editable).controller;
    expect(controller.text, '@আরিফ রহমান ');
    TextSpan styled() => controller.buildTextSpan(context: tester.element(editable), withComposing: false);
    expect(styled().children!.whereType<TextSpan>().where((span) => span.style?.fontWeight == FontWeight.w700).single.text, '@আরিফ রহমান');
    await tester.enterText(editable, '${controller.text}কাল দেখা হবে');
    await tester.pumpAndSettle();
    expect(styled().children!.last.style, isNull);
    expect(styled().children!.last.toPlainText(), ' কাল দেখা হবে');

    const mention = '@আরিফ রহমান ';
    const tail = 'কাল দেখা হবে';
    const draft = '$mention$tail';
    tester.testTextInput.updateEditingValue(TextEditingValue(
      text: draft, selection: TextSelection.collapsed(offset: draft.length),
      composing: TextRange(start: mention.length, end: draft.length),
    ));
    await tester.pump();
    final parts = controller.buildTextSpan(context: tester.element(editable), withComposing: true).children!.cast<TextSpan>();
    expect(parts.singleWhere((span) => span.style?.fontWeight == FontWeight.w700).text, '@আরিফ রহমান');
    expect(parts.last.style?.decoration, TextDecoration.underline);
    expect(parts.last.text, tail);
  });

  test('only complete emoji sequences qualify for a larger message', () {
    for (final text in ['.', '!', '#', '*', '9', '©', 'বাংলা 🙂', 'OK 👍', '🏽', '🇧', '  ']) {
      expect(emojiOnlyCount(text), 0, reason: text);
    }
    expect(emojiOnlyCount('👍🏽 ❤️ 👩‍💻'), 3);
    expect(emojiOnlyCount('🇧🇩 #️⃣'), 2);
    expect(emojiOnlyCount('🙂🙂🙂🙂'), 4);
  });

  testWidgets('only emoji-only bubbles are large and transparent', (tester) async {
    final chat = _TestChat();
    final conversation = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2'});
    await tester.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en')],
      child: MaterialApp(home: Scaffold(body: Column(children: [
        for (final (index, text) in ['.', 'Hello 🙂', '👍🏽 ❤️'].indexed)
          MessageBubble(message: ChatMessage(id: '${11 + index}', conversationId: '10', senderId: '2', senderDeviceId: '3',
            kind: 'text', createdAt: '2026-12-09T10:00:00Z', body: {'text': text}),
            conversation: conversation, firstOfRun: true, lastOfRun: true, onReply: () {}, onLongPress: () {}),
      ]))),
    ));
    final bubbles = find.byType(MessageBubble);
    for (final (index, text) in ['.', 'Hello 🙂', '👍🏽 ❤️'].indexed) {
      final style = tester.widget<Text>(find.text(text)).style!;
      final box = find.descendant(of: bubbles.at(index),
        matching: find.byWidgetPredicate((widget) => widget is Container && widget.decoration is ShapeDecoration));
      final fill = (tester.widget<Container>(box).decoration! as ShapeDecoration).color;
      expect(style.fontSize, index == 2 ? 38 : 15.5);
      expect(fill == Colors.transparent, index == 2);
    }
  });

  testWidgets('tapping a quote scrolls to the original message farther up the thread', (tester) async {
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2', 'active': true});
    chat.profiles['2'] = Profile({'id': '2', 'displayName': 'Sara'});
    ChatMessage message(int id, String text, {String? replyToId}) => ChatMessage(
      id: '$id', conversationId: '10', senderId: '2', senderDeviceId: '3', kind: 'text', replyToId: replyToId,
      createdAt: '2026-12-09T10:00:00Z', body: {'text': text},
    );
    chat.threads['10'] = Thread()..loaded = true..hasMore = false..items = [
      message(11, 'Original message'),
      for (var id = 12; id < 60; id++) message(id, 'History row $id'),
      message(60, 'A longer reply should fill the bubble with its quoted preview', replyToId: '11'),
    ];
    await tester.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en')],
      child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
    ));
    Finder originalBubble() => find.byKey(const ValueKey('11'));
    expect(originalBubble(), findsNothing);
    final quote = find.ancestor(of: find.text('Original message'), matching: find.byType(InkWell)).first;
    final body = find.text('A longer reply should fill the bubble with its quoted preview');
    expect(tester.getRect(quote).left, lessThan(tester.getRect(body).left));
    expect(tester.getRect(quote).right, greaterThan(tester.getRect(body).right));
    await tester.tap(find.text('Original message'));
    await tester.pumpAndSettle();
    expect(originalBubble(), findsOneWidget);
    expect(tester.getCenter(originalBubble()).dy, inInclusiveRange(70, 525));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a group sender name and a mention open the intended profiles', (tester) async {
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'group', 'active': true});
    chat.profiles['2'] = Profile({'id': '2', 'displayName': 'Sara', 'username': 'sara'});
    chat.profiles['3'] = Profile({'id': '3', 'displayName': 'Rafi', 'username': 'rafi'});
    chat.threads['10'] = Thread()..loaded = true..items = [
      ChatMessage(id: '11', conversationId: '10', senderId: '2', senderDeviceId: '4', kind: 'text',
        createdAt: '2026-12-10T10:00:00Z', body: {'text': '@Rafi',
          'mentions': [{'start': 0, 'end': 5, 'userId': '3'}]}),
    ];
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sara'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(BottomSheet), matching: find.text('@sara')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('@Rafi', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(BottomSheet), matching: find.text('@rafi')), findsOneWidget);
  });

  testWidgets('Android voice volume check reads the media channel', (tester) async {
    const channel = MethodChannel('talkie/media');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var isMuted = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'mediaMuted');
      return isMuted;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await Media.isMediaMuted(), isTrue);
    isMuted = false;
    expect(await Media.isMediaMuted(), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test('voice playback continues through adjacent playable notes only', () {
    ChatMessage message(String id, String kind, {String? local}) => ChatMessage(
      id: id, conversationId: '10', senderId: '1', senderDeviceId: '4', kind: kind, local: local,
      createdAt: '2026-12-10T10:00:00Z', body: {'attachments': [{'mediaId': id, 'key': 'fixture'}]},
    );
    final items = [message('11', 'voice'), message('12', 'voice'), message('13', 'text'), message('14', 'voice'), message('15', 'voice', local: 'sending')];
    expect(VoicePlayback.next(items, '11')?.id, '12');
    expect(VoicePlayback.next(items, '12'), isNull);
    expect(VoicePlayback.next(items, '14'), isNull);
  });

  testWidgets('a shared video link shows its details and retains the accompanying text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const url = 'https://www.youtube.com/watch?v=jNQXAC9IVRw';
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2', 'active': true});
    chat.threads['10'] = Thread()..loaded = true..items = [
      ChatMessage(id: '11', conversationId: '10', senderId: '2', senderDeviceId: '4', kind: 'text',
        createdAt: '2026-12-10T10:00:00Z', body: {
          'text': 'See this $url',
          'linkPreview': {'url': url, 'title': 'Me at the zoo', 'description': 'A short video', 'video': true},
        }),
    ];
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Me at the zoo'), findsOneWidget);
    expect(find.text('A short video'), findsOneWidget);
    expect(find.text('YouTube'), findsOneWidget);
    expect(find.text('See this $url', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow chat attachment sheet offers Gallery, Camera, Poll and Document', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2', 'active': true});
    chat.threads['10'] = Thread()..loaded = true;
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Attach'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final sheet = find.byType(BottomSheet);
    Finder item(String label) => find.descendant(of: sheet, matching: find.text(label));
    final labels = find.descendant(of: sheet, matching: find.byType(Text));
    expect(tester.widgetList<Text>(labels).map((label) => label.data), ['Gallery', 'Camera', 'Poll', 'Document']);
    expect(tester.getTopLeft(item('Gallery')).dy, tester.getTopLeft(item('Document')).dy);
    await tester.tap(item('Poll'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Question'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every PDF chosen from the document picker reaches the attachment batch', (tester) async {
    final previousPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _MultiPdfPicker();
    addTearDown(() => FilePickerPlatform.instance = previousPicker);
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2', 'active': true});
    chat.threads['10'] = Thread()..loaded = true;
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Attach'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Document'));
    await tester.pumpAndSettle();
    expect(find.text('notes.pdf'), findsOneWidget);
    expect(find.text('slides.pdf'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('Send')));
    await tester.pumpAndSettle();
    expect(chat.attachmentBatches.single.map((item) => item['name']), ['notes.pdf', 'slides.pdf']);
    expect(chat.attachmentBatches.single.every((item) => item['mime'] == 'application/pdf'), isTrue);
  });

  testWidgets('poll details show voters per option and update while open', (tester) async {
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'group', 'active': true});
    chat.profileResults['3'] = Profile({'id': '3', 'displayName': 'Nadia'});
    final poll = ChatMessage(id: '11', conversationId: '10', senderId: '1', senderDeviceId: '4',
      kind: 'poll', createdAt: '2026-12-09T10:00:00Z',
      body: {'poll': {'question': 'Which day works?', 'options': ['Friday', 'Saturday', 'Sunday'], 'multiple': true}},
      pollVotes: [MapEntry(0, ['1', '3']), MapEntry(1, ['3']), MapEntry(9, ['8'])],
    );
    chat.threads['10'] = Thread()..loaded = true..items = [poll];
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: MaterialApp(theme: buildTheme(Brightness.dark, bangla: false),
        home: const ThreadScreen(conversationId: '10')),
    ));
    await tester.pumpAndSettle();
    final card = tester.widget<Material>(find.descendant(of: find.byType(PollView), matching: find.byType(Material)).first);
    expect((card.shape! as RoundedRectangleBorder).side, BorderSide.none);
    final bubble = tester.widgetList<Container>(find.ancestor(of: find.byType(PollView), matching: find.byType(Container)))
        .map((widget) => widget.decoration).whereType<ShapeDecoration>().first;
    expect(bubble.color, card.color);
    await tester.tap(find.text('Saturday'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saturday'));
    await tester.pumpAndSettle();
    expect(chat.pollSelections, [[0, 1], [0]]);
    await tester.tap(find.text('View votes'));
    await tester.pumpAndSettle();
    expect(find.text('Poll details'), findsOneWidget);
    expect(find.text('2 people voted'), findsOneWidget);
    expect(find.text('2 votes'), findsOneWidget);
    expect(find.text('1 vote'), findsOneWidget);
    expect(find.text('0 votes'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
    expect(find.text('Nadia'), findsNWidgets(2));
    expect(chat.loadedProfileIds, isNot(contains('8')));

    poll.pollVotes = [MapEntry(0, ['1'])];
    chat.replaceMessages('10', [poll]);
    await tester.pumpAndSettle();
    expect(find.text('1 person voted'), findsOneWidget);
    expect(find.text('Nadia'), findsNothing);
    await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.byTooltip('Close')));
    await tester.pumpAndSettle();
    expect(find.text('View votes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the creator can edit an unvoted poll from the message menu', (tester) async {
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'group', 'active': true});
    final poll = ChatMessage(id: '11', conversationId: '10', senderId: '1', senderDeviceId: '4',
      kind: 'poll', createdAt: '2026-12-09T10:00:00Z',
      body: {'poll': {'question': 'What time?', 'options': ['Morning', 'Evening'], 'multiple': false}},
    );
    chat.threads['10'] = Thread()..loaded = true..items = [poll];
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: MaterialApp(theme: buildTheme(Brightness.light, bangla: false), home: const ThreadScreen(conversationId: '10')),
    ));
    await tester.pumpAndSettle();

    Future<void> openActions(Finder question) async {
      await tester.longPress(question);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
    }

    await openActions(find.text('What time?'));
    await tester.tap(find.text('Edit poll'));
    await tester.pumpAndSettle();
    final questionField = find.widgetWithText(TextField, 'Question');
    expect(tester.widget<TextField>(questionField).controller?.text, 'What time?');
    await tester.enterText(questionField, 'When should we meet?');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.text('When should we meet?'), findsOneWidget);

    poll.pollVotes = [const MapEntry(0, ['2'])];
    chat.replaceMessages('10', [poll]);
    await tester.pumpAndSettle();
    await openActions(find.text('When should we meet?'));
    expect(find.text('Edit poll'), findsNothing);
  });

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
      final message = ChatMessage(id: '11', conversationId: '10', senderId: group ? '2' : '1', senderDeviceId: '4',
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
      final badge = find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == 'See reactions',
      );
      final target = tester.getRect(badge);
      final pill = tester.getRect(find.descendant(of: badge, matching: find.byType(DecoratedBox)));
      final bubble = tester.getRect(find.ancestor(of: find.text('OK'), matching: find.byWidgetPredicate(
        (widget) => widget is Container && widget.decoration is ShapeDecoration,
      )));
      expect(bubble.bottom - pill.top, closeTo(5, 0.1));
      expect(pill.bottom, greaterThan(bubble.bottom));
      expect(target.height, greaterThanOrEqualTo(36));
      await tester.tapAt(group ? Offset(pill.center.dx, bubble.bottom - 2) : target.bottomCenter - const Offset(0, 3));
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
    final message = find.byWidgetPredicate((widget) => widget is Text && widget.textSpan?.toPlainText().startsWith('বাংলা যুক্তাক্ষর') == true);
    final widget = tester.widget<Text>(message);
    final span = widget.textSpan! as TextSpan;
    expect(widget.style?.fontWeight, FontWeight.w400);
    expect(widget.style?.letterSpacing, 0);
    expect(widget.style?.color, Colors.white);
    final parts = span.children!;
    expect(parts.whereType<TextSpan>().map((part) => part.text), ['বাংলা যুক্তাক্ষর @নামি, a@নাম, ', '@নাম', ', ', ' ও ']);
    final other = parts[1] as TextSpan;
    expect(other.style?.fontWeight, FontWeight.w700);
    expect(other.style?.color, isNot(widget.style?.color));
    expect(other.style?.background, isNull);
    final badges = parts.whereType<WidgetSpan>().map((part) {
      final child = part.child;
      return (child is GestureDetector ? child.child : child) as DecoratedBox;
    });
    expect(badges.map((badge) => (((badge.child as Padding).child) as Text).data), ['@আমার নাম', '@ALL']);
    for (final badge in badges) {
      final decoration = badge.decoration as BoxDecoration;
      expect(decoration.color?.toARGB32(), 0xff493612);
      expect(decoration.borderRadius, BorderRadius.circular(99));
      expect(((badge.child as Padding).child as Text).style?.fontWeight, FontWeight.w700);
    }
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

  testWidgets('a media run starts with one clip that includes the picture corner', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2'});
    chat.threads['10'] = Thread()..loaded = true..items = [
      for (final (id, sender, minute) in [('11', '2', '00'), ('12', '2', '01'), ('13', '2', '10'), ('14', '1', '11')])
        ChatMessage(id: id, conversationId: '10', senderId: sender, senderDeviceId: '3',
          kind: 'image', createdAt: '2026-12-03T10:$minute:00Z',
          body: {'attachments': [
            {'mediaId': 'local-$id', 'width': 1.8, 'height': 1},
            if (id == '14') {'mediaId': 'local-$id-second'},
          ]},
        ),
    ];
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
    ));
    await tester.pumpAndSettle();
    Finder bubble(String id) => find.byWidgetPredicate((w) => w is MessageBubble && w.message.id == id);
    Finder clip(String id) => find.descendant(of: bubble(id), matching: find.byType(ClipPath));
    expect(bubble('12'), findsOneWidget);
    expect(clip('12'), findsNothing);
    for (final (id, mine) in [('13', false), ('14', true)]) {
      final widget = tester.widget<ClipPath>(clip(id));
      final size = tester.getSize(clip(id));
      final cornerX = mine ? size.width - 3 : 3.0;
      final bodyX = mine ? size.width - 8 : 8.0;
      final shape = widget.clipper!.getClip(size);
      expect(shape.contains(Offset(cornerX, 2)), isTrue);
      expect(shape.contains(Offset(cornerX, 16)), isFalse);
      expect(shape.contains(Offset(bodyX, 16)), isTrue);
    }
    final album = find.descendant(of: clip('14'), matching: find.byType(PhotoAlbum));
    expect(tester.widget<PhotoAlbum>(album).radius, 0);
    expect(tester.takeException(), isNull);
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
    final bounds = tester.getRect(find.byKey(const ValueKey('media-viewer-viewport')));
    expect(bounds.top, 24);
    expect(bounds.right, 692);
    expect(bounds.bottom, 312);
    expect(tester.takeException(), isNull);
  });

  testWidgets('media viewer opens the tapped album item, replies to it, swipes, and dismisses down', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 760);
    addTearDown(tester.view.reset);
    final chat = _TestChat();
    chat.conversations['10'] = Conversation({'id': '10', 'kind': 'direct', 'peerId': '2'});
    chat.profiles['2'] = Profile({'id': '2', 'displayName': 'Nadia'});
    final album = ChatMessage(id: '11', conversationId: '10', senderId: '2', senderDeviceId: '3',
      kind: 'image', createdAt: '2026-12-09T10:00:00Z', body: {'attachments': [
        {'mediaId': '31', 'name': 'first.jpg', 'key': 'ready'},
        {'mediaId': '32', 'name': 'second.jpg', 'key': 'ready'},
      ]},
    );
    final next = ChatMessage(id: '12', conversationId: '10', senderId: '1', senderDeviceId: '3',
      kind: 'image', createdAt: '2026-12-09T10:01:00Z', body: {'attachments': [
        {'mediaId': '33', 'name': 'next.jpg', 'key': 'ready'},
      ]},
    );
    chat.threads['10'] = Thread()..loaded = true..items = [album, next];
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Chat>.value(value: chat),
        ChangeNotifierProvider<Prefs>.value(value: Prefs()..locale = 'en'),
      ],
      child: const MaterialApp(home: ThreadScreen(conversationId: '10')),
    ));
    await tester.pumpAndSettle();
    final second = find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey && key.value == '32';
    });
    await tester.tap(second);
    await tester.pumpAndSettle();
    MediaViewer viewer() => tester.widget<MediaViewer>(find.byType(MediaViewer));
    expect(viewer().attachment['mediaId'], '32');
    expect(viewer().title, 'Nadia');
    expect(find.byTooltip('Media details'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Reply'), 'This one works');
    await tester.pump();
    await tester.tap(find.byTooltip('Send reply'));
    await tester.pumpAndSettle();
    expect(chat.sentReplies, [('This one works', '11', '32')]);
    final viewport = find.byKey(const ValueKey('media-viewer-viewport'));
    await tester.drag(viewport, const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(viewer().attachment['mediaId'], '33');
    await tester.drag(viewport, const Offset(150, 0));
    await tester.pumpAndSettle();
    expect(viewer().attachment['mediaId'], '32');
    await tester.drag(viewport, const Offset(0, 90));
    await tester.pumpAndSettle();
    expect(find.byType(MediaViewer), findsOneWidget);
    await tester.dragFrom(tester.getTopLeft(viewport) + const Offset(180, 145), const Offset(0, 390));
    await tester.pumpAndSettle();
    expect(find.byType(MediaViewer), findsNothing);
    expect(find.byType(ThreadScreen), findsOneWidget);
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
    expect(tester.getCenter(find.byTooltip('Download')).dx, greaterThan(tester.getCenter(find.text('notes.pdf')).dx));
    final openArea = find.ancestor(of: find.text('notes.pdf'), matching: find.byType(InkWell));
    expect(openArea, findsOneWidget);
    expect(find.descendant(of: openArea, matching: find.byTooltip('Download')), findsNothing);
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
