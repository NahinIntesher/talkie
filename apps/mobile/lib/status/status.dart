import 'dart:async';

import 'package:flutter/foundation.dart';

import '../chat/chat.dart';
import '../chat/media.dart';
import '../chat/models.dart';
import '../core/api.dart';
import '../core/crypto.dart';

class StatusItem {
  StatusItem(this.json, this.body);
  final Json json;
  final Json? body;
  String get id => json['id'] as String;
  String get ownerId => json['ownerId'] as String;
  String get kind => json['kind'] as String;
  bool get viewed => json['viewed'] == true;
  set viewed(bool v) => json['viewed'] = v;
  int get viewCount => (json['viewCount'] as num?)?.toInt() ?? 0;
  set viewCount(int v) => json['viewCount'] = v;
  int get reactionCount => (json['reactionCount'] as num?)?.toInt() ?? 0;
  set reactionCount(int v) => json['reactionCount'] = v;
  String? get myReaction => json['myReaction'] as String?;
  set myReaction(String? v) => json['myReaction'] = v;
  DateTime get time => DateTime.parse(json['createdAt'] as String).toLocal();
}

class StatusGroup {
  StatusGroup(this.ownerId, this.items);
  final String ownerId;
  final List<StatusItem> items;
  bool get allViewed => items.every((i) => i.viewed);
  DateTime get latest => items.last.time;
}

const statusBackgrounds = [0xFFD97706, 0xFFB45309, 0xFFDB2777, 0xFF0EA5E9, 0xFF059669, 0xFF7C3AED, 0xFFDC2626, 0xFF0F172A];

