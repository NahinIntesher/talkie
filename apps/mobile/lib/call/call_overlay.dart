import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../chat/models.dart';
import '../core/config.dart';
import '../core/prefs.dart';
import '../meet/meet_screen.dart';
import '../meet/meeting.dart';
import '../ui/chat_theme.dart';
import '../ui/format.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../screens/thread.dart';
import 'audio_output.dart';
import 'screen_view.dart';
import 'calls.dart';

/// Sits above every screen: the incoming-call card and the full-screen call.
class CallOverlay extends StatefulWidget {
  const CallOverlay({super.key, required this.child, required this.navigator});
  final Widget child;
  final GlobalKey<NavigatorState> navigator;
  static const native = MethodChannel('talkie/ongoing');
  @override
  State<CallOverlay> createState() => _CallOverlayState();
}

class _CallOverlayState extends State<CallOverlay> with WidgetsBindingObserver {
  Route<void>? route;
  Route<void>? ringRoute;

  /// The incoming call sent away with Back: it keeps ringing, as a slim banner over the app (like WhatsApp).
  String? collapsedIncoming;
  Map<String, dynamic>? notice;
  bool? callWindow;
  bool? keepAwake;
  bool pip = false;
  bool onScreen = true;
  String? pendingOpen;
  String pendingAction = 'open';

