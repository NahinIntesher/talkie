import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/api.dart';
import '../core/crypto.dart';
import '../core/realtime.dart';
import '../core/session.dart';
import 'chat_cache.dart';
import 'link_preview.dart';
import 'mentions.dart';
import 'models.dart';
import 'voice_playback.dart';

class Thread {
  List<ChatMessage> items = [];
  bool hasMore = false;
  bool loaded = false;
  bool olderFailed = false;
  String? latestSyncedId;
  Future<void>? pageRequest;
  Future<void>? catchUpRequest;
  bool catchUpAgain = false;

  /// Shown from the on-device cache; the first network page replaces it if the two don't overlap.
  bool fromCache = false;
}

/// The chat engine (a port of the web's lib/chat/engine.ts): loads conversations, decrypts and sends
/// messages, and keeps everything current from live events. Screens listen to it and call its methods.
class Chat extends ChangeNotifier {
  Chat(this.session);
  final Session session;

  bool ready = false;
  bool loadFailed = false;
  final Map<String, Conversation> conversations = {};
  final Map<String, Thread> threads = {};
  final Map<String, Receipts> receipts = {};
  final Map<String, List<Member>> members = {};
  final Map<String, List<ChatPin>> pins = {};
  final _pinReloads = <String, Object>{};
  final Map<String, Profile> profiles = {};
  final Map<String, Map<String, int>> typing = {};
  final Map<String, bool> online = {};

  /// Unsent text per chat, kept in memory only (end-to-end encrypted text never goes to disk).
  final Map<String, String> drafts = {};

  void setDraft(String conversationId, String value) {
    final text = value.trim().isEmpty ? null : value;
    if (drafts[conversationId] == text) return;
    if (text == null) {
      drafts.remove(conversationId);
    } else {
      drafts[conversationId] = text;
    }
    notifyListeners();
  }
  final Map<String, double> uploads = {};
  final _uploadRetries = <String, Future<({Json? body, List<String> mediaIds})> Function(String)>{};
  String? activeId;
  VoicePlayback? _voice;
  VoicePlayback get voice => _voice ??= VoicePlayback((id) => threads[id]?.items ?? const []);
  void stopVoice(String id) => _voice?.stopConversation(id);

  final _deviceCache = <String, List<Recipient>>{};
  final _publicKeys = <String, String>{};
  final _keyOwners = <String, String>{};
  final _readSent = <String, String>{};
  final _deliveredSent = <String, String>{};
  final _profileRequests = <String>{};
  final _timers = <Timer>[];
  bool _started = false;
  bool _disposed = false;
  Future<void>? _loadingConversations;
  String? conversationLoadError;

  /// Newest encrypted page per chat, kept on disk so chats open instantly next time.
  final _cachedPages = <String, List<Json>>{};
  Timer? _persistTimer;
  String? _cacheOwner;

  String get me => session.userId;
  Crypto get _crypto => Crypto.instance;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  // ───────── Lifecycle ─────────

  Future<void> start({bool loadList = true}) async {
    if (_started) return;
    _started = true;
    _bindRealtime();
    await _restoreCache(showList: loadList);
    if (loadList) await loadConversations();
  }

  Future<void> _restoreCache({required bool showList}) async {
    final owner = me;
    _cacheOwner = owner;
    final data = await ChatCache.read(owner);
    if (data == null || _disposed || me != owner) return;
    try {
      for (final entry in (data['keys'] as Json? ?? const {}).entries) {
        final item = entry.value as Json;
        _publicKeys.putIfAbsent(entry.key, () => item['k'] as String);
        if (item['o'] is String) _keyOwners.putIfAbsent(entry.key, () => item['o'] as String);
      }
      for (final raw in (data['profiles'] as List? ?? const [])) {
        final profile = Profile(raw as Json);
        profiles.putIfAbsent(profile.id, () => profile);
      }
      for (final entry in (data['pages'] as Json? ?? const {}).entries) {
        _cachedPages.putIfAbsent(entry.key, () => (entry.value as List).cast<Json>());
      }
      final summaries = (data['conversations'] as List? ?? const []).cast<Json>();
      if (showList && conversations.isEmpty && summaries.isNotEmpty) {
        ready = true;
        await _storeSummaries(summaries, replace: true, cached: true);
      }
    } catch (_) {}
  }

