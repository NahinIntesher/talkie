import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';

import '../chat/chat.dart';
import '../chat/models.dart';
import '../core/api.dart';
import 'audio_output.dart';
import '../core/crypto.dart';
import '../core/realtime.dart';
import '../core/push.dart';

enum CallPhase { outgoing, connecting, active, reconnecting, ended }

const callRingWindow = Duration(seconds: 45);

Duration remainingCallRingTime(Json call) {
  final created = DateTime.tryParse(call['createdAt'] as String? ?? '');
  final elapsed = created == null ? Duration.zero : DateTime.now().difference(created);
  return elapsed.isNegative ? callRingWindow : callRingWindow - elapsed;
}

/// When the ringing (or ringback) for [call] stops, in epoch milliseconds; 0 when unknown.
int callRingDeadline(Json call) {
  final created = DateTime.tryParse(call['createdAt'] as String? ?? '');
  return created == null ? 0 : created.add(callRingWindow).millisecondsSinceEpoch;
}

/// One-to-one and group calls (a port of the web's lib/call/engine.ts). Media goes through LiveKit with
/// end-to-end encryption: the call key is made on the caller's device and sealed for every invited device.
class Calls extends ChangeNotifier {
  Calls(this.chat, {required this.inMeeting, String Function(String bn, String en)? t}) : _t = t ?? ((_, en) => en) {
    chat.on('call:incoming', (d) => _incoming(d['callId'] as String));
    chat.on('call:update', (d) => _update(d['callId'] as String));
    chat.on('call:ended', (d) => _ended(d['callId'] as String, d['outcome'] as String? ?? 'ended'));
    unawaited(checkIncoming());
    _incomingPoll = Timer.periodic(const Duration(seconds: 5), (_) {
      if (api.coolingDown) return;
      if (incoming != null || (chat.appVisible && realtime.state.value != Connection.connected)) {
        unawaited(checkIncoming());
      }
      if (info?['id'] case final String id when phase == CallPhase.outgoing && realtime.state.value != Connection.connected) {
        unawaited(_update(id));
      }
    });
    realtime.state.addListener(_connectionChanged);
  }

  final Chat chat;
  /// Bangla or English, as the person chose.
  final String Function(String bn, String en) _t;
  final bool Function() inMeeting;
  Json? info;
  Json? incoming;
  CallPhase? phase;
  Room? room;
  EventsListener<RoomEvent>? _listener;
  bool micOn = true;
  bool camOn = false;
  bool speakerOn = true;
  bool frontCamera = true;
  String? endReason;
  DateTime? startedAt;
  Timer? _ringTimeout;
  Timer? _incomingPoll;
  bool _starting = false;
  bool _answering = false;
  bool _checkingIncoming = false;
  bool _disposed = false;
  bool minimized = false;
  Json? recoverable;
  void showCall(bool small) {
    minimized = small;
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _ringTimeout?.cancel();
    _incomingPoll?.cancel();
    realtime.state.removeListener(_connectionChanged);
    _listener?.dispose();
    final current = room;
    if (current != null) unawaited(current.dispose());
    super.dispose();
  }

  void _connectionChanged() {
    if (realtime.state.value != Connection.connected) return;
    unawaited(checkIncoming());
    if (info?['id'] case final String id when phase == CallPhase.outgoing) unawaited(_update(id));
  }

  Future<void> checkIncoming() async {
    if (_disposed || _checkingIncoming || _starting || _answering || phase != null) return;
    _checkingIncoming = true;
    try {
      final r = await api.get('/meet/calls/incoming');
      if (_disposed || phase != null || _starting || _answering) return;
      final calls = (r['calls'] as List).cast<Json>().where((call) => remainingCallRingTime(call) > Duration.zero).toList();
      if (calls.isNotEmpty && incoming?['id'] != calls.first['id']) _ring(calls.first);
      if (calls.isEmpty && incoming != null) {
        _clearIncoming();
      }
      if (calls.isEmpty) {
        final saved = (await api.get('/meet/calls/current'))['call'] as Json?;
        if (!_disposed && phase == null && !_starting && !_answering && saved?['id'] != recoverable?['id']) {
          recoverable = saved;
          if (saved != null) chat.loadProfiles((saved['participants'] as List).cast<Json>().map((p) => p['userId'] as String));
          _changed();
        }
      }
    } catch (_) {
    } finally {
      _checkingIncoming = false;
    }
  }

