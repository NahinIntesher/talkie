import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../core/api.dart';
import '../core/chat_bubbles.dart';
import '../core/prefs.dart';
import '../core/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'new_chat.dart';
import 'thread.dart';

class FloatingChatApp extends StatefulWidget {
  const FloatingChatApp({super.key, required this.prefs, required this.route});
  final Prefs prefs;
  final String route;

  @override
  State<FloatingChatApp> createState() => _FloatingChatAppState();
}

class _FloatingChatAppState extends State<FloatingChatApp>
    with WidgetsBindingObserver {
  static const _storage = FlutterSecureStorage();
  late final Session _session = Session(expectedDevice: _device);
  Chat? _chat;
  String? _device;
  String? _conversation;
  bool _loading = true;
  List<({String id, String title, Uint8List? photo})> _heads = [];
  bool get _head => widget.route.endsWith('/head');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final parts = widget.route.split('/');
    if ((parts.length == 4 || _head && parts.length == 5) &&
        validBubbleId(parts[2]) &&
        validBubbleId(parts[3])) {
      _device = parts[2];
      _conversation = parts[3];
    }
    _session.addListener(_sessionChanged);
    unawaited(_load());
  }

  Future<bool> _ownsDevice() async {
    if (_device == null) return false;
    if (_head) {
      final status = await chatHeadStatus(_device);
      if (!status.enabled || !status.permission) return false;
    } else if (!(await bubbleStatus(_device)).enabled) {
      return false;
    }
    final stored = await _storage.read(key: 'talkie.device');
    return stored != null && jsonDecode(stored)['deviceId'] == _device;
  }

  Future<void> _load() async {
    try {
      if (await _ownsDevice()) {
        await _session.restore();
        if (!mounted) return;
        if (_session.status == SessionStatus.signedIn &&
            _session.deviceId == _device &&
            api.accessToken != null &&
            await _ownsDevice() &&
            mounted) {
          final chat = _chat = Chat(_session);
          unawaited(chat.start(loadList: false));
          if (_head) await _refreshHeads();
        }
      }
    } catch (_) {
      // Use the retry view when secure storage, authentication, or the network is unavailable.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _refreshHeads() async {
    final raw = await bubbleChannel.invokeListMethod<Object?>('headList', {'device': _device}).catchError((Object _) => null);
    if (!mounted || raw == null) return;
    setState(() => _heads = [
      for (final item in raw.whereType<Map>())
        if (item case {'id': final String id, 'title': final String title})
          (id: id, title: title, photo: item['photo'] as Uint8List?),
    ]);
  }

  Future<void> _switchHead(String id) async {
    if (!mounted) return;
    final selected = await bubbleChannel.invokeMethod<bool>('selectHead', {'device': _device, 'conversation': id}).catchError((Object _) => false);
    if (!mounted) return;
    if (selected != true) {
      await _refreshHeads();
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _conversation = id);
    await _refreshHeads();
  }

  Future<void> _addHead(BuildContext context, Chat chat) async {
    final id = await Navigator.of(context).push<String>(MaterialPageRoute(
      builder: (_) => ChangeNotifierProvider.value(
        value: chat,
        child: const NewChatScreen(returnConversation: true),
      ),
    ));
    if (id == null || !mounted) return;
    final conversation = chat.conversations[id];
    if (conversation == null) return;
    final shown = await showChatHead(device: _device, conversation: id, title: chat.titleOf(conversation), unread: false);
    if (shown) await _switchHead(id);
  }

  Widget _headPanel(BuildContext context, Chat chat) {
    final p = context.palette;
    final t = widget.prefs.t;
    final current = _conversation!;
    final entries = {for (final head in _heads) head.id: head};
    entries.putIfAbsent(current, () => (id: current, title: t('চ্যাট', 'Chat'), photo: null));
    Widget avatar(String id, String name, Uint8List? photo) {
      final conversation = chat.conversations[id];
      final url = conversation == null ? null : chat.avatarOf(conversation);
      return photo != null && url == null
          ? ClipOval(child: Image.memory(photo, width: 40, height: 40, fit: BoxFit.cover, gaplessPlayback: true))
          : Avatar(name: name, url: url, size: 40);
    }
    return Material(type: MaterialType.transparency, child: SafeArea(
      child: Column(children: [
        SizedBox(height: 62, child: Row(children: [
          Expanded(child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            children: [
              for (final entry in entries.entries)
                Padding(padding: const EdgeInsets.only(right: 6), child: Tooltip(
                  message: entry.value.title,
                  child: Semantics(
                    button: true, selected: entry.key == current,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: entry.key == current ? SystemNavigator.pop : () => _switchHead(entry.key),
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(shape: BoxShape.circle, color: p.surface,
                          border: Border.all(color: entry.key == current ? p.brand : p.border, width: 2)),
                        child: avatar(entry.key, entry.value.title, entry.value.photo),
                      ),
                    ),
                  ),
                )),
              Material(color: p.brandSoft, shape: const CircleBorder(), child: IconButton(
                tooltip: t('চ্যাট যোগ করুন', 'Add a chat'),
                icon: Icon(Icons.add, color: p.brand),
                onPressed: () => _addHead(context, chat),
              )),
            ],
          )),
          Material(color: p.surface, shape: const CircleBorder(), child: IconButton(
            tooltip: t('ছোট করুন', 'Collapse chat head'),
            icon: Icon(Icons.keyboard_arrow_down, color: p.text),
            onPressed: SystemNavigator.pop,
          )),
        ])),
        Expanded(child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: ThreadScreen(key: ValueKey(current), conversationId: current, floating: true),
        )),
      ]),
    ));
  }

  void _sessionChanged() {
    if (_chat != null && _session.status == SessionStatus.signedOut) {
      _closeThread();
    }
  }

  void _closeThread() {
    final previous = _chat;
    if (previous == null || !mounted) return;
    previous.stop();
    setState(() => _chat = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final chat = _chat;
    if (chat == null) return;
    chat.appVisible = false;
    if (state == AppLifecycleState.resumed) {
      unawaited(() async {
        if (await _ownsDevice().catchError((Object _) => false) &&
            mounted && _chat == chat) {
          chat.resumed();
          if (_head) unawaited(_refreshHeads());
        } else if (mounted && _chat == chat) {
          _closeThread();
        }
      }());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_sessionChanged);
    _chat?.dispose();
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = widget.prefs;
    final chat = _chat;
    return ChangeNotifierProvider.value(
      value: prefs,
      child: MaterialApp(
        initialRoute: '/',
        title: 'Talkie',
        debugShowCheckedModeBanner: false,
        themeMode: prefs.theme,
        theme: buildTheme(Brightness.light, bangla: prefs.bn),
        darkTheme: buildTheme(Brightness.dark, bangla: prefs.bn),
        home: chat == null
            ? Scaffold(
                body: Center(
                  child: _loading
                      ? const CircularProgressIndicator()
                      : Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(prefs.t('চ্যাট খোলা যায়নি', 'Couldn’t open this chat')),
                          const SizedBox(height: 12),
                          FilledButton(
                          onPressed: () {
                            setState(() => _loading = true);
                            unawaited(_load());
                          },
                          child: Text(prefs.t('আবার চেষ্টা করুন', 'Try again')),
                          ),
                        ]),
                ),
              )
            : MultiProvider(
                providers: [
                  ChangeNotifierProvider.value(value: _session),
                  ChangeNotifierProvider.value(value: chat),
                ],
                child: _head ? Consumer<Chat>(builder: (context, chat, _) => _headPanel(context, chat)) : ThreadScreen(
                  conversationId: _conversation!,
                  floating: true,
                ),
              ),
      ),
    );
  }
}
