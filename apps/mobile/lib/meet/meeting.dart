import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show Helper;
import 'package:just_audio/just_audio.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';

import '../chat/chat.dart';
import '../chat/models.dart';
import '../call/audio_output.dart';
import '../core/api.dart';

enum MeetPhase { loading, lobby, joining, waiting, inRoom, ended, denied, removed, missing }

/// One Meet-style meeting on this phone (a compact port of the web's lib/meet/engine.ts).
class Meeting extends ChangeNotifier {
  Meeting(this.chat, this.code) {
    _handlers = {
      'meeting:admission': (d) => _admission(d),
      'meeting:update': (d) => _update(d),
    };
    _off = [for (final e in _handlers.entries) chat.on(e.key, e.value)];
    load();
  }

  final Chat chat;
  final String code;
  late final Map<String, void Function(Json)> _handlers;
  late final List<void Function()> _off;
  MeetPhase phase = MeetPhase.loading;
  Json? meeting;
  List<Json> participants = [];
  List<Json> polls = [];
  List<Json> questions = [];
  List<Json> messages = [];
  Room? room;
  DateTime? startedAt;
  EventsListener<RoomEvent>? _listener;
  bool micOn = true;
  bool camOn = true;
  bool handRaised = false;
  bool frontCamera = true;
  bool speakerOn = true;
  bool screenOn = false;
  bool screenChanging = false;

  /// How the call is laid out, like Google Meet's "Adjust view": auto, tiled, spotlight or sidebar.
  /// Remembered on this phone.
  String layout = 'auto';
  int tiles = 9;
  bool hideNoVideo = false;
  static const _store = FlutterSecureStorage();
  static const _native = MethodChannel('talkie/ongoing');

  /// Chat messages from others that arrived while the chat panel was closed.
  int unreadChat = 0;
  bool chatOpen = false;
  String? notice;
  String? error;
  bool _disposed = false;
  final floating = <({String emoji, int at})>[];

  String _path([String suffix = '']) => '/meet/meetings/$code$suffix';
  bool get isHost => meeting?['myRole'] == 'host' || meeting?['myRole'] == 'cohost';
  List<Json> get waiting => participants.where((p) => p['admission'] == 'waiting').toList();