  void _watchRingDeadline(Json call, VoidCallback onTimeout) {
    _ringTimeout?.cancel();
    _ringTimeout = Timer(remainingCallRingTime(call), onTimeout);
  }

  void _clearIncoming() {
    final id = incoming?['id'] as String?;
    if (id == null) return;
    incoming = null;
    _ringTimeout?.cancel();
    unawaited(push.dismissIncomingCall(id).catchError((_) {}));
    _changed();
  }

  Future<String> _keyFor(Json call) async {
    final keys = chat.session.keys;
    final sealed = call['sealedKey'] as String?;
    final sender = call['keySenderDeviceId'] as String?;
    if (sealed == null || sender == null || keys == null) throw StateError('This device cannot open the call.');
    final senderKey = await chat.publicKeyOf(sender);
    if (senderKey == null) throw StateError('This device cannot open the call.');
    return Crypto.instance.openSecret(sealed, senderKey, keys);
  }

  Future<bool> _permissions(bool video) async {
    final asked = await [Permission.microphone, if (video) Permission.camera].request();
    await askBluetoothAccess();
    return asked[Permission.microphone]?.isGranted ?? false;
  }

  Future<Room> _connect(Json grant, String callKey, bool video) async {
    final keyProvider = await BaseKeyProvider.create();
    await keyProvider.setSharedKey(callKey);
    final r = Room(
      roomOptions: RoomOptions(
        adaptiveStream: true,
        dynacast: true,
        encryption: E2EEOptions(keyProvider: keyProvider),
        defaultCameraCaptureOptions: const CameraCaptureOptions(params: VideoParametersPresets.h1080_169),
        defaultAudioCaptureOptions: const AudioCaptureOptions(echoCancellation: true, noiseSuppression: true, autoGainControl: true),
        defaultAudioPublishOptions: const AudioPublishOptions(
          encoding: AudioEncoding(maxBitrate: 48000, bitratePriority: Priority.high),
          red: true,
        ),
      ),
    );
    _listener = r.createListener()
      ..on<ParticipantConnectedEvent>((_) {
        _ringTimeout?.cancel();
        if (phase != CallPhase.active) {
          phase = CallPhase.active;
          startedAt ??= DateTime.now();
        }
        _changed();
      })
      ..on<RoomReconnectingEvent>((_) {
        phase = CallPhase.reconnecting;
        _changed();
      })
      ..on<RoomReconnectedEvent>((_) {
        phase = CallPhase.active;
        _changed();
      })
      ..on<RoomDisconnectedEvent>((_) {
        if (identical(room, r) && phase != null && phase != CallPhase.ended) {
          recoverable = info;
          info = null;
          phase = null;
          room = null;
          _listener?.dispose();
          _listener = null;
          unawaited(r.dispose());
          _changed();
          unawaited(checkIncoming());
        }
      })
      ..on<RoomEvent>((_) => _changed());
    try {
      await r.connect(grant['url'] as String, grant['token'] as String);
    } catch (_) {
      _listener?.dispose();
      _listener = null;
      await r.dispose();
      rethrow;
    }
    // The call is live once connected; the microphone and camera start alongside.
    unawaited(() async {
      try {
        await r.localParticipant?.setMicrophoneEnabled(true);
      } catch (_) {
        micOn = false;
      }
      if (video) {
        try {
          await r.localParticipant?.setCameraEnabled(true);
        } catch (_) {
          camOn = false;
        }
      }
      try {
        await AudioManager.instance.setSpeakerOutputPreferred(speakerOn);
      } catch (_) {}
      _changed();
    }());
    return r;
  }