  bool get android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (android) {
      // Declined from the notification while Talkie was not running: tell the server now.
      unawaited(CallOverlay.native.invokeMethod<String>('takeDeclined').then((id) {
        if (id != null && mounted) unawaited(context.read<Calls>().decline({'id': id}));
      }).catchError((Object _) {}));
      unawaited(
        CallOverlay.native.invokeMethod<Object?>('takeOpen').then((open) {
          if (!mounted || open is! Map) return;
          final id = open['id'];
          if (id is! String) return;
          setState(() {
            pendingOpen = id;
            pendingAction = open['action'] == 'answer' ? 'answer' : 'open';
          });
          if (id.startsWith('incoming:')) unawaited(context.read<Calls>().checkIncoming());
        }).catchError((Object _) {}),
      );
      CallOverlay.native.setMethodCallHandler((event) async {
        if (!mounted) return;
        if (event.method == 'pip') {
          setState(() => pip = event.arguments == true);
          return;
        }
        final calls = context.read<Calls>();
        final hub = context.read<MeetingHub>();
        final m = hub.current;
        final target = event.arguments;
        if (target is String && target.startsWith('incoming:')) {
          final id = target.substring('incoming:'.length);
          if (event.method == 'decline') {
            await calls.decline(calls.incoming?['id'] == id ? null : {'id': id});
            return;
          }
          if (calls.incoming?['id'] != id) await calls.checkIncoming();
          if (!mounted || calls.incoming?['id'] != id) return;
          if (event.method == 'answer') {
            await _answer(calls);
          } else if (mounted) {
            setState(() => collapsedIncoming = null);
          }
          return;
        }
        if (event.arguments == 'call:${calls.info?['id']}' &&
            calls.info != null) {
          if (event.method == 'open') calls.showCall(false);
          if (event.method == 'end') await calls.hangUp();
          if (event.method == 'mute') await calls.toggleMic();
        } else if (m != null && event.arguments == 'meet:${m.code}') {
          if (event.method == 'open' && widget.navigator.currentState != null) {
            unawaited(hub.open(widget.navigator.currentState!, m.code));
          }
          if (event.method == 'end') await m.leave();
          if (event.method == 'mute') await m.toggleMic();
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    // "inactive" (the shade pulled down, a dialog) still counts as on screen.
    final visible = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    if (visible != onScreen) setState(() => onScreen = visible);
    if (state == AppLifecycleState.resumed) {
      setState(() { notice = null; keepAwake = null; });
      unawaited(context.read<Calls>().checkIncoming());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (android) {
      CallOverlay.native.setMethodCallHandler(null);
      unawaited(CallOverlay.native.invokeMethod<void>('stop'));
      unawaited(CallOverlay.native.invokeMethod<void>('keepAwake', false).catchError((Object _) {}));
    }
    super.dispose();
  }

  Future<void> _answer(Calls calls) async {
    final call = calls.incoming;
    if (call == null) return;
    final error = await calls.accept(call['media'] == 'video');
    if (error != null && mounted) showMessage(context, error, error: true);
  }

  void synchronize(Calls calls, MeetingHub hub, Map<String, dynamic>? next, {required bool ringFull}) {
    final nav = widget.navigator.currentState;
    if (nav == null) return;
    if (pendingOpen != null &&
        calls.recoverable != null &&
        pendingOpen == 'call:${calls.recoverable!['id']}') {
      pendingOpen = null;
      unawaited(calls.resume());
    }
    if (pendingOpen != null && calls.incoming != null && pendingOpen == 'incoming:${calls.incoming!['id']}') {
      final answer = pendingAction == 'answer';
      pendingOpen = null;
      pendingAction = 'open';
      if (collapsedIncoming != null) setState(() => collapsedIncoming = null);
      if (answer) unawaited(_answer(calls));
    }
    if (calls.incoming == null && collapsedIncoming != null) collapsedIncoming = null;
    // Full screen as its own route: Back returns to the app and the call keeps ringing in a banner.
    if (ringFull && ringRoute == null) {
      final page = PageRouteBuilder<void>(
        opaque: true,
        pageBuilder: (_, _, _) => const _IncomingScreen(),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
      );
      ringRoute = page;
      final id = calls.incoming?['id'] as String?;
      unawaited(
        nav.push(page).then((_) {
          if (!mounted || ringRoute != page) return;
          ringRoute = null;
          if (context.read<Calls>().incoming?['id'] == id) setState(() => collapsedIncoming = id);
        }),
      );
    } else if (!ringFull && ringRoute != null) {
      final old = ringRoute!;
      ringRoute = null;
      if (old.isActive) nav.removeRoute(old);
    }
    final showOnLock = ringFull || calls.phase != null && !calls.minimized;
    if (android && callWindow != showOnLock) {
      callWindow = showOnLock;
      unawaited(CallOverlay.native.invokeMethod<void>('callWindow', showOnLock).catchError((Object _) {}));
    }
    // The screen stays on for the whole call or meeting; the power button still locks it.
    final awake = calls.phase != null && calls.phase != CallPhase.ended || hub.current?.room != null;
    if (android && keepAwake != awake) {
      keepAwake = awake;
      unawaited(CallOverlay.native.invokeMethod<void>('keepAwake', awake).catchError((Object _) {
        if (keepAwake == awake) keepAwake = null;
      }));
    }
    if (calls.phase != null && !calls.minimized && route == null) {
      final page = MaterialPageRoute<void>(builder: (_) => const _CallScreen());
      route = page;
      unawaited(
        nav.push(page).then((_) {
          if (!mounted || route != page) return;
          route = null;
          if (calls.phase != null) calls.showCall(true);
        }),
      );
    } else if ((calls.phase == null || calls.minimized) && route != null) {
      final old = route!;
      route = null;
      if (old.isActive) nav.removeRoute(old);
    }
    if (android && !mapEquals(notice, next)) {
      notice = next;
      unawaited(
        CallOverlay.native
            .invokeMethod<void>(next == null ? 'stop' : 'update', next)
            .catchError((Object error) {
              if (mounted && identical(notice, next)) notice = null;
              debugPrint('Ongoing call notification: $error');
            }),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final calls = context.watch<Calls>();
    final hub = context.watch<MeetingHub>();
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final call = calls.info ?? calls.recoverable;
    final m = hub.current;
    final meeting = m?.phase == MeetPhase.inRoom;
    final active =
        calls.info != null &&
        calls.phase != null &&
        calls.phase != CallPhase.ended;
    final restore = calls.recoverable != null && calls.phase == null;
    final name = call != null
        ? _peerName(chat, call)
        : ((m?.meeting?['title'] as String?)?.isNotEmpty == true
              ? m!.meeting!['title'] as String
              : m?.code ?? '');
    final mic = active ? calls.micOn : m?.micOn == true;
    final video = active ? (call!['media'] == 'video' || calls.camOn) : meeting;
    final status = active
        ? switch (calls.phase) {
            CallPhase.outgoing => t('রিং হচ্ছে…', 'Ringing…'),
            CallPhase.reconnecting => t('আবার সংযোগ হচ্ছে…', 'Reconnecting…'),
            CallPhase.connecting => t('সংযোগ হচ্ছে…', 'Connecting…'),
            _ => t('চলমান কল', 'Ongoing call'),
          }
        : meeting
        ? t('চলমান মিটিং', 'In a meeting')
        : t('আবার যোগ দিন', 'Rejoin call');
    final since = active ? calls.startedAt : m?.startedAt;
    final ringing = calls.incoming;
    final showRing = ringing != null && calls.phase == null && !pip && !meeting;
    final ringFull = showRing && collapsedIncoming != ringing['id'];
    final data = active || meeting
        ? <String, dynamic>{
            'id': active ? 'call:${call!['id']}' : 'meet:${m!.code}',
            'title': name.isEmpty || name == '…' ? 'Talkie' : name,
            'status': status,
            'channel': t('চলমান কল', 'Ongoing calls'),
            'since': since?.millisecondsSinceEpoch ?? 0,
            'camera': active ? calls.camOn : m!.camOn,
            'video': video,
            'pip': video && (active ? !calls.minimized : hub.visible),
            'muteLabel': mic ? t('মিউট', 'Mute') : t('আনমিউট', 'Unmute'),
            'mediaActive': true,
            // The other person's photo on the ongoing-call notification (initials when there is none).
            if (active && _peerAvatar(chat, call!) != null) 'avatarUrl': Config.asset(_peerAvatar(chat, call)!),
            'origin': Config.origin,
            // The caller hears a ringback tone until someone answers (also with the app in the background).
            if (active && calls.phase == CallPhase.outgoing) 'tone': 'outgoing',
            if (active && calls.phase == CallPhase.outgoing) 'ringUntil': calls.ringbackUntil,
          }
        : ringing != null && !meeting
        ? <String, dynamic>{
            // The phone's own ringtone, kept ringing by the service when the app goes to the background.
            'id': 'incoming:${ringing['id']}',
            'title': () {
              final caller = _peerName(chat, ringing);
              return caller.isEmpty || caller == '…' ? 'Talkie' : caller;
            }(),
            'status': ringing['media'] == 'video'
                ? t('ভিডিও কল আসছে', 'Incoming video call')
                : t('ভয়েস কল আসছে', 'Incoming voice call'),
            'channel': t('চলমান কল', 'Ongoing calls'),
            'since': 0,
            'video': ringing['media'] == 'video',
            'incoming': true,
            // Talkie is on screen showing the call: no notification banner on top of it.
            'quiet': onScreen,
            'tone': 'incoming',
            'ringUntil': callRingDeadline(ringing),
            if (_peerAvatar(chat, ringing) != null) 'avatarUrl': Config.asset(_peerAvatar(chat, ringing)!),
            'origin': Config.origin,
            'missedText': ringing['media'] == 'video' ? t('মিসড ভিডিও কল', 'Missed video call') : t('মিসড ভয়েস কল', 'Missed voice call'),
          }
        : null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) synchronize(calls, hub, data, ringFull: ringFull);
    });
    final small =
        !pip &&
        (active && calls.minimized || restore || meeting && !hub.visible);
    return Stack(
      children: [
        Column(
          children: [
            if (small)
              Material(
                color: const Color(0xff12483d),
                child: SafeArea(
                  bottom: false,
                  child: InkWell(
                    onTap: () async {
                      if (restore) {
                        final error = await calls.resume();
                        if (error != null && context.mounted) {
                          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(error)));
                        }
                      } else if (active) {
                        calls.showCall(false);
                      } else if (m != null) {
                        await hub.open(widget.navigator.currentState!, m.code);
                      }
                    },
                    child: SizedBox(
                      height: 40,
                      child: Row(children: [
                        const SizedBox(width: 14),
                        Icon(video ? LucideIcons.video : LucideIcons.phone, size: 16, color: Colors.white),
                        const SizedBox(width: 10),
                        Expanded(
                          child: since == null || restore
                              ? Text('$name · $status', maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13.5))
                              : StreamBuilder<int>(
                                  stream: Stream.periodic(const Duration(seconds: 1), (i) => i),
                                  builder: (_, _) => Text(
                                    '$name · ${digits(duration(DateTime.now().difference(since).inMilliseconds), prefs)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13.5),
                                  ),
                                ),
                        ),
                        if (active && !restore)
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: mic ? t('মিউট', 'Mute') : t('আনমিউট', 'Unmute'),
                            icon: Icon(mic ? LucideIcons.mic : LucideIcons.micOff, size: 18, color: Colors.white),
                            onPressed: calls.toggleMic,
                          ),
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Material(
                            color: const Color(0xFFE5484D),
                            shape: const StadiumBorder(),
                            child: InkWell(
                              customBorder: const StadiumBorder(),
                              onTap: () => meeting ? m!.leave() : calls.hangUp(),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                                child: Icon(restore ? LucideIcons.x : LucideIcons.phoneOff, size: 16, color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            Expanded(child: small ? MediaQuery.removePadding(context: context, removeTop: true, child: widget.child) : widget.child),
          ],
        ),
        if (showRing && !ringFull)
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: _IncomingBanner(onExpand: () => setState(() => collapsedIncoming = null)),
          ),
        // Only while a call or meeting is still connected: an ended one must not leave a dark card over the app.
        if (pip && (active ? calls.room : m?.room) != null)
          Positioned.fill(
            child: _Picture(room: active ? calls.room : m?.room, name: name),
          ),
      ],
    );
  }
}

/// The ringing call after Back: a heads-up card with Decline and Accept; tap it to see the full screen again.
class _IncomingBanner extends StatelessWidget {
  const _IncomingBanner({required this.onExpand});
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final calls = context.watch<Calls>();
    final chat = context.watch<Chat>();
    final t = context.watch<Prefs>().t;
    final p = context.palette;
    final call = calls.incoming;
    if (call == null) return const SizedBox.shrink();
    final video = call['media'] == 'video';
    final name = _peerName(chat, call);
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
        child: Material(
          color: const Color(0xFF111B21),
          elevation: 12,
          shadowColor: Colors.black54,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onExpand,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              child: Row(children: [
                Avatar(name: name, url: _peerAvatar(chat, call), size: 46),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16)),
                    const SizedBox(height: 2),
                    Row(children: [
                      Icon(video ? LucideIcons.video : LucideIcons.phone, size: 13, color: Colors.white60),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          video ? t('ভিডিও কল আসছে', 'Incoming video call') : t('ভয়েস কল আসছে', 'Incoming voice call'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white60, fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                      ),
                    ]),
                  ]),
                ),
                const SizedBox(width: 8),
                _RoundButton(icon: LucideIcons.phoneOff, color: p.danger, size: 44, onTap: () => calls.decline()),
                const SizedBox(width: 10),
                _RoundButton(
                  icon: video ? LucideIcons.video : LucideIcons.phone,
                  color: p.success,
                  size: 44,
                  onTap: () async {
                    final error = await calls.accept(video);
                    if (error != null && context.mounted) showMessage(context, error, error: true);
                  },
                ),
              ]),
            ),
          ),
        ),
      ).animate().slideY(begin: -1, end: 0, duration: 320.ms, curve: Curves.easeOutCubic),
    );
  }
}