  /// What went wrong, in words a person understands (never a raw network trace).
  static String _friendly(Object e) {
    if (e is ApiError) return e.message;
    final text = '$e';
    if (text.contains('SocketException') || text.contains('ClientException') || text.contains('Connection') || text.contains('Timeout')) {
      return 'network';
    }
    return text.length > 160 ? 'failed' : text;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final off in _off) {
      off();
    }
    _listener?.dispose();
    room?.disconnect();
    unawaited(_chimePlayer?.dispose());
    super.dispose();
  }

  void _notice(String text) {
    notice = text;
    _changed();
    Timer(const Duration(seconds: 4), () {
      if (notice == text) {
        notice = null;
        _changed();
      }
    });
  }

  Future<void> load() async {
    try {
      final r = await api.get(_path());
      meeting = r['meeting'] as Json;
      phase = meeting!['status'] == 'cancelled' ? MeetPhase.ended : MeetPhase.lobby;
      chat.loadProfiles([meeting!['hostId'] as String]);
    } catch (_) {
      phase = MeetPhase.missing;
    }
    _changed();
  }

  Future<void> join() async {
    if (phase != MeetPhase.lobby) return;
    phase = MeetPhase.joining;
    _changed();
    if (micOn && !(await Permission.microphone.request()).isGranted) micOn = false;
    if (camOn && !(await Permission.camera.request()).isGranted) camOn = false;
    await askBluetoothAccess();
    phase = MeetPhase.joining;
    error = null;
    _changed();
    try {
      final r = await api.post(_path('/join'));
      switch (r['state']) {
        case 'denied':
          phase = MeetPhase.denied;
        case 'waiting':
          phase = MeetPhase.waiting;
        default:
          await _enter(r['grant'] as Json);
      }
    } catch (e) {
      phase = MeetPhase.lobby;
      error = _friendly(e);
    }
    _changed();
  }

  Future<void> _enter(Json grant) async {
    final r = Room(
      roomOptions: const RoomOptions(
        adaptiveStream: true,
        dynacast: true,
        defaultAudioCaptureOptions: AudioCaptureOptions(echoCancellation: true, noiseSuppression: true, autoGainControl: true),
        defaultAudioPublishOptions: AudioPublishOptions(
          encoding: AudioEncoding(maxBitrate: 48000, bitratePriority: Priority.high),
          red: true,
        ),
        defaultCameraCaptureOptions: CameraCaptureOptions(params: VideoParametersPresets.h1080_169),
        defaultScreenShareCaptureOptions: ScreenShareCaptureOptions(
          params: VideoParametersPresets.screenShareH1080FPS30,
          maxFrameRate: 30,
        ),
        defaultVideoPublishOptions: VideoPublishOptions(
          screenShareEncoding: VideoEncoding(maxBitrate: 4500000, maxFramerate: 30),
          screenShareSimulcastLayers: [VideoParametersPresets.screenShareH720FPS15],
        ),
      ),
    );
    _listener = r.createListener()
      ..on<DataReceivedEvent>((e) {
        try {
          final data = jsonDecode(utf8.decode(e.data)) as Map<String, dynamic>;
          if (e.topic == 'reaction' && data['emoji'] != null) _float(data['emoji'] as String);
          if (e.topic == 'talkie' && data['type'] == 'muted-by-host') {
            micOn = false;
            _notice('muted');
          }
          if (e.topic == 'talkie' && data['type'] == 'video-stopped-by-host') {
            camOn = false;
            _notice('camera-off');
          }
          if (e.topic == 'talkie' && data['type'] == 'host-message' && data['text'] != null) _notice('${data['text']}');
        } catch (_) {}
      })
      ..on<LocalTrackUnpublishedEvent>((e) {
        if (e.publication.source == TrackSource.screenShareVideo && screenOn) {
          screenOn = false;
          if (defaultTargetPlatform == TargetPlatform.android) unawaited(_native.invokeMethod<bool>('screen', false).catchError((Object _) => false));
        }
      })
      ..on<RoomDisconnectedEvent>((_) {
        if (phase == MeetPhase.inRoom && room == r) {
          phase = MeetPhase.ended;
          _changed();
        }
      })
      ..on<RoomEvent>((_) => _changed());
    try {
      await r.connect(grant['url'] as String, grant['token'] as String);
    } catch (_) {
      await r.dispose();
      await api.post(_path('/leave')).catchError((_) => null);
      rethrow;
    }
    if (_disposed) { await r.dispose(); return; }
    room = r;
    startedAt = DateTime.now();
    phase = MeetPhase.inRoom;
    unawaited(loadView());
    _changed();
    unawaited(() async {
      if (micOn) {
        try {
          await r.localParticipant?.setMicrophoneEnabled(true);
        } catch (_) {
          micOn = false;
        }
      }
      if (camOn) {
        try {
          await r.localParticipant?.setCameraEnabled(true);
        } catch (_) {
          camOn = false;
        }
      }
      try {
        await AudioManager.instance.setSpeakerOutputPreferred(true);
      } catch (_) {}
      _changed();
    }());
    await refreshAll();
  }

  void _float(String emoji) {
    floating.add((emoji: emoji, at: DateTime.now().millisecondsSinceEpoch));
    _changed();
    Timer(const Duration(seconds: 3), () {
      floating.removeWhere((f) => DateTime.now().millisecondsSinceEpoch - f.at > 2800);
      _changed();
    });
  }

  Future<void> refreshAll() => Future.wait([refreshMeeting(), refreshParticipants(), refreshChat()]).catchError((_) => <void>[]);

  Future<void> refreshMeeting() async {
    meeting = (await api.get(_path()))['meeting'] as Json;
    _changed();
  }

  Future<void> refreshParticipants() async {
    participants = ((await api.get(_path('/participants')))['participants'] as List).cast<Json>();
    chat.loadProfiles(participants.map((p) => p['userId'] as String));
    final me = participants.where((p) => p['userId'] == chat.me && p['admission'] == 'admitted').firstOrNull;
    handRaised = me?['handRaisedAt'] != null;
    // Like Google Meet: a soft chime when someone else raises a hand (not when it's lowered).
    final hands = {for (final p in participants) if (p['admission'] == 'admitted' && p['handRaisedAt'] != null) p['userId'] as String};
    if (_hands != null && hands.any((id) => id != chat.me && !_hands!.contains(id))) _chime();
    _hands = hands;
    _changed();
  }

  Set<String>? _hands;
  AudioPlayer? _chimePlayer;

  Future<void> _chime() async {
    try {
      final player = _chimePlayer ??= AudioPlayer(handleAudioSessionActivation: false);
      if (player.audioSource == null) await player.setAsset('assets/sounds/hand_raise.wav');
      await player.seek(Duration.zero);
      unawaited(player.play());
    } catch (_) {}
  }

  Future<void> refreshChat() async {
    final next = ((await api.get(_path('/chat')))['messages'] as List).cast<Json>();
    final known = messages.map((m) => m['id']).toSet();
    final fresh = messages.isEmpty && known.isEmpty ? 0 : next.where((m) => !known.contains(m['id']) && m['userId'] != chat.me).length;
    messages = next;
    if (!chatOpen) unreadChat += fresh;
    chat.loadProfiles(messages.map((m) => m['userId'] as String));
    _changed();
  }

  void openChat(bool open) {
    chatOpen = open;
    if (open) unreadChat = 0;
    _changed();
  }

  Future<void> _admission(Json d) async {
    if (d['code'] != code) return;
    final state = d['state'];
    if (state == 'admitted' && phase == MeetPhase.waiting) {
      try {
        final r = await api.post(_path('/token'));
        if (!_disposed && phase == MeetPhase.waiting) await _enter(r['grant'] as Json);
      } catch (e) {
        if (!_disposed && phase == MeetPhase.waiting) {
          phase = MeetPhase.lobby;
          error = _friendly(e);
        }
      }
    } else if (state == 'denied') {
      phase = MeetPhase.denied;
    } else if (state == 'removed') {
      room?.disconnect();
      room = null;
      phase = MeetPhase.removed;
    }
    _changed();
  }

  void _update(Json d) {
    if (d['code'] != code || phase != MeetPhase.inRoom) return;
    final change = d['change'];
    if (change == 'ended') {
      room?.disconnect();
      room = null;
      phase = MeetPhase.ended;
      _changed();
      return;
    }
    if (change == 'chat') refreshChat().catchError((_) {});
    if (change == 'polls') refreshPolls().catchError((_) {});
    if (change == 'questions') refreshQuestions().catchError((_) {});
    if (const ['knock', 'joined', 'left', 'participants', 'hands', 'roles'].contains(change)) refreshParticipants().catchError((_) {});
    if (const ['settings', 'roles', 'recording'].contains(change)) refreshMeeting().catchError((_) {});
    if (change == 'knock' && isHost) _notice('knock');
  }

  // ───────── Controls ─────────

  /// The button flips at once; the mic catches up behind it, and only the last tap counts.
  Future<void> toggleMic() async {
    final next = !micOn;
    if (next && !(await Permission.microphone.request()).isGranted) return;
    micOn = next;
    _changed();
    if (_micApplying) return;
    _micApplying = true;
    try {
      while (true) {
        final me = room?.localParticipant;
        final want = micOn;
        if (me == null) break;
        try {
          await me.setMicrophoneEnabled(want);
        } catch (_) {
          if (micOn == want) micOn = me.isMicrophoneEnabled();
          break;
        }
        if (micOn == want) break;
      }
    } finally {
      _micApplying = false;
      _changed();
    }
  }

  bool _micApplying = false;
  bool _camApplying = false;

  Future<void> loadView() async {
    try {
      final saved = jsonDecode(await _store.read(key: 'talkie.meet.view') ?? '{}') as Map<String, dynamic>;
      layout = const ['auto', 'tiled', 'spotlight', 'sidebar'].contains(saved['layout']) ? saved['layout'] as String : 'auto';
      tiles = ((saved['tiles'] as num?)?.toInt() ?? 9).clamp(2, 49);
      hideNoVideo = saved['hideNoVideo'] == true;
      _changed();
    } catch (_) {}
  }

  void setView({String? layout, int? tiles, bool? hideNoVideo}) {
    if (layout != null) this.layout = layout;
    if (tiles != null) this.tiles = tiles;
    if (hideNoVideo != null) this.hideNoVideo = hideNoVideo;
    _changed();
    unawaited(_store.write(key: 'talkie.meet.view', value: jsonEncode({'layout': this.layout, 'tiles': this.tiles, 'hideNoVideo': this.hideNoVideo})).catchError((Object _) {}));
  }

  /// Shares this phone's screen. Android asks the person first, then the ongoing-call service
  /// is told a screen is being captured (Android 14 requires that before capture starts).
  Future<String?> changeScreenShare({required bool enable, bool replace = false}) async {
    final me = room?.localParticipant;
    if (me == null || screenChanging || (screenOn == enable && !replace)) return null;
    final android = defaultTargetPlatform == TargetPlatform.android;
    screenChanging = true;
    _changed();
    var foregroundCapture = false;
    try {
      if (screenOn) {
        await me.setScreenShareEnabled(false);
        screenOn = false;
        if (android) await _native.invokeMethod<bool>('screen', false).catchError((Object _) => false);
        _changed();
      }
      if (!enable || room?.localParticipant != me) return null;
      if (android) {
        if (!await Helper.requestCapturePermission() || room?.localParticipant != me) return null;
        foregroundCapture = await _native.invokeMethod<bool>('screen', true) == true;
        if (!foregroundCapture) throw StateError('Screen capture could not start');
      }
      await me.setScreenShareEnabled(true, captureScreenAudio: false);
      screenOn = true;
      return null;
    } catch (error) {
      if (foregroundCapture) await _native.invokeMethod<bool>('screen', false).catchError((Object _) => false);
      return '$error';
    } finally {
      screenChanging = false;
      _changed();
    }
  }

  Future<void> toggleCam() async {
    final next = !camOn;
    if (next && !(await Permission.camera.request()).isGranted) return;
    camOn = next;
    _changed();
    if (_camApplying) return;
    _camApplying = true;
    try {
      while (true) {
        final me = room?.localParticipant;
        final want = camOn;
        if (me == null) break;
        try {
          await me.setCameraEnabled(want);
        } catch (_) {
          if (camOn == want) camOn = me.isCameraEnabled();
          break;
        }
        if (camOn == want) break;
      }
    } finally {
      _camApplying = false;
      _changed();
    }
  }

  Future<void> flipCamera() async {
    final track = room?.localParticipant?.videoTrackPublications.firstOrNull?.track;
    if (track is! LocalVideoTrack) return;
    frontCamera = !frontCamera;
    try {
      await track.setCameraPosition(frontCamera ? CameraPosition.front : CameraPosition.back);
    } catch (_) {}
    _changed();
  }

  Future<void> raiseHand() async {
    handRaised = !handRaised;
    if (handRaised) unawaited(_chime());
    _changed();
    await api.post(_path('/hand'), {'raised': handRaised}).catchError((_) => null);
  }

  Future<void> react(String emoji) async {
    _float(emoji);
    await room?.localParticipant?.publishData(utf8.encode(jsonEncode({'type': 'reaction', 'emoji': emoji})), topic: 'reaction');
  }

  Future<void> sendChat(String body) async {
    await api.post(_path('/chat'), {'body': body});
    await refreshChat();
  }

  /// Host tools for one person: mute, stop-video, remove or lower-hand.
  Future<void> manage(String participantId, String action) async {
    await api.post(_path('/participants/$participantId/$action'));
    await refreshParticipants();
  }

  Future<void> refreshPolls() async {
    polls = ((await api.get(_path('/polls')))['polls'] as List).cast<Json>();
    _changed();
  }

  Future<void> refreshQuestions() async {
    questions = ((await api.get(_path('/questions')))['questions'] as List).cast<Json>();
    _changed();
  }

  Future<void> createPoll(String question, List<String> options, bool multipleChoice) async {
    await api.post(_path('/polls'), {'question': question, 'options': options, 'multipleChoice': multipleChoice});
    await refreshPolls();
  }

  Future<void> votePoll(String pollId, List<String> optionIds) async {
    await api.post(_path('/polls/$pollId/vote'), {'optionIds': optionIds});
    await refreshPolls();
  }

  Future<void> closePoll(String pollId) async {
    await api.post(_path('/polls/$pollId/close'), {});
    await refreshPolls();
  }

  Future<void> ask(String body, bool anonymous) async {
    await api.post(_path('/questions'), {'body': body, 'anonymous': anonymous});
    await refreshQuestions();
  }

  Future<void> upvote(String id, bool voted) async {
    await api.post(_path('/questions/$id/vote'), {'voted': voted});
    await refreshQuestions();
  }

  Future<void> markQuestion(String id, String status) async {
    await api.post(_path('/questions/$id/status'), {'status': status});
    await refreshQuestions();
  }

  /// Host controls (who may share, chat, react, unmute, turn on video; locking the meeting).
  Future<void> updateControls(Json controls) async {
    final r = await api.patch(_path(), {'controls': controls});
    meeting = r['meeting'] as Json;
    _changed();
  }

  /// The host makes someone a co-host (or takes it back).
  Future<void> setCohost(String userId, bool cohost) async {
    await api.put(_path('/cohosts/$userId'), {'cohost': cohost});
    await refreshParticipants();
  }

  Future<void> admitAll() async {
    await api.post(_path('/admit-all'));
    await refreshParticipants();
  }

  Future<void> muteAll() => api.post(_path('/mute-all'));

  /// The output picked in the audio sheet (null: the phone's own speaker or earpiece, per [speakerOn]).
  String? outputId;

  Future<void> toggleSpeaker() async {
    speakerOn = !speakerOn;
    outputId = null;
    await usePhoneAudio(speakerOn);
    _changed();
  }

  Future<void> selectOutput(AudioRoute route) async {
    final phone = route.kind == 'speaker' || route.kind == 'earpiece';
    await useAudioRoute(route);
    speakerOn = route.kind == 'speaker';
    outputId = phone ? null : route.kind;
    _changed();
  }

  Future<void> admit(String participantId, bool yes) async {
    await api.post(_path('/participants/$participantId/${yes ? 'admit' : 'deny'}'));
    await refreshParticipants();
  }

  Future<void> leave() async {
    _listener?.dispose();
    _listener = null;
    final previous = room;
    room = null;
    phase = MeetPhase.ended;
    _changed();
    if (previous != null) unawaited(previous.dispose());
    await api.post(_path('/leave')).catchError((_) => null);
  }

  Future<void> endForAll() async {
    await api.post(_path('/end'));
    await leave();
  }
}
