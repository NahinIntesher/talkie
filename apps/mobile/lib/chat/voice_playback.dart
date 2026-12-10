import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import 'media.dart';
import 'models.dart';

/// One player keeps consecutive voice notes playing even as their rows scroll off screen.
class VoicePlayback extends ChangeNotifier {
  VoicePlayback(this.messages) {
    _state = player.playerStateStream.listen((state) {
      if (_disposed) return;
      notifyListeners();
      if (state.processingState == ProcessingState.completed && !loading && current != null) {
        unawaited(_finish());
      }
    });
  }

  static const speeds = [.5, 1.0, 1.5, 2.0];
  final List<ChatMessage> Function(String conversationId) messages;
  final player = AudioPlayer();
  late final StreamSubscription<PlayerState> _state;
  ChatMessage? current;
  bool loading = false;
  bool failed = false;
  bool _ready = false;
  bool _finishing = false;
  bool _disposed = false;
  int _generation = 0;
  int _speed = 1;

  double get speed => speeds[_speed];
  bool get playing => _ready && player.playing && player.processingState != ProcessingState.completed;
  bool isCurrent(ChatMessage message) => current?.conversationId == message.conversationId && current?.id == message.id;

  static Json? attachment(ChatMessage? message) {
    if (message == null || message.kind != 'voice' || message.deleted || message.local != null) return null;
    final file = message.attachments.firstOrNull;
    return file?['key'] is String && (file!['key'] as String).isNotEmpty ? file : null;
  }

  static ChatMessage? next(List<ChatMessage> list, String id) {
    final index = list.indexWhere((message) => message.id == id);
    if (index < 0 || index + 1 >= list.length) return null;
    final following = list[index + 1];
    return attachment(following) == null ? null : following;
  }

  Future<bool> toggle(ChatMessage message) async {
    if (_disposed || (isCurrent(message) && loading)) return false;
    if (!isCurrent(message) || !_ready) return _load(message);
    if (playing) {
      await player.pause();
      return false;
    }
    if (player.processingState == ProcessingState.completed) await player.seek(Duration.zero);
    if (_disposed || !isCurrent(message)) return false;
    _play(_generation);
    return true;
  }

  Future<void> cycleSpeed() async {
    _speed = (_speed + 1) % speeds.length;
    notifyListeners();
    if (_ready) await player.setSpeed(speed);
  }

  Future<bool> _load(ChatMessage message) async {
    final fileRef = attachment(message);
    if (fileRef == null || _disposed) return false;
    final generation = ++_generation;
    current = message;
    _ready = false;
    loading = true;
    failed = false;
    notifyListeners();
    try {
      await player.stop();
      final file = await Media.open(fileRef);
      if (_disposed || generation != _generation) return false;
      await player.setFilePath(file.path);
      if (_disposed || generation != _generation) return false;
      await player.setSpeed(speed);
      if (_disposed || generation != _generation) return false;
      _ready = true;
      _play(generation);
      return true;
    } catch (_) {
      if (!_disposed && generation == _generation) failed = true;
      return false;
    } finally {
      if (!_disposed && generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  void _play(int generation) {
    unawaited(player.play().catchError((Object _) {
      if (_disposed || generation != _generation) return;
      failed = true;
      _ready = false;
      notifyListeners();
    }));
  }

  Future<void> _finish() async {
    if (_finishing) return;
    _finishing = true;
    final message = current!;
    final generation = _generation;
    try {
      await player.pause();
      if (_disposed || generation != _generation) return;
      final following = next(messages(message.conversationId), message.id);
      if (following != null) {
        await _load(following);
      } else {
        await player.seek(Duration.zero);
      }
    } catch (_) {
      // A new selection or sign-out may interrupt a finished player's reset.
    } finally {
      _finishing = false;
    }
  }

  void stopConversation(String id) {
    if (_disposed || current?.conversationId != id) return;
    _generation++;
    current = null;
    _ready = false;
    loading = false;
    unawaited(player.stop().catchError((Object _) {}));
    // A conversation can leave while its other rows are still unmounting.
    scheduleMicrotask(() { if (!_disposed) notifyListeners(); });
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    unawaited(_state.cancel());
    unawaited(player.dispose());
    super.dispose();
  }
}