class _IncomingScreen extends StatelessWidget {
  const _IncomingScreen();

  @override
  Widget build(BuildContext context) {
    final calls = context.watch<Calls>();
    final chat = context.watch<Chat>();
    final call = calls.incoming;
    if (call == null) return const ColoredBox(color: Color(0xFF111B21));
    final video = call['media'] == 'video';
    final p = context.palette;
    final t = context.watch<Prefs>().t;
    final name = _peerName(chat, call);
    Future<void> answer() async {
      final error = await calls.accept(video);
      if (error != null && context.mounted) showMessage(context, error, error: true);
    }
    Widget action(IconData icon, Color color, String label, VoidCallback onTap) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _RoundButton(icon: icon, color: color, size: 68, onTap: onTap),
        const SizedBox(height: 10),
        Text(label, style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
      ],
    );
    void minimise() => Navigator.maybePop(context);
    return Material(
      color: const Color(0xFF0B141A),
      child: Stack(fit: StackFit.expand, children: [
        CallBackdrop(conversationId: call['conversationId'] as String?),
        SafeArea(child: Column(children: [
          Align(
            alignment: Alignment.topLeft,
            child: IconButton(
              tooltip: t('ছোট করুন', 'Minimise'),
              color: Colors.white,
              icon: const Icon(Icons.keyboard_arrow_down),
              onPressed: minimise,
            ),
          ),
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            const Icon(LucideIcons.lock, size: 13, color: Colors.white60),
            const SizedBox(width: 6),
            Text(
              video ? t('Talkie ভিডিও কল', 'Talkie video call') : t('Talkie ভয়েস কল', 'Talkie voice call'),
              style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600),
            ),
          ]),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
          ),
          const Spacer(),
          Avatar(name: name, url: _peerAvatar(chat, call), size: 132)
              .animate(onPlay: (c) => c.repeat(reverse: true))
              .scale(begin: const Offset(1, 1), end: const Offset(1.05, 1.05), duration: 900.ms, curve: Curves.easeInOut),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 0, 32, 40),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              action(LucideIcons.phoneOff, p.danger, t('কেটে দিন', 'Decline'), () => calls.decline()),
              action(video ? LucideIcons.video : LucideIcons.phone, p.success, t('ধরুন', 'Accept'), answer),
            ]),
          ),
        ])),
      ]),
    );
  }
}