  String _friendly(Object error) {
    debugPrint('Talkie call failed: ${error is ApiError ? '${error.status} ${error.code}' : error.runtimeType}');
    if (error is ApiError && error.code == 'hosting_verification') {
      return blockedMessage;
    }
    if (error is ApiError && error.status == 0) return _t('সংযোগ পাওয়া যাচ্ছে না। আবার কল করুন।', 'Connection unavailable. Try calling again.');
    return error is ApiError ? error.message : _t('কলটি সংযুক্ত হয়নি।', 'The call could not connect.');
  }

  /// A call this phone joined on the server but could not connect to: leave it so nobody stays "on a call".
  Future<void> _abandon(String callId) async {
    _listener?.dispose();
    _listener = null;
    final r = room;
    room = null;
    await r?.disconnect();
    await api.post('/meet/calls/$callId/leave').catchError((_) => null);
  }

  // ───────── Outgoing ─────────

  Future<String?> start(String conversationId, bool video) async {
    if (inMeeting()) return _t('কল করার আগে মিটিং থেকে বের হন।', 'Leave your meeting before starting a call.');
    if (phase != null) { showCall(false); return null; }
    if (incoming != null) { showCall(false); return null; }
    if (_starting || _answering) return null;
    if (recoverable != null) return resume();
    final keys = chat.session.keys;
    if (keys == null) return _t('এনক্রিপশন কী এখনো তৈরি হয়নি। একটু পরে চেষ্টা করুন।', 'Your encryption keys are not ready yet.');
    _starting = true;
    try {
      if (!await _permissions(video)) return _t('কল করতে মাইক্রোফোনের অনুমতি দিন।', 'Allow the microphone to call.');
      final callKey = Crypto.instance.newCallKey();
      final self = Recipient(deviceId: chat.session.deviceId!, identityKey: keys.publicKey);
      Future<dynamic> startWith(List<Recipient> devices) => api.post('/meet/calls', {
          'conversationId': conversationId,
          'media': video ? 'video' : 'audio',
          'keys': Crypto.instance.sealSecret(callKey, keys, [...devices.where((device) => device.deviceId != self.deviceId), self]).map((k) => k.toJson()).toList(),
        });
      dynamic result;
      try {
        result = await startWith(const []);
      } on ApiError catch (error) {
        final updated = error.details?['devices'];
        if (error.code != 'devices_changed' || updated is! List) rethrow;
        result = await startWith(updated.cast<Json>().map(Recipient.fromJson).toList());
      }
      final call = result['call'] as Json;
      final grant = result['grant'] as Json?;
      chat.loadProfiles(((call['participants'] as List).cast<Json>()).map((p) => p['userId'] as String));
      info = call;
      minimized = false;
      micOn = true;
      camOn = video;
      speakerOn = video;
      outputId = null;
      phase = call['state'] == 'active' ? CallPhase.connecting : CallPhase.outgoing;
      dialedAt = DateTime.now();
      endReason = null;
      startedAt = null;
      _changed();
      if (call['state'] == 'busy' || grant == null) {
        _finish('busy');
        return null;
      }
      final joinedExisting = call['state'] == 'active';
      if (!joinedExisting) _watchOutgoingDeadline(call);
      final connected = await _connect(grant, joinedExisting ? await _keyFor(call) : callKey, video);
      if (!await _keepConnected(connected, call['id'] as String)) return null;
      if (joinedExisting || connected.remoteParticipants.isNotEmpty) {
        phase = CallPhase.active;
        startedAt = DateTime.now();
      }
      _changed();
      return null;
    } catch (error) {
      _ringTimeout?.cancel();
      if (_disposed || phase == CallPhase.ended) return null;
      final joined = info?['id'] as String?;
      info = null;
      phase = null;
      _changed();
      if (joined != null) unawaited(_abandon(joined));
      if (error is ApiError && error.details?['currentCallId'] is String) {
        final existing = await api.get('/meet/calls/${error.details!['currentCallId']}').catchError((_) => null);
        if (existing != null) {
          recoverable = existing['call'] as Json;
          _changed();
          return null;
        }
      }
      // A lost response can hide a call that the server already created.
      if (joined == null && error is ApiError && (error.status == 0 || error.status >= 500)) {
        final current = await api.get('/meet/calls/current').catchError((_) => null);
        final saved = current?['call'] as Json?;
        if (!_disposed && saved?['conversationId'] == conversationId) {
          recoverable = saved;
          _changed();
          return null;
        }
      }
      return _friendly(error);
    } finally {
      _starting = false;
    }
  }