/// Status updates that disappear after 24 hours, end-to-end encrypted for the people allowed to see them
/// (a port of the web's lib/chat/status.ts).
class Statuses extends ChangeNotifier {
  Statuses(this.chat) {
    chat.on('status:update', (_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 300), () => load().catchError((_) {}));
    });
    load().catchError((_) {});
  }

  final Chat chat;
  bool loaded = false;
  bool loadFailed = false;
  int unavailable = 0;
  List<StatusItem> mine = [];
  List<StatusGroup> groups = [];
  List<String> muted = [];
  Timer? _debounce;
  final _viewedSent = <String>{};

  Future<List<StatusItem>> _decrypt(List<Json> list) async {
    final keys = chat.session.keys;
    final known = await chat.keysFor(list.map((s) => s['senderDeviceId'] as String));
    return list.map((s) {
      Json? body;
      final sender = known[s['senderDeviceId']];
      if (keys != null && s['sealedKey'] != null && sender != null) {
        try {
          body = Crypto.instance.open(ciphertext: s['ciphertext'] as String, nonce: s['nonce'] as String, sealedKey: s['sealedKey'] as String, senderIdentityKey: sender, receiver: keys);
        } catch (_) {}
      }
      return StatusItem(s, body);
    }).toList();
  }

  Future<void> load() async {
    final dynamic feed;
    try {
      feed = await retryTemporary(() => api.get('/chat/status/feed'));
    } catch (_) {
      loadFailed = true;
      loaded = true;
      notifyListeners();
      return;
    }
    final results = await Future.wait([_decrypt((feed['mine'] as List).cast<Json>()), _decrypt((feed['others'] as List).cast<Json>())]);
    mine = results[0].where((item) => item.body != null).toList();
    unavailable = 0;
    // Updates posted before this device joined (new phone, PIN restore) have no key here yet: ask their owners' phones for one.
    final locked = ([...results[0], ...results[1]].where((item) => item.body == null).map((item) => item.id).toList()..sort()).join(',');
    if (locked.isNotEmpty && locked != _askedFor) {
      _askedFor = locked;
      api.post('/chat/status/request-keys', {}).catchError((_) => null);
    }
    if ((feed['mine'] as List).isNotEmpty) _reshare().catchError((_) {});
    final byOwner = <String, List<StatusItem>>{};
    for (final item in results[1].where((s) => s.body != null)) {
      byOwner.putIfAbsent(item.ownerId, () => []).add(item);
    }
    groups = byOwner.entries.map((e) => StatusGroup(e.key, e.value)).toList()..sort((a, b) => b.latest.compareTo(a.latest));
    muted = List<String>.from(feed['mutedOwnerIds'] as List? ?? []);
    chat.loadProfiles(groups.map((g) => g.ownerId));
    loaded = true;
    loadFailed = false;
    notifyListeners();
  }

  String _askedFor = '';
  DateTime _resharedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// On the device that posted my updates: seal their keys for devices that joined later (mine and my audience's).
  Future<void> _reshare() async {
    if (DateTime.now().difference(_resharedAt) < const Duration(seconds: 5)) return;
    _resharedAt = DateTime.now();
    final keys = chat.session.keys;
    if (keys == null) return;
    final res = await api.get('/chat/status/reshare');
    final sealed = <Json>[];
    for (final item in (res['items'] as List).cast<Json>()) {
      try {
        final secret = Crypto.instance.openSecret(item['sealedKey'] as String, keys.publicKey, keys);
        final missing = (item['missing'] as List).map((d) => Recipient.fromJson((d as Map).cast<String, dynamic>())).toList();
        sealed.add({'id': item['id'], 'keys': Crypto.instance.sealSecret(secret, keys, missing).map((k) => k.toJson()).toList()});
      } catch (_) {}
    }
    if (sealed.isNotEmpty) await api.post('/chat/status/reshare', {'items': sealed});
  }

  /// Who sees my status, following my Status privacy choice.
  Future<List<String>> _audience() async {
    final results = await Future.wait([api.get('/users/me'), api.get('/users/me/contacts')]);
    final setting = (results[0]['privacy'] as Map?)?['status'];
    if (setting == 'nobody') return [];
    // Talkie has no phone address book: "My contacts" means saved contacts plus everyone I chat with one-to-one.
    final people = <String>{for (final c in results[1]['contacts'] as List) c['id'] as String};
    if (!chat.ready || chat.loadFailed) await chat.loadConversations();
    for (final c in chat.conversations.values) {
      if (c.peerId != null) people.add(c.peerId!);
    }
    return people.toList();
  }

  Future<int> _post(String kind, Json body, [String? mediaId]) async {
    final keys = chat.session.keys;
    if (keys == null) throw StateError('Device keys are not ready');
    final people = await _audience();
    Future<dynamic> post() async {
      final result = await retryTemporary(() => api.post('/chat/status/devices', {'userIds': people}));
      final devices = (result['devices'] as List).map((d) => Recipient.fromJson(d as Json)).toList();
      chat.rememberKeys(devices);
      final sealed = Crypto.instance.seal(body, keys, devices);
      return api.post('/chat/status', {'kind': kind, ...sealed.toJson(), 'audience': people, 'mediaId': ?mediaId});
    }
    final dynamic posted;
    try {
      posted = await post();
    } on ApiError catch (error) {
      if (error.code != 'devices_changed') rethrow;
      return _finishPosting(await post());
    }
    return _finishPosting(posted);
  }

  Future<int> _finishPosting(dynamic posted) async {
    await load();
    return (posted['sharedWith'] as num).toInt();
  }

  Future<int> postText(String text, int background) => _post('text', {'v': 1, 'text': text, 'background': '#${(background & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}', 'font': 0});

  Future<int> postMedia(Uint8List bytes, {required bool video, required String name, required String mime, Json extra = const {}, String caption = ''}) async {
    final uploaded = await Media.uploadEncrypted(bytes, 'status');
    final attachment = {'mime': mime, 'name': name, 'size': bytes.length, ...extra, 'mediaId': uploaded.mediaId, 'key': uploaded.key, 'header': uploaded.header};
    return _post(video ? 'video' : 'image', {'v': 1, if (caption.isNotEmpty) 'text': caption, 'attachment': attachment}, uploaded.mediaId);
  }

  void markViewed(StatusItem item) {
    if (item.viewed || item.ownerId == chat.me || !_viewedSent.add(item.id)) return;
    item.viewed = true;
    notifyListeners();
    api.post('/chat/status/${item.id}/view').catchError((_) => _viewedSent.remove(item.id));
  }

  Future<void> react(StatusItem item, String reaction) async {
    final before = item.myReaction;
    item.myReaction = reaction;
    notifyListeners();
    try {
      await api.post('/chat/status/${item.id}/view', {'reaction': reaction});
    } catch (_) {
      item.myReaction = before;
      notifyListeners();
    }
  }

  /// Who saw one of my updates (newest first); also refreshes its counts.
  Future<List<Json>> viewers(StatusItem item) async {
    final r = await api.get('/chat/status/${item.id}/viewers');
    final list = (r['viewers'] as List).cast<Json>();
    chat.loadProfiles(list.map((v) => v['userId'] as String));
    item.viewCount = list.length;
    item.reactionCount = list.where((v) => v['reaction'] != null).length;
    notifyListeners();
    return list;
  }

  /// Muted people's updates move to the "Muted" list at the bottom.
  Future<void> mute(String userId, bool value) async {
    await api.put('/chat/status/mutes/$userId', {'muted': value});
    if (value) {
      if (!muted.contains(userId)) muted = [...muted, userId];
    } else {
      muted = muted.where((id) => id != userId).toList();
    }
    notifyListeners();
  }

  Future<void> delete(String id) async {
    await api.delete('/chat/status/$id');
    await load();
  }
}