class _Picture extends StatelessWidget {
  const _Picture({required this.room, required this.name});
  final Room? room;
  final String name;
  @override
  Widget build(BuildContext context) {
    final track = room?.remoteParticipants.values
        .expand((p) => p.videoTrackPublications)
        .where((p) => p.subscribed && !p.muted && p.track != null)
        .firstOrNull
        ?.track;
    return Material(
      color: const Color(0xFF111B21),
      child: track != null
          ? VideoTrackRenderer(track, fit: VideoViewFit.contain)
          : Center(child: Avatar(name: name, size: 44)),
    );
  }
}

String _peerName(Chat chat, Json call) {
  final me = chat.me;
  final others = ((call['participants'] as List).cast<Json>())
      .map((p) => p['userId'] as String)
      .where((id) => id != me)
      .toList();
  final conversation = chat.conversations[call['conversationId']];
  if (conversation != null && conversation.isGroup) {
    return chat.titleOf(conversation);
  }
  return others.isEmpty ? '…' : chat.nameOf(others.first);
}

String? _peerAvatar(Chat chat, Json call) {
  final conversation = chat.conversations[call['conversationId']];
  if (conversation != null) return chat.avatarOf(conversation);
  return chat.profiles[call['initiatorId']]?.avatarUrl;
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.color,
    required this.onTap,
    this.size = 52,
    this.iconColor = Colors.white,
  });
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final double size;
  final Color iconColor;
  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, color: iconColor, size: size * 0.42),
        ),
      ),
    );
  }
}