  // ───────── Incoming ─────────

  Future<String?> resume() async {
    if (inMeeting()) return _t('কলে ফিরতে আগে মিটিং থেকে বের হন।', 'Leave your meeting before rejoining the call.');
    final call = recoverable;
    if (call == null || _starting || _answering || phase != null) return null;
    _starting = true;
    try {
      if (!await _permissions(false)) return _t('কলে ফিরতে মাইক্রোফোনের অনুমতি দিন।', 'Allow the microphone to rejoin.');
      final key = await _keyFor(call);
      final r = await api.post('/meet/calls/${call['id']}/resume');
      info = r['call'] as Json;
      recoverable = null;
      minimized = false;
      micOn = true;
      camOn = false;
      speakerOn = call['media'] == 'video';
      outputId = null;
      phase = CallPhase.connecting;
      startedAt = DateTime.tryParse(info?['answeredAt'] as String? ?? '');
      _changed();
      final connected = await _connect(r['grant'] as Json, key, false);
      if (await _keepConnected(connected, call['id'] as String)) {
        phase = startedAt != null || connected.remoteParticipants.isNotEmpty ? CallPhase.active : CallPhase.outgoing;
        if (phase == CallPhase.outgoing) _watchOutgoingDeadline(call);
        _changed();
      }
      return null;
    } catch (error) {
      info = null;
      phase = null;
      recoverable = error is ApiError && (error.status == 404 || error.status == 409) ? null : call;
      _changed();
      return _friendly(error);
    } finally { _starting = false; }
  }

  Future<void> _incoming(String callId) async {
    if (phase != null || _starting || _answering || incoming?['id'] == callId) return;
    try {
      final r = await api.get('/meet/calls/$callId');
      final call = r['call'] as Json;
      final participants = (call['participants'] as List).cast<Json>();
      final ringing = participants.any((p) => p['userId'] == chat.me && p['state'] == 'ringing');
      if (!_disposed && phase == null && !_starting && !_answering && ringing && incoming?['id'] != callId) _ring(call);
    } catch (_) {}
  }

  /// Calls declined here (also from the notification): never ring for them again, whatever a poll says.
  final _declined = <String>{};

  void _ring(Json call) {
    if (remainingCallRingTime(call) <= Duration.zero || _declined.contains(call['id'])) return;
    if (incoming != null) _clearIncoming();
    chat.loadProfiles([call['initiatorId'] as String]);
    incoming = call;
    minimized = false;
    _watchRingDeadline(call, _clearIncoming);
    _changed();
  }

  void _watchOutgoingDeadline(Json call) {
    _watchRingDeadline(call, () {
      unawaited(() async {
        final id = call['id'] as String;
        await _update(id);
        if (!_disposed && phase == CallPhase.outgoing && info?['id'] == id) _finish('no_answer');
      }());
    });
  }

  Future<String?> accept(bool video) async {
    if (inMeeting()) return _t('কল ধরার আগে মিটিং থেকে বের হন।', 'Leave your meeting before answering.');
    final call = incoming;
    if (call == null || _answering || _starting || phase != null) return null;
    _answering = true;
    _clearIncoming();
    try {
      if (!await _permissions(video)) {
        await decline(call);
        return _t('কল ধরতে মাইক্রোফোনের অনুমতি দিন।', 'Allow the microphone to answer.');
      }
      final callKey = await _keyFor(call);
      final result = await api.post('/meet/calls/${call['id']}/accept');
      info = result['call'] as Json;
      minimized = false;
      startedAt = null;
      micOn = true;
      camOn = video;
      speakerOn = video;
      outputId = null;
      phase = CallPhase.connecting;
      endReason = null;
      _changed();
      final connected = await _connect(result['grant'] as Json, callKey, video);
      if (!await _keepConnected(connected, call['id'] as String)) return null;
      phase = CallPhase.active;
      startedAt = DateTime.now();
      _changed();
      return null;
    } catch (error) {
      final joined = info?['id'] as String?;
      info = null;
      phase = null;
      _changed();
      if (joined != null) _abandon(joined);
      return _friendly(error);
    } finally {
      _answering = false;
    }
  }