  void _persistSoon() {
    if (_cacheOwner == null || _cacheOwner != me) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(seconds: 2), () {
      final owner = _cacheOwner;
      if (owner == null || owner != me || _disposed) return;
      unawaited(ChatCache.write(owner, {
        'conversations': [for (final c in conversations.values) c.json],
        'profiles': [for (final p in profiles.values) p.json],
        'keys': {
          for (final e in _publicKeys.entries) e.key: {'k': e.value, if (_keyOwners[e.key] != null) 'o': _keyOwners[e.key]},
        },
        'pages': _cachedPages,
      }));
    });
  }

  void _cachePage(String conversationId, List<Json> wire, {bool replace = false}) {
    if (wire.isEmpty && !replace) return;
    final byId = {if (!replace) for (final m in _cachedPages[conversationId] ?? const <Json>[]) m['id'] as String: m};
    for (final m in wire) {
      byId[m['id'] as String] = m;
    }
    final ordered = byId.values.toList()..sort((a, b) => BigInt.parse(a['id'] as String).compareTo(BigInt.parse(b['id'] as String)));
    _cachedPages[conversationId] = ordered.length > 50 ? ordered.sublist(ordered.length - 50) : ordered;
    _persistSoon();
  }

  /// Shows the cached newest page of a chat (decrypted in memory) while the network page loads.
  Future<bool> _showCachedThread(String conversationId) async {
    final wire = _cachedPages[conversationId];
    if (wire == null || wire.isEmpty) return false;
    final decrypted = await _decrypt(wire.map((m) => _visibleWire(Json.from(m))).nonNulls.toList());
    final thread = threads.putIfAbsent(conversationId, Thread.new);
    if (_disposed || thread.loaded) return thread.loaded;
    final now = DateTime.now();
    thread.items = [...decrypted.where((m) => !m.isExpired(now)), ...thread.items.where((m) => m.local != null)];
    thread.hasMore = true;
    thread.loaded = true;
    thread.fromCache = true;
    loadProfiles(decrypted.map((m) => m.senderId));
    _changed();
    return true;
  }

  void stop() {
    _started = false;
    _persistTimer?.cancel();
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    realtime.disconnect();
  }

  @override
  void dispose() {
    _disposed = true;
    _voice?.dispose();
    stop();
    super.dispose();
  }

  // ───────── Keys and decryption ─────────

  void _remember(List<Recipient> devices) {
    for (final d in devices) {
      _publicKeys[d.deviceId] = d.identityKey;
    }
  }

  Future<void> _senderKeys(Iterable<String> deviceIds, {Set<String> wrappers = const {}}) async {
    final deviceId = session.deviceId;
    final keys = session.keys;
    if (deviceId != null && keys != null) {
      _publicKeys[deviceId] = keys.publicKey;
      _keyOwners[deviceId] = me;
    }
    final missing = deviceIds.toSet().where((id) => !_publicKeys.containsKey(id) || (wrappers.contains(id) && !_keyOwners.containsKey(id))).toList();
    if (missing.isEmpty) return;
    for (var i = 0; i < missing.length; i += 200) {
      final result = await api.post('/auth/device-keys/lookup', {'deviceIds': missing.sublist(i, (i + 200).clamp(0, missing.length))});
      for (final item in (result['devices'] as List).cast<Json>()) {
        final device = Recipient.fromJson(item);
        _publicKeys[device.deviceId] = device.identityKey;
        _keyOwners[device.deviceId] = item['userId'] as String;
      }
    }
  }

  /// Public keys of several devices (fetched once, then cached).
  Future<Map<String, String>> keysFor(Iterable<String> deviceIds) async {
    try {
      await _senderKeys(deviceIds);
    } catch (_) {}
    return _publicKeys;
  }

  void rememberKeys(List<Recipient> devices) => _remember(devices);

  /// The public key of one device (for opening call keys and status keys).
  Future<String?> publicKeyOf(String deviceId) async {
    await _senderKeys([deviceId]);
    return _publicKeys[deviceId];
  }

  Future<List<ChatMessage>> _decrypt(List<Json> wire) async {
    final keys = session.keys;
    final messages = wire.map(ChatMessage.fromWire).toList();
    final encrypted = messages.where((m) => m.ciphertext != null && m.sealedKey != null).toList();
    final wrappers = encrypted.map((m) => m.keySenderDeviceId).whereType<String>().toSet();
    final senders = encrypted.map((m) => m.keySenderDeviceId ?? m.senderDeviceId);
    try {
      await _senderKeys(senders, wrappers: wrappers);
    } catch (_) {}
    for (final m in messages) {
      if (m.ciphertext == null || m.deleted || m.kind == 'system') continue;
      if (m.sealedKey == null || keys == null) {
        m.unreadable = 'not_for_this_device';
        continue;
      }
      final wrap = m.keySenderDeviceId;
      final senderKey = wrap != null && _keyOwners[wrap] != me ? null : _publicKeys[wrap ?? m.senderDeviceId];
      if (senderKey == null) {
        m.unreadable = 'failed';
        continue;
      }
      try {
        m.body = _crypto.open(ciphertext: m.ciphertext!, nonce: m.nonce!, sealedKey: m.sealedKey!, senderIdentityKey: senderKey, receiver: keys);
      } catch (_) {
        m.unreadable = 'failed';
      }
    }
    return messages;
  }

  // ───────── Profiles ─────────

  Future<void> loadProfiles(Iterable<String> ids, {bool refresh = false}) async {
    final requested = ids.toSet().where((id) => (refresh || !profiles.containsKey(id)) && !_profileRequests.contains(id)).toList();
    if (requested.isEmpty || _disposed) return;
    _profileRequests.addAll(requested);
    try {
      for (var i = 0; i < requested.length && !_disposed; i += 50) {
        final batch = requested.sublist(i, (i + 50).clamp(0, requested.length));
        try {
          final result = await retryTemporary(() => api.post('/users/lookup', {'ids': batch}));
          if (_disposed) return;
          final users = (result['users'] as List).cast<Json>().map(Profile.new).toList();
          batch.forEach(profiles.remove);
          profiles.addEntries(users.map((p) => MapEntry(p.id, p)));
          _changed();
          _persistSoon();
        } on ApiError catch (error) {
          if (error.status != 404) continue;
          for (final id in batch) {
            if (_disposed) return;
            try {
              await refreshProfile(id);
            } on ApiError catch (error) {
              if (error.status == 404 && !_disposed && profiles.remove(id) != null) {
                _changed();
                _persistSoon();
              }
            } catch (_) {}
          }
        }
      }
    } finally {
      _profileRequests.removeAll(requested);
    }
  }

  Future<Profile> refreshProfile(String userId) async {
    final result = await api.get('/users/$userId');
    final p = Profile(result['user'] as Json);
    if (!_disposed) {
      profiles[userId] = p;
      _changed();
      _persistSoon();
    }
    return p;
  }

  String nameOf(String userId, {String you = 'You'}) => userId == me ? you : (profiles[userId]?.name ?? '…');

  bool isSelfChat(Conversation c) => !c.isGroup && c.peerId != null && c.peerId == me;

  /// A chat's name. Your chat with yourself shows your own name with "(You)", as WhatsApp does.
  String titleOf(Conversation c, {String fallback = '…', String you = 'You'}) {
    if (isSelfChat(c)) {
      final own = (profiles[me]?.name ?? session.user?['displayName'] as String? ?? '').trim();
      return own.isEmpty || own == '…' ? you : '$own ($you)';
    }
    return c.isGroup ? (c.group?['name'] as String? ?? fallback) : (profiles[c.peerId]?.name ?? fallback);
  }

  String? avatarOf(Conversation c) {
    if (isSelfChat(c)) return session.user?['avatarUrl'] as String?;
    if (c.isGroup) return c.group?['avatarUrl'] as String?;
    return profiles[c.peerId]?.avatarUrl;
  }

  // ───────── Conversations ─────────

  Future<void> _storeSummaries(List<Json> summaries, {bool replace = false, bool cached = false}) async {
    if (_disposed) return;
    final stamped = <String, Conversation>{};
    if (replace) conversations.clear();
    for (final s in summaries) {
      final id = s['id'] as String;
      if (id == activeId) {
        s['unreadCount'] = 0;
        s['markedUnread'] = false;
      }
      final wire = s['lastMessage'] as Json?;
      if (wire != null) s['lastMessage'] = _visibleWire(wire);
      final visible = s['lastMessage'] as Json?;
      conversations[id] = stamped[id] = Conversation(s, last: visible == null ? null : ChatMessage.fromWire(visible));
      receipts[id] = Receipts.fromJson(s['receipts'] as Json?);
    }
    _changed();
    if (!cached) {
      final people = summaries.expand((s) => [s['peerId'], (s['lastMessage'] as Json?)?['senderId']]).whereType<String>();
      unawaited(loadProfiles(people, refresh: replace));
    }
    _watchPresence();
    final lasts = await _decrypt(summaries.map((s) => s['lastMessage']).whereType<Json>().toList());
    for (final message in lasts) {
      if (_messageChanges.containsKey(message.id)) continue;
      final current = conversations[message.conversationId];
      if (current != null && identical(stamped[message.conversationId], current) && current.last?.id == message.id) current.last = message;
    }
    _changed();
  }

  List<Conversation> ordered({bool archived = false}) {
    final list = conversations.values.where((c) => c.archived == archived).toList();
    list.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return BigInt.parse(b.sortKey).compareTo(BigInt.parse(a.sortKey));
    });
    return list;
  }

  int get unreadChats => conversations.values.where((c) => !c.archived && (c.unreadCount > 0 || c.markedUnread)).length;

  Future<void> loadConversations() async {
    return _loadingConversations ??= () async {
      try {
        final fetched = <String, Json>{};
        String? cursor;
        do {
          final query = cursor == null ? '' : '?cursor=${Uri.encodeQueryComponent(cursor)}';
          final result = await retryTemporary(() => api.get('/chat/conversations$query'));
          if (_disposed) return;
          for (final summary in (result['conversations'] as List).cast<Json>()) {
            fetched.putIfAbsent(summary['id'] as String, () => summary);
          }
          final next = result['nextCursor'] as String?;
          if (cursor != null && next == cursor) throw StateError('Conversation cursor did not advance');
          cursor = next;
        } while (cursor != null);
        ready = true;
        loadFailed = false;
        conversationLoadError = null;
        await _storeSummaries(fetched.values.toList(), replace: true);
        _cachedPages.removeWhere((id, _) => !conversations.containsKey(id));
        _persistSoon();
      } catch (error) {
        loadFailed = true;
        conversationLoadError = error is ApiError ? error.code : null;
      } finally {
        ready = true;
        _loadingConversations = null;
        _changed();
      }
    }();
  }

  Future<Json?> reload(String conversationId, {bool throwOnFailure = false}) async {
    final request = _pinReloads[conversationId] = Object();
    try {
      final data = await retryTemporary(() => api.get('/chat/conversations/$conversationId')) as Json;
      await _storeSummaries([data['conversation'] as Json]);
      members[conversationId] = (data['members'] as List).map((m) => Member(m['userId'] as String, m['role'] as String)).toList();
      if (data['pinnedMessages'] case final List raw) {
        final rows = raw.cast<Json>();
        final messages = await _decrypt(rows.map((row) => row['message'] as Json).toList());
        if (_disposed) return null;
        final expiry = {for (final row in rows) (row['message'] as Json)['id']: DateTime.tryParse(row['expiresAt'] as String? ?? '')};
        if (_pinReloads[conversationId] == request) {
          pins[conversationId] = [
            for (final message in messages)
              if (!message.deleted && !_messageChanges.containsKey(message.id))
                ChatPin(message.id, message: message, expiresAt: expiry[message.id]),
          ];
        }
      } else if (!_disposed && _pinReloads[conversationId] == request) {
        pins[conversationId] = (data['pinnedMessageIds'] as List? ?? []).cast<String>().map(ChatPin.new).toList();
      }
      loadProfiles(members[conversationId]!.map((m) => m.userId));
      _deviceCache.remove(conversationId);
      _changed();
      return data;
    } on ApiError catch (error) {
      if (error.status == 404) {
        conversations.remove(conversationId);
        pins.remove(conversationId);
        if (activeId == conversationId) activeId = null;
        _changed();
        return null;
      }
      if (throwOnFailure) rethrow;
      return null;
    } finally {
      if (_pinReloads[conversationId] == request) _pinReloads.remove(conversationId);
    }
  }

  Future<void> open(String? conversationId, {bool floating = false}) async {
    activeId = conversationId;
    if (conversationId == null) return;
    final summary = reload(conversationId, throwOnFailure: !conversations.containsKey(conversationId));
    final thread = threads[conversationId];
    if (thread?.loaded != true && conversations.containsKey(conversationId) && await _showCachedThread(conversationId)) {
      unawaited(summary.catchError((_) => null));
      unawaited(loadOlder(conversationId, initial: true).catchError((_) {}));
    } else if (thread?.loaded != true) {
      await Future.wait([summary, loadOlder(conversationId, initial: true)]);
    } else {
      unawaited(_loadNewer(conversationId));
      unawaited(loadOlder(conversationId, initial: true).catchError((_) {}));
      if (!conversations.containsKey(conversationId)) {
        await summary;
      } else {
        unawaited(summary.catchError((_) => null));
      }
    }
    if (!conversations.containsKey(conversationId)) throw ApiError(0, 'unavailable', 'Could not load this chat.');
    markRead(conversationId);
  }

  Future<void> loadOlder(String conversationId, {bool initial = false}) async {
    if (_disposed) return;
    final thread = threads.putIfAbsent(conversationId, Thread.new);
    if (thread.pageRequest case final pending?) return pending;
    final oldest = thread.items.where((m) => m.local == null).firstOrNull;
    if (!initial && (!thread.hasMore || oldest == null)) return;
    final cursor = initial ? '' : '&before=${oldest!.id}';
    thread.olderFailed = false;
    final request = _loadPage(conversationId, thread, 'limit=50$cursor', older: true);
    thread.pageRequest = request.then<void>((_) {});
    _changed();
    try {
      await thread.pageRequest;
    } finally {
      thread.pageRequest = null;
      _changed();
    }
  }

  Future<String?> _loadPage(String conversationId, Thread thread, String query, {required bool older}) async {
    try {
      final initial = older && !query.contains('before=');
      final previous = initial ? thread.items.where((m) => m.local == null).map((m) => m.id).toSet() : const <String>{};
      final page = await retryTemporary(() => api.get('/chat/conversations/$conversationId/messages?$query')) as Json;
      final raw = (page['messages'] as List).cast<Json>();
      final wire = raw.map(_visibleWire).nonNulls.toList();
      final before = query.contains('before=');
      final decrypted = await _decrypt(wire);
      if (_disposed || !identical(threads[conversationId], thread)) return null;
      if (!before) _cachePage(conversationId, wire.map(_visibleWire).nonNulls.toList(), replace: initial);
      loadProfiles(decrypted.map((m) => m.senderId));
      if (thread.fromCache && older && !before) {
        thread.fromCache = false;
        final cachedNewest = thread.items.where((m) => m.local == null).lastOrNull;
        final overlaps = cachedNewest == null || decrypted.isEmpty || page['hasMore'] != true ||
            !newer(decrypted.first.id, cachedNewest.id);
        // More than a page arrived while away: start from the network page instead of leaving a gap.
        if (!overlaps) thread.items = thread.items.where((m) => m.local != null).toList();
        thread.loaded = false;
      }
      final messages = {for (final m in thread.items.where((m) => m.local == null)) m.id: m};
      if (initial) {
        final incoming = raw.map((m) => m['id']).toSet();
        final oldest = raw.firstOrNull?['id'] as String?;
        messages.removeWhere((id, _) => previous.contains(id) && !incoming.contains(id) &&
            (page['hasMore'] != true || (oldest != null && !newer(oldest, id))));
      }
      for (final message in decrypted) {
        if (_messageChanges.containsKey(message.id) && _messageChanges[message.id] == null) continue;
        final at = _messageChanges[message.id];
        if (at != null) {
          messages[message.id] = message.deletedNotice(at);
          continue;
        }
        final known = messages[message.id];
        if (known?.body == null || message.unreadable == null || known?.editedAt != message.editedAt) {
          messages[message.id] = message;
        }
      }
      final ordered = messages.values.toList()..sort((a, b) => BigInt.parse(a.id).compareTo(BigInt.parse(b.id)));
      thread.items = [...ordered, ...thread.items.where((m) => m.local != null)];
      final hasMore = page['hasMore'] == true;
      if (older && (!thread.loaded || before || decrypted.firstOrNull?.id == ordered.firstOrNull?.id)) {
        thread.hasMore = hasMore;
      }
      final lastSynced = raw.lastOrNull?['id'] as String?;
      if (!before && lastSynced != null && (!older || thread.latestSyncedId == null)) thread.latestSyncedId = lastSynced;
      thread.loaded = true;
      final newest = ordered.lastOrNull;
      final summary = conversations[conversationId];
      if (newest != null && summary != null && (summary.last == null || newer(newest.id, summary.last!.id))) summary.last = newest;
      receipts[conversationId] = Receipts.fromJson(page['receipts'] as Json?);
      _changed();
      _acknowledgeDelivery(conversationId);
      return hasMore ? lastSynced : null;
    } catch (_) {
      if (older && thread.loaded) thread.olderFailed = true;
      rethrow;
    }
  }

  Future<void> _loadNewer(String conversationId) async {
    final thread = threads[conversationId];
    if (_disposed || thread == null) return;
    if (thread.catchUpRequest case final pending?) {
      thread.catchUpAgain = true;
      return pending;
    }
    final request = () async {
      try {
        if (thread.pageRequest case final pending?) await pending;
        do {
          thread.catchUpAgain = false;
          var cursor = thread.latestSyncedId;
          if (!thread.loaded || cursor == null) {
            await loadOlder(conversationId, initial: true);
            continue;
          }
          while (cursor != null && !_disposed && identical(threads[conversationId], thread)) {
            cursor = await _loadPage(conversationId, thread, 'after=$cursor&limit=100', older: false);
          }
        } while (thread.catchUpAgain && !_disposed && identical(threads[conversationId], thread));
      } catch (_) {
        // Keep the visible history. Reconnect or the next message event triggers another catch-up.
      }
    }();
    thread.catchUpRequest = request;
    try {
      await request;
    } finally {
      thread.catchUpRequest = null;
    }
  }

  static final _none = ChatMessage(id: '0', conversationId: '', senderId: '', senderDeviceId: '', kind: 'text', createdAt: '1970-01-01T00:00:00Z');

  // ───────── Receipts ─────────

  String? _latestFromOthers(String conversationId) {
    final fromThread = threads[conversationId]?.items.lastWhere((m) => m.local == null && m.senderId != me, orElse: () => _none);
    final t = fromThread == null || identical(fromThread, _none) ? null : fromThread.id;
    final last = conversations[conversationId]?.last;
    final s = last != null && last.senderId != me ? last.id : null;
    if (t != null && s != null) return newer(t, s) ? t : s;
    return t ?? s;
  }

  bool appVisible = true;

  /// Called when a chat is read here, so the phone clears its notifications for it.
  void Function(String conversationId)? onRead;

  void markRead(String conversationId) {
    if (!appVisible || activeId != conversationId) return;
    onRead?.call(conversationId);
    final summary = conversations[conversationId];
    if (summary != null && !summary.active) return;
    if (summary != null && (summary.unreadCount > 0 || summary.markedUnread)) {
      summary.json['unreadCount'] = 0;
      summary.json['markedUnread'] = false;
      _changed();
    }
    final latest = _latestFromOthers(conversationId);
    final sent = _readSent[conversationId];
    if (latest == null || (sent != null && !newer(latest, sent))) return;
    _readSent[conversationId] = latest;
    api.post('/chat/conversations/$conversationId/read', {'messageId': latest}).catchError((_) => _readSent.remove(conversationId));
  }

  void _acknowledgeDelivery(String conversationId) {
    final latest = _latestFromOthers(conversationId);
    final sent = _deliveredSent[conversationId];
    if (latest == null || (sent != null && !newer(latest, sent))) return;
    _deliveredSent[conversationId] = latest;
    api.post('/chat/conversations/$conversationId/delivered', {'messageId': latest}).catchError((_) => _deliveredSent.remove(conversationId));
  }

  // ───────── Sending ─────────

  Future<List<Recipient>> _devicesFor(String conversationId, {bool fresh = false}) async {
    if (!fresh && _deviceCache.containsKey(conversationId)) return _deviceCache[conversationId]!;
    final result = await retryTemporary(() => api.get('/chat/conversations/$conversationId/devices${fresh ? '?fresh=1' : ''}'));
    final devices = (result['devices'] as List).map((d) => Recipient.fromJson(d as Json)).toList();
    _deviceCache[conversationId] = devices;
    _remember(devices);
    return devices;
  }

  List<Recipient> _withSelf(List<Recipient> devices) {
    final keys = session.keys!;
    final list = [...devices];
    if (!list.any((d) => d.deviceId == session.deviceId)) list.add(Recipient(deviceId: session.deviceId!, identityKey: keys.publicKey));
    return list;
  }

  /// Encrypts for every device and posts; re-encrypts once if someone linked or removed a device meanwhile.
  Future<T> sealAndPost<T>(String conversationId, Json body, Future<T> Function(Sealed sealed) post) async {
    final keys = session.keys;
    if (keys == null) throw StateError('Device keys are not ready');
    try {
      return await post(_crypto.seal(body, keys, _withSelf(await _devicesFor(conversationId))));
    } on ApiError catch (error) {
      if (error.code != 'devices_changed') rethrow;
      final listed = (error.details?['devices'] as List?)?.map((d) => Recipient.fromJson(d as Json)).toList();
      final devices = listed ?? await _devicesFor(conversationId, fresh: true);
      _deviceCache[conversationId] = devices;
      _remember(devices);
      return post(_crypto.seal(body, keys, _withSelf(devices)));
    }
  }

  void _upsert(String conversationId, ChatMessage message, {String? replaceId}) {
    if (_messageChanges.containsKey(message.id)) {
      final at = _messageChanges[message.id];
      if (at == null) return;
      message = message.deletedNotice(at);
    }
    final thread = threads.putIfAbsent(conversationId, Thread.new);
    thread.items = thread.items.where((m) => m.id != message.id && m.id != replaceId).toList()..add(message);
    thread.items.sort((a, b) {
      if (a.local != null && b.local == null) return 1;
      if (a.local == null && b.local != null) return -1;
      if (a.local != null && b.local != null) return 0;
      return BigInt.parse(a.id).compareTo(BigInt.parse(b.id));
    });
    final summary = conversations[conversationId];
    if (summary != null && message.local == null && (summary.last == null || !newer(summary.last!.id, message.id))) summary.last = message;
    _changed();
  }

  Map<String, String?> groupMentionAliases(String conversationId) {
    if (conversations[conversationId]?.isGroup != true) return const {};
    return mentionAliases([
      for (final member in members[conversationId] ?? const <Member>[])
        ?(profiles[member.userId] ?? (member.userId == me && session.user != null ? Profile(session.user!) : null)),
    ]);
  }

  Future<void> _send(String conversationId, String kind, Json body, {String? replyToId, String? requestId, ChatMessage? retry, int forwardedCount = 0, Future<({Json? body, List<String> mediaIds})> Function(String localId)? prepare}) async {
    if (_disposed || session.deviceId == null) throw StateError('This device signed out');
    final text = body['text'];
    final mentions = text is String && text.contains('@')
        ? (retry == null ? null : readMentions(text, body['mentions'])) ??
            findMentions(text, groupMentionAliases(conversationId)).take(256).toList()
        : null;
    final mentionIds = (retry?.forwardedCount ?? forwardedCount) == 0
        ? mentions?.map((mention) => mention.userId).toSet() ?? const <String>{} : const <String>{};
    body = {...body}..remove('mentions');
    if (mentions != null) body['mentions'] = mentions.map((mention) => mention.toJson()).toList();
    final clientMessageId = retry?.id.substring(6) ?? requestId ?? _crypto.clientMessageId();
    final localId = 'local:$clientMessageId';
    final optimistic = retry?.copyWith(local: 'sending') ??
        ChatMessage(
          id: localId,
          conversationId: conversationId,
          senderId: me,
          senderDeviceId: session.deviceId!,
          kind: kind,
          replyToId: replyToId,
          createdAt: DateTime.now().toUtc().toIso8601String(),
          body: body,
          local: 'sending',
          forwardedCount: forwardedCount,
        );
    _upsert(conversationId, optimistic);
    try {
      final prepared = prepare != null ? await prepare(localId) : (body: null, mediaIds: <String>[]);
      if (_disposed || session.deviceId != optimistic.senderDeviceId) return;
      final finalBody = {...body, ...?prepared.body};
      final result = await sealAndPost(
        conversationId,
        finalBody,
        (sealed) => retryTemporary(() {
          if (_disposed || session.deviceId != optimistic.senderDeviceId) throw StateError('This device signed out');
          return api.post('/chat/conversations/$conversationId/messages', {
          'clientMessageId': clientMessageId,
          'kind': kind,
          ...sealed.toJson(),
          'mediaIds': prepared.mediaIds,
          if (mentionIds.isNotEmpty) 'mentionIds': mentionIds.toList(),
          'forwardedCount': optimistic.forwardedCount,
          if (optimistic.replyToId != null) 'replyToId': optimistic.replyToId,
          });
        }),
      );
      if (_disposed || session.deviceId != optimistic.senderDeviceId) return;
      _uploadRetries.remove(localId);
      final message = ChatMessage.fromWire(result['message'] as Json)..body = finalBody;
      _upsert(conversationId, message, replaceId: localId);
      _readSent[conversationId] = message.id;
    } catch (error) {
      if (_disposed || session.deviceId != optimistic.senderDeviceId) return;
      if (prepare != null) _uploadRetries[localId] = prepare;
      _upsert(conversationId, optimistic.copyWith(local: 'failed'));
      debugPrint('Talkie message send failed: ${error is ApiError ? '${error.status} ${error.code}' : error.runtimeType}');
      rethrow;
    } finally {
      uploads.remove(localId);
    }
  }

  bool canRetrySend(ChatMessage message) => message.local == 'failed' &&
      (message.kind == 'text' || _uploadRetries.containsKey(message.id));

  Future<void> retrySend(ChatMessage message) async {
    final current = threads[message.conversationId]?.items.where((m) => m.id == message.id).firstOrNull;
    if (current == null || !canRetrySend(current)) return;
    await _send(current.conversationId, current.kind, current.body!, retry: current, prepare: _uploadRetries[current.id]);
  }

  void discardFailed(ChatMessage message) {
    threads[message.conversationId]?.items.removeWhere((item) => item.id == message.id && item.local == 'failed');
    _uploadRetries.remove(message.id);
    _changed();
  }

  void setProgress(String localId, double? value) {
    if (value == null) {
      uploads.remove(localId);
    } else {
      uploads[localId] = value;
    }
    _changed();
  }

  Future<void> sendText(String conversationId, String text, {String? replyToId, String? replyMediaId, ChatMessage? retry, String? requestId,
    Json? linkPreview, bool omitLinkPreview = false}) {
    final url = previewUrl(text);
    final ready = !omitLinkPreview && linkPreview != null && utf8.encode(text).length <= 24000 && LinkPreview.fromBody(linkPreview, text) != null ? linkPreview : null;
    return _send(conversationId, 'text', {'v': 1, 'text': text, if (replyToId != null && replyMediaId != null) 'replyMediaId': replyMediaId,
      'linkPreview': ?ready},
      replyToId: replyToId, retry: retry, requestId: requestId,
      prepare: url == null || ready != null || omitLinkPreview ? null : (_) async {
        final preview = await fetchLinkPreview(text, url);
        return (body: preview == null ? null : {'linkPreview': preview}, mediaIds: <String>[]);
      });
  }

  bool canSendTo(Conversation conversation) {
    if (!conversation.active) return false;
    if (!conversation.isGroup) return profiles[conversation.peerId]?.blockedByMe != true;
    return conversation.group?['sendPolicy'] != 'admins' || conversation.isAdmin;
  }

  Future<void> forwardText(String conversationId, ChatMessage message) => forward(conversationId, message);

  static const forwardableKinds = {'text', 'image', 'video', 'document', 'audio', 'voice', 'sticker', 'location', 'contact'};

  /// Whether [message] can be forwarded (opened here, not a poll, call or system event).
  static bool canForward(ChatMessage message) =>
      !message.deleted && message.local == null && message.unreadable == null && message.body != null && forwardableKinds.contains(message.kind);

  /// Forwards text or media. Files are copied on the server (still encrypted) so the forward
  /// keeps working if the original is deleted; the file keys travel inside the new encrypted message.
  Future<void> forward(String conversationId, ChatMessage message, {String? mediaId}) {
    final body = Json.from(message.body!)..remove('replyTo')..remove('replyMediaId');
    final attachments = mediaId == null ? message.attachments
        : message.attachments.where((item) => item['mediaId'] == mediaId).toList();
    if (mediaId != null && attachments.isEmpty) throw StateError('Media is no longer available');
    final kind = mediaId != null && (message.kind == 'image' || message.kind == 'video')
        ? (message.kind == 'video' || (attachments.single['mime'] as String? ?? '').startsWith('video/') ? 'video' : 'image')
        : message.kind;
    if (mediaId != null) body['attachments'] = attachments;
    final count = (message.forwardedCount + 1).clamp(1, 100);
    if (attachments.isEmpty) return _send(conversationId, message.kind, body, forwardedCount: count);
    return _send(conversationId, kind, body, forwardedCount: count, prepare: (_) async {
      final copies = <Json>[];
      for (final attachment in attachments) {
        final original = attachment['mediaId'] as String?;
        if (original == null) {
          copies.add(attachment);
          continue;
        }
        final copied = await retryTemporary(() => api.post('/media/files/$original/forward'));
        copies.add({...attachment, 'mediaId': copied['mediaId'] as String});
      }
      return (body: <String, dynamic>{'attachments': copies}, mediaIds: [for (final a in copies) if (a['mediaId'] is String) a['mediaId'] as String]);
    });
  }

  /// Sends a message whose attachment is uploaded first (see media.dart).
  Future<void> sendWithUpload(String conversationId, String kind, Json body, Future<({Json? body, List<String> mediaIds})> Function(String localId) prepare, {String? replyToId}) =>
      _send(conversationId, kind, body, replyToId: replyToId, prepare: prepare);

  Future<void> sendPoll(String conversationId, String question, List<String> options, bool multiple) =>
      _send(conversationId, 'poll', {'v': 1, 'poll': {'question': question, 'options': options, 'multiple': multiple}});

  Future<void> editPoll(ChatMessage message, String question, List<String> options, bool multiple) async {
    final body = <String, dynamic>{...?message.body, 'v': 1, 'poll': {'question': question, 'options': options, 'multiple': multiple}};
    final result = await sealAndPost(message.conversationId, body, (sealed) => api.patch('/chat/messages/${message.id}', {
      ...sealed.toJson(), 'pollRevision': message.editedAt,
    }));
    _upsert(message.conversationId, ChatMessage.fromWire(result['message'] as Json)..body = body);
  }

  Future<void> vote(String conversationId, String messageId, List<int> options, {String? pollRevision}) async {
    final message = threads[conversationId]?.items.where((m) => m.id == messageId).firstOrNull;
    final previous = message?.pollVotes;
    List<MapEntry<int, List<String>>>? optimistic;
    if (message != null) {
      final tallies = {for (final t in previous ?? <MapEntry<int, List<String>>>[]) t.key: t.value.where((u) => u != me).toList()};
      for (final o in options) {
        tallies.putIfAbsent(o, () => []).add(me);
      }
      optimistic = tallies.entries.where((e) => e.value.isNotEmpty).toList();
      message.pollVotes = optimistic;
      _changed();
    }
    try {
      await api.put('/chat/messages/$messageId/vote', {'options': options, 'pollRevision': pollRevision});
    } catch (error) {
      if (!_disposed && message != null && identical(findMessage(conversationId, messageId), message) &&
          identical(message.pollVotes, optimistic)) {
        message.pollVotes = previous;
        _changed();
      }
      if (!_disposed && error is ApiError && error.details?['reason'] == 'poll_changed') {
        unawaited(_refreshMessage(conversationId, messageId));
      }
      rethrow;
    }
  }

  Future<void> editText(String conversationId, String messageId, String text, {Json? linkPreview, bool omitLinkPreview = false}) async {
    final previous = findMessage(conversationId, messageId)?.body;
    final replyMediaId = previous?['replyMediaId'];
    final url = previewUrl(text);
    final oldPreview = previous?['linkPreview'];
    final preview = omitLinkPreview || utf8.encode(text).length > 24000 ? null
        : LinkPreview.fromBody(linkPreview, text) != null ? linkPreview
        : LinkPreview.fromBody(oldPreview, text) != null ? oldPreview
        : url == null ? null : await fetchLinkPreview(text, url);
    final body = {'v': 1, 'text': text, if (replyMediaId is String) 'replyMediaId': replyMediaId, 'linkPreview': ?preview,
      if (text.contains('@')) 'mentions': findMentions(text, groupMentionAliases(conversationId)).take(256).map((mention) => mention.toJson()).toList()};
    final result = await sealAndPost(conversationId, body, (sealed) => api.patch('/chat/messages/$messageId', sealed.toJson()));
    _upsert(conversationId, ChatMessage.fromWire(result['message'] as Json)..body = body);
  }

  final _messageChanges = <String, String?>{};

  Json? _visibleWire(Json message) {
    if (ChatMessage.hasExpired(message['expiresAt'], DateTime.now())) return null;
    final id = message['id'];
    if (!_messageChanges.containsKey(id)) return message;
    final at = _messageChanges[id];
    return at == null ? null : {
      'id': id, 'conversationId': message['conversationId'], 'senderId': message['senderId'],
      'senderDeviceId': message['senderDeviceId'], 'kind': message['kind'],
      'createdAt': message['createdAt'], 'expiresAt': message['expiresAt'], 'deletedAt': at,
    };
  }

  void _applyMessageChange(String conversationId, String messageId, String? deletedAt) {
    if (_disposed) return;
    // A private hide also applies to any later "deleted for everyone" notice.
    if (_messageChanges.containsKey(messageId) && _messageChanges[messageId] == null) return;
    _messageChanges[messageId] = deletedAt;
    final thread = threads[conversationId];
    final summary = conversations[conversationId];
    final current = thread?.items.where((m) => m.id == messageId).firstOrNull;
    final last = summary?.last;
    final quoted = _fetched[messageId] ?? current ?? (last?.id == messageId ? last : null);
    _fetched[messageId] = deletedAt == null ? null : quoted?.deletedNotice(deletedAt);
    if (_cachedPages[conversationId] case final page?) {
      _cachedPages[conversationId] = page.map(_visibleWire).nonNulls.toList();
    }
    if (deletedAt == null) {
      thread?.items.removeWhere((m) => m.id == messageId);
      if (last?.id == messageId) {
        summary!.last = thread?.items.where((m) => m.local == null).lastOrNull;
        summary.json['lastMessage'] = null;
        unawaited(reload(conversationId).catchError((_) => null));
      }
    } else {
      final existing = current ?? (last?.id == messageId ? last : null);
      if (summary?.json['lastMessage'] case final Json wire when wire['id'] == messageId) {
        summary!.json['lastMessage'] = _visibleWire(wire);
      }
      if (existing != null) _upsert(conversationId, existing.deletedNotice(deletedAt));
    }
    pins[conversationId]?.removeWhere((pin) => pin.id == messageId);
    _persistSoon();
    _changed();
  }

  Future<void> deleteMessage(String conversationId, String messageId, String scope) async {
    final result = await api.delete('/chat/messages/$messageId?scope=$scope') as Json;
    if (scope == 'me') {
      _applyMessageChange(conversationId, messageId, null);
    } else if (result['deletedAt'] case final String at) {
      _applyMessageChange(conversationId, messageId, at);
    } else {
      await _refreshMessage(conversationId, messageId);
    }
  }

  Future<void> react(String conversationId, String messageId, String? emoji) async {
    final m = threads[conversationId]?.items.where((m) => m.id == messageId).firstOrNull;
    if (m != null) {
      final reactions = m.reactions.map((r) => Reaction(r.emoji, r.userIds.where((u) => u != me).toList())).where((r) => r.userIds.isNotEmpty).toList();
      if (emoji != null) {
        final existing = reactions.where((r) => r.emoji == emoji).firstOrNull;
        if (existing != null) {
          existing.userIds.add(me);
        } else {
          reactions.add(Reaction(emoji, [me]));
        }
      }
      m.reactions = reactions;
      _changed();
    }
    await api.put('/chat/messages/$messageId/reaction', {'emoji': emoji});
  }

  Future<void> star(String conversationId, String messageId, bool starred) async {
    await api.put('/chat/messages/$messageId/star', {'starred': starred});
    await _refreshMessage(conversationId, messageId);
  }

  /// Messages you starred, newest star first, across all chats.
  Future<List<ChatMessage>> starredMessages() async {
    final data = await retryTemporary(() => api.get('/chat/starred')) as Json;
    final messages = await _decrypt((data['messages'] as List).cast<Json>());
    loadProfiles(messages.map((m) => m.senderId));
    return messages;
  }

  List<ChatPin> activePins(String conversationId) {
    final now = DateTime.now();
    return (pins[conversationId] ?? const <ChatPin>[]).where((pin) => !pin.expired(now)).toList();
  }

  Future<void> changePins(String conversationId, List<String> ids, {required bool pinned, int? seconds}) async {
    if (ids.length == 1) {
      await api.put('/chat/messages/${ids.single}/pin', {'pinned': pinned, 'seconds': seconds});
    } else {
      await api.put('/chat/conversations/$conversationId/pins', {'messageIds': ids, 'pinned': pinned, 'seconds': seconds});
    }
    await reload(conversationId);
  }

  Future<void> _refreshMessage(String conversationId, String messageId) async {
    try {
      final result = await api.get('/chat/messages/$messageId');
      final decrypted = await _decrypt([result['message'] as Json]);
      _upsert(conversationId, decrypted.first);
    } on ApiError catch (error) {
      if (error.status == 404) {
        threads[conversationId]?.items.removeWhere((m) => m.id == messageId);
        _changed();
      }
    }
  }

  final _fetched = <String, ChatMessage?>{};

  /// A single message (for reply previews outside the loaded page).
  Future<ChatMessage?> fetchMessage(String messageId) async {
    if (_fetched.containsKey(messageId)) {
      final cached = _fetched[messageId];
      return cached?.isExpired(DateTime.now()) == true ? null : cached;
    }
    try {
      final result = await api.get('/chat/messages/$messageId');
      final message = (await _decrypt([result['message'] as Json])).first;
      if (message.isExpired(DateTime.now())) return null;
      if (_messageChanges.containsKey(messageId)) {
        final at = _messageChanges[messageId];
        return at == null ? null : message.deletedNotice(at);
      }
      return _fetched[messageId] = message;
    } catch (_) {
      return null;
    }
  }

  final _requested = <String>{};

  /// Fetches a quoted message once, then redraws.
  void requestMessage(String messageId) {
    if (!_requested.add(messageId)) return;
    fetchMessage(messageId).then((m) {
      if (m != null) _changed();
    });
  }

  ChatMessage? findMessage(String conversationId, String messageId) {
    final message = threads[conversationId]?.items.where((m) => m.id == messageId).firstOrNull ?? _fetched[messageId];
    return message?.isExpired(DateTime.now()) == true ? null : message;
  }

  // ───────── Create and manage ─────────

  Future<String> startDirect(String userId) async {
    final result = await api.post('/chat/conversations/direct', {'userId': userId});
    await _storeSummaries([result['conversation'] as Json]);
    return result['conversation']['id'] as String;
  }

  Future<String> createGroup(String name, List<String> memberIds) async {
    final result = await api.post('/chat/groups', {'name': name, 'description': '', 'memberIds': memberIds});
    await _storeSummaries([result['conversation'] as Json]);
    return result['conversation']['id'] as String;
  }

  Future<void> updateSettings(String conversationId, Json settings) async {
    final result = await api.patch('/chat/conversations/$conversationId/settings', settings);
    await _storeSummaries([result['conversation'] as Json]);
  }

  /// Removes a chat from this device (deleted, or gone).
  void _forget(String conversationId) {
    conversations.remove(conversationId);
    threads.remove(conversationId);
    pins.remove(conversationId);
    _pinReloads.remove(conversationId);
    _cachedPages.remove(conversationId);
    _persistSoon();
    if (activeId == conversationId) activeId = null;
    _changed();
  }

  /// From the chat list ("Mark as read"): no unread badge, and the others see their messages as read.
  Future<void> markConversationRead(String conversationId) async {
    final summary = conversations[conversationId];
    if (summary == null) return;
    onRead?.call(conversationId);
    final wasMarked = summary.markedUnread;
    summary.json['unreadCount'] = 0;
    summary.json['markedUnread'] = false;
    _changed();
    if (wasMarked) await updateSettings(conversationId, {'markedUnread': false});
    final last = summary.last;
    if (last != null && last.local == null && last.senderId != me && summary.active) {
      _readSent[conversationId] = last.id;
      await api.post('/chat/conversations/$conversationId/read', {'messageId': last.id}).catchError((_) => _readSent.remove(conversationId));
    }
  }

  /// "Clear chat": hides all messages up to now, for me only.
  Future<void> clearChat(String conversationId) async {
    await api.post('/chat/conversations/$conversationId/clear');
    threads.remove(conversationId);
    pins.remove(conversationId);
    _pinReloads.remove(conversationId);
    _cachedPages.remove(conversationId);
    _persistSoon();
    conversations[conversationId]?.last = null;
    _changed();
    await loadOlder(conversationId, initial: true);
  }

  /// "Delete chat": clears it for me and removes it from my list until someone writes again.
  Future<void> deleteConversation(String conversationId) async {
    await api.delete('/chat/conversations/$conversationId');
    _forget(conversationId);
  }

  Future<void> setDisappearing(String conversationId, int? seconds) async {
    await api.put('/chat/conversations/$conversationId/disappearing', {'seconds': seconds});
    await reload(conversationId);
  }

  Future<void> updateGroup(String conversationId, Json changes) async {
    await api.patch('/chat/groups/$conversationId', changes);
    await reload(conversationId);
  }

  Future<void> addMembers(String conversationId, List<String> userIds) async {
    await api.post('/chat/groups/$conversationId/members', {'userIds': userIds});
    await reload(conversationId);
  }

  Future<void> setRole(String conversationId, String userId, String role) async {
    await api.put('/chat/groups/$conversationId/members/$userId/role', {'role': role});
    await reload(conversationId);
  }

  /// Removes a member; with my own id this is "Exit group".
  Future<void> removeMember(String conversationId, String userId) async {
    await api.delete('/chat/groups/$conversationId/members/$userId');
    await reload(conversationId);
  }

  Future<String> inviteLink(String conversationId) async {
    final result = await api.post('/chat/groups/$conversationId/invite-link');
    return result['code'] as String;
  }

  Future<void> setBlocked(String userId, bool blocked) async {
    if (blocked) {
      await api.put('/users/me/blocks/$userId');
    } else {
      await api.delete('/users/me/blocks/$userId');
    }
    await refreshProfile(userId);
  }

  Future<void> setContact(String userId, bool contact) async {
    if (contact) {
      await api.put('/users/me/contacts/$userId', {});
    } else {
      await api.delete('/users/me/contacts/$userId');
    }
    await refreshProfile(userId);
  }

  Future<void> report(String userId, String reason, String note, bool block) async {
    await api.post('/users/$userId/report', {'reason': reason, 'note': note, 'block': block});
    if (block) await refreshProfile(userId);
  }

  /// Who read and who received one of my messages.
  Future<({List<String> readBy, List<String> deliveredTo})> messageInfo(String messageId) async {
    final result = await api.get('/chat/messages/$messageId/info');
    final readBy = List<String>.from(result['readBy'] as List);
    final deliveredTo = List<String>.from(result['deliveredTo'] as List);
    await loadProfiles([...readBy, ...deliveredTo]);
    return (readBy: readBy, deliveredTo: deliveredTo);
  }

  /// Safety number with the other person's first device, or null when they have no keys yet.
  /// Security code over every device of both people (same as the web), so it matches on any of their devices.
  Future<String?> safetyNumber(String userId) async {
    if (session.keys == null) return null;
    Future<String> keysOf(String id) async {
      final result = await api.get('/auth/users/$id/device-keys');
      final keys = [for (final d in (result['devices'] as List).cast<Json>()) d['identityKey'] as String]..sort();
      return keys.join(',');
    }
    final both = await Future.wait([keysOf(me), keysOf(userId)]);
    if (both[0].isEmpty || both[1].isEmpty) return null;
    return Crypto.instance.safetyNumber(both[0], both[1]);
  }

  // ───────── Live updates ─────────

  void _watchPresence() {
    if (realtime.socket?.connected != true) return;
    final peers = conversations.values.map((c) => c.peerId).whereType<String>().take(300).toList();
    if (peers.isEmpty) return;
    realtime.emitAck('presence:watch', peers, (states) {
      if (states is! List) return;
      for (final s in states) {
        online[s['userId'] as String] = s['online'] == true;
      }
      _changed();
    });
  }

  Timer? _typingTimer;
  void setTyping(String conversationId, bool active) {
    realtime.emit('typing', {'conversationId': conversationId, 'active': active});
    _typingTimer?.cancel();
    if (active) _typingTimer = Timer(const Duration(seconds: 4), () => realtime.emit('typing', {'conversationId': conversationId, 'active': false}));
  }

  List<String> typingIn(String conversationId) => (typing[conversationId] ?? {}).keys.toList();

  /// Other features (calls, status) listen to live events through this.
  final _extra = <String, List<void Function(Json)>>{};

  /// Listens to a live event; returns a function that stops listening.
  void Function() on(String event, void Function(Json) handler) {
    final list = _extra[event];
    if (list == null) {
      _extra[event] = [handler];
      realtime.socket?.on(event, (data) => _dispatch(event, data));
    } else {
      list.add(handler);
    }
    return () => _extra[event]?.remove(handler);
  }

  void _dispatch(String event, dynamic data) {
    for (final h in [...?_extra[event]]) {
      h(_asJson(data));
    }
  }

  static Json _asJson(dynamic data) => data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};

  void _bindRealtime() {
    final socket = realtime.connect();
    for (final event in _extra.keys) {
      socket.on(event, (d) => _dispatch(event, d));
    }
    socket.on('connect', (_) {
      _watchPresence();
      loadConversations().then((_) {
        if (activeId case final id?) {
          _loadNewer(id);
          unawaited(reload(id).catchError((_) => null));
          unawaited(loadOlder(id, initial: true).catchError((_) {}));
        }
      }).catchError((_) {});
    });

    socket.on('chat:message', (raw) async {
      final data = _asJson(raw);
      final conversationId = data['conversationId'] as String;
      final senderId = data['senderId'] as String;
      final messageId = data['messageId'] as String;
      try {
        if (!conversations.containsKey(conversationId)) {
          await reload(conversationId);
        } else if (threads[conversationId]?.loaded == true) {
          await _loadNewer(conversationId);
        } else {
          final message = await fetchMessage(messageId);
          final summary = conversations[conversationId];
          if (message != null && summary != null) {
            summary.last = message;
            if (senderId != me) summary.json['unreadCount'] = summary.unreadCount + 1;
            if (summary.mutedUntil == null) summary.json['archived'] = false;
          }
        }
      } catch (_) {}
      if (_messageChanges.containsKey(messageId)) return;
      if (senderId != me) {
        final summary = conversations[conversationId];
        if (summary != null && activeId != conversationId && threads[conversationId]?.loaded == true) summary.json['unreadCount'] = summary.unreadCount + 1;
        _acknowledgeDelivery(conversationId);
        markRead(conversationId);
        typing[conversationId]?.remove(senderId);
      }
      _changed();
    });

    socket.on('chat:message-updated', (raw) {
      final data = _asJson(raw);
      final conversationId = data['conversationId'] as String;
      final messageId = data['messageId'] as String;
      if (data['change'] == 'hide' || (data['change'] == 'delete' && data['deletedAt'] is String)) {
        _applyMessageChange(conversationId, messageId, data['deletedAt'] as String?);
        return;
      }
      if (data['change'] == 'expired') {
        _applyMessageChange(conversationId, messageId, null);
        return;
      }
      if (threads[conversationId]?.items.any((m) => m.id == messageId) == true) {
        _refreshMessage(conversationId, messageId);
      } else if (conversations[conversationId]?.last?.id == messageId || pins[conversationId]?.any((pin) => pin.id == messageId) == true) {
        reload(conversationId);
      }
    });

    socket.on('chat:receipt', (raw) async {
      final data = _asJson(raw);
      if (data['userId'] == me) {
        // Read on another of your devices: read here too, and its notification goes.
        final id = data['conversationId'];
        if (data['kind'] == 'read' && id is String) {
          final summary = conversations[id];
          if (summary != null && (summary.unreadCount > 0 || summary.markedUnread)) {
            summary.json['unreadCount'] = 0;
            summary.json['markedUnread'] = false;
            _changed();
          }
          onRead?.call(id);
        }
        return;
      }
      final conversationId = data['conversationId'] as String;
      try {
        final result = await api.get('/chat/conversations/$conversationId/receipts');
        receipts[conversationId] = Receipts.fromJson(result['receipts'] as Json?);
        _changed();
      } catch (_) {}
    });

    socket.on('chat:conversation', (raw) {
      final data = _asJson(raw);
      final conversationId = data['conversationId'] as String;
      _deviceCache.remove(conversationId);
      if (data['change'] == 'deleted') return _forget(conversationId);
      reload(conversationId).then((_) {
        if (threads[conversationId]?.loaded == true) _loadNewer(conversationId);
      });
    });

    socket.on('typing', (raw) {
      final data = _asJson(raw);
      final people = typing.putIfAbsent(data['conversationId'] as String, () => {});
      if (data['active'] == true) {
        people[data['userId'] as String] = DateTime.now().millisecondsSinceEpoch + 6000;
      } else {
        people.remove(data['userId']);
      }
      _changed();
    });

    socket.on('presence', (raw) {
      final data = _asJson(raw);
      final userId = data['userId'] as String;
      online[userId] = data['online'] == true;
      final seen = data['lastSeenAt'] as String?;
      if (seen != null && profiles[userId] != null) profiles[userId]!.json['lastSeenAt'] = seen;
      _changed();
    });

    socket.on('session:device-revoked', (raw) {
      if (_asJson(raw)['deviceId'] == session.deviceId) session.deviceRevoked();
    });

    socket.on('chat:history-synced', (_) => unawaited(refreshRestoredHistory().catchError((_) {})));

    // Keep the socket's token fresh alongside the HTTP session.
    _timers.add(Timer.periodic(const Duration(minutes: 10), (_) async {
      if (await api.refresh?.call() == true) realtime.renewToken();
    }));

    _timers.add(Timer.periodic(const Duration(seconds: 15), (_) {
      if (appVisible && !api.coolingDown && realtime.state.value != Connection.connected) _syncAfterReconnect();
    }));

    // A socket may stay connected while a notification is missed. Catch up the open chat without waiting for another send.
    _timers.add(Timer.periodic(const Duration(seconds: 30), (_) {
      final conversationId = activeId;
      if (appVisible && !api.coolingDown && conversationId != null && realtime.state.value == Connection.connected) {
        _loadNewer(conversationId);
      }
    }));

    // Remove expired items locally even if a realtime event was missed.
    _timers.add(Timer.periodic(const Duration(seconds: 1), (_) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final time = DateTime.fromMillisecondsSinceEpoch(now);
      final conversationId = activeId;
      if (conversationId != null) {
        final expired = threads[conversationId]?.items.where((message) => message.isExpired(time)).map((message) => message.id).toSet() ?? <String>{};
        final last = conversations[conversationId]?.last;
        if (last != null && last.isExpired(time)) expired.add(last.id);
        for (final id in expired) {
          _applyMessageChange(conversationId, id, null);
        }
      }
      var changed = false;
      for (final people in typing.values) {
        final before = people.length;
        people.removeWhere((_, until) => until < now);
        if (people.length != before) changed = true;
      }
      final active = pins[activeId];
      if (active != null) {
        final before = active.length;
        active.removeWhere((pin) => pin.expired(time));
        if (before != active.length) changed = true;
      }
      if (changed) _changed();
    }));
  }

  Future<void> refreshRestoredHistory() async {
    _fetched.removeWhere((_, message) => message?.unreadable != null);
    final selected = activeId;
    threads.removeWhere((id, thread) => id != selected && thread.items.any((message) => message.unreadable != null));
    final current = threads[selected];
    if (current != null) {
      final ids = current.items.where((message) => message.unreadable != null).map((message) => message.id).toList();
      for (var i = 0; i < ids.length && !_disposed; i += 8) {
        final restored = await Future.wait(ids.skip(i).take(8).map((id) => fetchMessage(id).catchError((_) => null)));
        if (_disposed || !identical(threads[selected], current)) break;
        final byId = {for (final message in restored.whereType<ChatMessage>()) if (message.unreadable == null) message.id: message};
        current.items = current.items.map((message) => message.unreadable != null ? byId[message.id] ?? message : message).toList();
        _changed();
      }
    }
    if (!_disposed) await loadConversations();
  }

  /// Called when the app returns to the foreground.
  void resumed() {
    appVisible = true;
    _syncAfterReconnect();
    if (activeId != null) markRead(activeId!);
  }

  Future<void> _syncAfterReconnect() async {
    await loadConversations();
    final conversationId = activeId;
    if (conversationId == null || _disposed) return;
    try {
      await Future.wait([_loadNewer(conversationId), reload(conversationId)]);
    } catch (_) {}
  }
}