class _CallScreen extends StatefulWidget {
  const _CallScreen();
  @override
  State<_CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<_CallScreen> {
  Timer? tick;
  Offset? previewOffset;
  bool previewDragging = false;

  Future<void> _audioOutput(Calls calls) => chooseAudioOutput(
        context,
        current: calls.outputId,
        speakerOn: calls.speakerOn,
        toggleSpeaker: calls.toggleSpeaker,
        select: calls.selectOutput,
      );

  @override
  void initState() {
    super.initState();
    tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final calls = context.watch<Calls>();
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final call = calls.info;
    if (call == null || calls.phase == null) return const SizedBox.shrink();
    final room = calls.room;
    final remotes = room?.remoteParticipants.values.toList() ?? [];
    final remoteVideo = remotes
        .expand((r) => r.videoTrackPublications)
        .where((pub) => pub.subscribed && !pub.muted && pub.track != null)
        .map((pub) => pub.track as VideoTrack)
        .toList();
    final localPub = room?.localParticipant?.videoTrackPublications.firstOrNull;
    final localVideo =
        calls.camOn && localPub?.track != null && !localPub!.muted
        ? localPub.track as VideoTrack
        : null;

    final status = switch (calls.phase!) {
      CallPhase.outgoing => t('রিং হচ্ছে…', 'Ringing…'),
      CallPhase.connecting => t('সংযোগ হচ্ছে…', 'Connecting…'),
      CallPhase.reconnecting => t('আবার সংযোগ হচ্ছে…', 'Reconnecting…'),
      CallPhase.ended => switch (calls.endReason) {
        'busy' => t('ব্যস্ত', 'Busy'),
        'declined' => t('প্রত্যাখ্যাত', 'Declined'),
        'missed' || 'no_answer' => t('উত্তর নেই', 'No answer'),
        _ => t('কল শেষ', 'Call ended'),
      },
      CallPhase.active =>
        calls.startedAt == null
            ? ''
            : digits(
                duration(
                  DateTime.now().difference(calls.startedAt!).inMilliseconds,
                ),
                prefs,
              ),
    };

    final name = _peerName(chat, call);
    // Someone shares their screen: it takes the stage, in HD and zoomable.
    final screenShare = remotes
        .expand((r) => r.videoTrackPublications)
        .where((pub) => pub.source == TrackSource.screenShareVideo && pub.subscribed && pub.track != null && !pub.muted)
        .firstOrNull;
    final noVideo = remoteVideo.isEmpty;
    final external = isExternalOutput(calls.outputId);
    final audioLabel = external
        ? (calls.outputId == 'bluetooth' ? 'Bluetooth' : t('হেডফোন', 'Headphones'))
        : calls.speakerOn
            ? t('স্পিকার', 'Speaker')
            : t('ফোন', 'Phone');

    Widget control(IconData icon, String label, VoidCallback onTap, {bool on = false, Color? fill}) => Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _RoundButton(
              icon: icon,
              size: 54,
              color: fill ?? (on ? const Color(0xFFEEF3F6) : Colors.white.withValues(alpha: 0.12)),
              iconColor: fill != null ? Colors.white : (on ? const Color(0xFF0B141A) : Colors.white),
              onTap: onTap,
            ),
            const SizedBox(height: 7),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFFB2C2CB), fontSize: 11.5, fontWeight: FontWeight.w700)),
          ]),
        );

    Widget glass(Widget child, {VoidCallback? onTap, String? tooltip}) => Tooltip(
          message: tooltip ?? '',
          child: Material(
            color: Colors.white.withValues(alpha: 0.10),
            shape: CircleBorder(side: BorderSide(color: Colors.white.withValues(alpha: 0.12))),
            child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: SizedBox(width: 42, height: 42, child: Center(child: child))),
          ),
        );

    return Material(
      color: const Color(0xFF070D11),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (screenShare != null)
            // The shared screen large, everyone else's camera (or photo) in a strip under it, as in Meet.
            Positioned.fill(
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 120, 8, 128),
                  child: Column(children: [
                    Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(16), child: ColoredBox(color: Colors.black, child: SharedScreenView(publication: screenShare)))),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 88,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: remotes.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, i) => _PersonCard(
                          participant: remotes[i],
                          name: chat.nameOf(remotes[i].identity),
                          avatarUrl: chat.profiles[remotes[i].identity]?.avatarUrl,
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            )
          else if (noVideo)
            // The chat's own wallpaper behind the photo, as in WhatsApp.
            CallBackdrop(conversationId: call['conversationId'] as String?)
          else if (remoteVideo.length == 1)
            VideoTrackRenderer(remoteVideo.first, fit: VideoViewFit.cover)
          else
            GridView.count(
              crossAxisCount: 2,
              childAspectRatio: 0.75,
              padding: EdgeInsets.zero,
              children: [for (final v in remoteVideo) VideoTrackRenderer(v, fit: VideoViewFit.cover)],
            ),
          if (!noVideo)
            // Keeps the name and the controls readable over video.
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0, 0.22, 0.7, 1],
                  colors: [Color(0xAA000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
                ),
              ),
            ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Row(children: [
                    glass(const Icon(Icons.keyboard_arrow_down, color: Colors.white), tooltip: t('ছোট করুন', 'Minimise'), onTap: () => Navigator.pop(context)),
                    Expanded(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.09),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                          ),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(LucideIcons.lock, size: 12, color: Color(0xFFCFE0E8)),
                            const SizedBox(width: 6),
                            Text(t('এন্ড-টু-এন্ড এনক্রিপ্টেড', 'End-to-end encrypted'),
                                style: const TextStyle(color: Color(0xFFCFE0E8), fontSize: 11.5, fontWeight: FontWeight.w700)),
                          ]),
                        ),
                      ),
                    ),
                    glass(
                      const Icon(LucideIcons.messageCircle, color: Colors.white, size: 19),
                      tooltip: t('চ্যাট', 'Chat'),
                      onTap: () {
                        final navigator = Navigator.of(context);
                        final conversationId = call['conversationId'] as String?;
                        navigator.pop();
                        if (conversationId != null) navigator.push(MaterialPageRoute(builder: (_) => ThreadScreen(conversationId: conversationId)));
                      },
                    ),
                  ]),
                ),
                SizedBox(height: noVideo ? 36 : 20),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.w800, letterSpacing: -0.3, shadows: [Shadow(blurRadius: 14, color: Colors.black54)]),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  status,
                  style: const TextStyle(color: Color(0xFFB8C8D1), fontWeight: FontWeight.w700, fontSize: 14, fontFeatures: [FontFeature.tabularFigures()], shadows: [Shadow(blurRadius: 10, color: Colors.black54)]),
                ),
                if (noVideo)
                  Expanded(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: p.brand.withValues(alpha: 0.18), width: 2)),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: p.brand.withValues(alpha: 0.30), width: 2)),
                          child: Avatar(name: name, url: _peerAvatar(chat, call), size: 136),
                        ),
                      )
                          .animate(onPlay: (c) => calls.phase == CallPhase.outgoing ? c.repeat(reverse: true) : null)
                          .scale(begin: const Offset(1, 1), end: const Offset(1.05, 1.05), duration: 900.ms, curve: Curves.easeInOut),
                    ),
                  )
                else
                  const Spacer(),
                // One glass dock: every control the same size, End call among them.
                Container(
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                  padding: const EdgeInsets.fromLTRB(6, 16, 6, 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F1A20).withValues(alpha: 0.82),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                  ),
                  child: Row(children: [
                    control(outputIcon(calls.outputId, speakerOn: calls.speakerOn), audioLabel, () => _audioOutput(calls), on: calls.speakerOn || external),
                    control(calls.camOn ? LucideIcons.video : LucideIcons.videoOff, t('ভিডিও', 'Video'), calls.toggleCamera, on: calls.camOn),
                    control(calls.micOn ? LucideIcons.mic : LucideIcons.micOff, calls.micOn ? t('মিউট', 'Mute') : t('আনমিউট', 'Unmute'), calls.toggleMic, on: !calls.micOn),
                    if (calls.camOn) control(LucideIcons.switchCamera, t('ঘোরান', 'Flip'), calls.flipCamera),
                    control(LucideIcons.phoneOff, t('শেষ', 'End'), () => calls.hangUp(), fill: p.danger),
                  ]),
                ),
              ],
            ),
          ),
          if (localVideo != null)
            Positioned.fill(
              child: LayoutBuilder(builder: (previewContext, bounds) {
                final safe = MediaQuery.paddingOf(previewContext);
                final maxX = (bounds.maxWidth - 116).clamp(12.0, double.infinity);
                final minY = safe.top + 12;
                final maxY = (bounds.maxHeight - safe.bottom - 162).clamp(minY, double.infinity);
                final pos = previewOffset ?? Offset(maxX, minY);
                final visible = Offset(pos.dx.clamp(12.0, maxX), pos.dy.clamp(minY, maxY));
                // Drag it anywhere with a finger; let go and it settles at the nearer side, as in WhatsApp.
                return Stack(children: [AnimatedPositioned(
                  duration: previewDragging ? Duration.zero : const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  left: visible.dx,
                  top: visible.dy,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: calls.flipCamera,
                    onPanStart: (_) => setState(() => previewDragging = true),
                    onPanUpdate: (event) => setState(() => previewOffset = visible + event.delta),
                    onPanEnd: (_) => setState(() {
                      previewDragging = false;
                      previewOffset = Offset(visible.dx + 52 < bounds.maxWidth / 2 ? 12 : maxX, visible.dy);
                    }),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 14, offset: Offset(0, 6))],
                  ),
                  child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: SizedBox(
                    width: 104,
                    height: 150,
                    // The renderer's own pinch-to-zoom would take the drag, so the picture ignores touches.
                    child: IgnorePointer(child: VideoTrackRenderer(
                      localVideo,
                      fit: VideoViewFit.cover,
                      mirrorMode: calls.frontCamera
                          ? VideoViewMirrorMode.mirror
                          : VideoViewMirrorMode.off,
                    )),
                  ),
                ),
                ),
                  ),
                )]);
              }),
            ),
        ],
      ),
    ).animate().fadeIn(duration: 250.ms);
  }
}