  Future<bool> _keepConnected(Room connected, String callId) async {
    if (_disposed || info?['id'] != callId || phase == null || phase == CallPhase.ended) {
      await connected.dispose();
      return false;
    }
    room = connected;
    return true;
  }

  Future<void> decline([Json? call]) async {
    final target = call ?? incoming;
    if (target?['id'] case final String id) _declined.add(id);
    if (incoming?['id'] == target?['id']) _clearIncoming();
    if (target != null) await api.post('/meet/calls/${target['id']}/decline').catchError((_) => null);
  }

  // ───────── During the call ─────────

  /// The button flips at once; the mic catches up behind it, and only the last tap counts.
  Future<void> toggleMic() async {
    if (room?.localParticipant == null) return;
    micOn = !micOn;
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

  Future<void> toggleCamera() async {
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

  /// When this phone placed the current outgoing call (its own clock, so the ringback never depends on the server's).
  DateTime? dialedAt;

  /// When the caller's ringback stops: the server's deadline, or this phone's own if that one looks wrong.
  int get ringbackUntil {
    final local = (dialedAt ?? DateTime.now()).add(callRingWindow).millisecondsSinceEpoch;
    final server = info == null ? 0 : callRingDeadline(info!);
    final now = DateTime.now().millisecondsSinceEpoch;
    return server > now && server <= local + 5000 ? server : local;
  }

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

  Future<void> flipCamera() async {
    final track = room?.localParticipant?.videoTrackPublications.firstOrNull?.track;
    if (track is! LocalVideoTrack) return;
    frontCamera = !frontCamera;
    try {
      await track.setCameraPosition(frontCamera ? CameraPosition.front : CameraPosition.back);
    } catch (_) {}
    _changed();
  }

  void _finish(String reason) {
    _ringTimeout?.cancel();
    _listener?.dispose();
    _listener = null;
    final r = room;
    room = null;
    if (r != null) unawaited(r.dispose());
    if (phase == null) return;
    phase = CallPhase.ended;
    endReason = reason;
    _changed();
    Timer(const Duration(milliseconds: 1800), () {
      if (phase == CallPhase.ended) {
        phase = null;
        info = null;
        _changed();
      }
    });
  }

  Future<void> hangUp([String reason = 'ended']) async {
    final current = info ?? recoverable;
    if (current == null) return;
    recoverable = null;
    _changed();
    _finish(reason);
    await api.post('/meet/calls/${current['id']}/leave').catchError((_) => null);
  }

  // ───────── Live signals ─────────

  Future<void> _update(String callId) async {
    if (incoming?['id'] == callId) { await checkIncoming(); return; }
    if (info?['id'] != callId) return;
    try {
      final r = await api.get('/meet/calls/$callId');
      if (_disposed || info?['id'] != callId || phase == CallPhase.ended) return;
      info = r['call'] as Json;
      if (phase == CallPhase.outgoing && info!['state'] != 'ringing') {
        _ringTimeout?.cancel();
        if (info!['state'] == 'active') {
          phase = CallPhase.connecting;
        } else {
          _finish(info!['state'] as String);
          return;
        }
      }
      chat.loadProfiles(((info!['participants'] as List).cast<Json>()).map((p) => p['userId'] as String));
      _changed();
    } catch (_) {}
  }

  void _ended(String callId, String outcome) {
    unawaited(push.dismissIncomingCall(callId).catchError((_) {}));
    if (recoverable?['id'] == callId) { recoverable = null; _changed(); }
    if (incoming?['id'] == callId) {
      _clearIncoming();
    }
    if (info?['id'] == callId && phase != CallPhase.ended) _finish(outcome);
  }
}