/// One person in the strip under a shared screen: their camera when it is on, otherwise their photo.
class _PersonCard extends StatelessWidget {
  const _PersonCard({required this.participant, required this.name, this.avatarUrl});
  final Participant participant;
  final String name;
  final String? avatarUrl;

  @override
  Widget build(BuildContext context) {
    final camera = participant.videoTrackPublications
        .where((pub) => pub.source == TrackSource.camera && pub.subscribed && !pub.muted && pub.track != null)
        .firstOrNull;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 124,
        child: Stack(fit: StackFit.expand, children: [
          if (camera != null)
            VideoTrackRenderer(camera.track as VideoTrack, fit: VideoViewFit.cover)
          else
            ColoredBox(color: const Color(0xFF1B2830), child: Center(child: Avatar(name: name, url: avatarUrl, size: 44))),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
              decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black54])),
              child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
            ),
          ),
        ]),
      ),
    );
  }
}

/// The chat's wallpaper (its dark version) behind a call, dimmed at the top and bottom so names and buttons stay clear.
class CallBackdrop extends StatelessWidget {
  const CallBackdrop({super.key, required this.conversationId});
  final String? conversationId;

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final colors = ChatThemePreset.resolve(prefs.chatTheme(chat.me, conversationId) ?? prefs.chatTheme(chat.me)).colors(Brightness.dark);
    return Stack(fit: StackFit.expand, children: [
      DecoratedBox(decoration: chatWallpaper(colors)),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xA6000000), Color(0x26000000), Color(0x26000000), Color(0xB3000000)],
            stops: [0, 0.32, 0.62, 1],
          ),
        ),
      ),
    ]);
  }
}
