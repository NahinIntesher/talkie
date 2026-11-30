import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

typedef CacheJson = Map<String, dynamic>;

/// What the chat list needs to appear at once on the next start, before the network answers:
/// conversation summaries, profiles, public device keys and the newest page of each chat.
/// Messages stay in their encrypted wire form; they are opened in memory with this device's key.
class ChatCache {
  ChatCache._();

  static const _version = 1;
  static const _prefix = 'chat-cache-';

  static Future<File?> _file(String userId) async {
    if (kIsWeb || userId.isEmpty || !RegExp(r'^[0-9A-Za-z_-]{1,64}$').hasMatch(userId)) return null;
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}$_prefix$userId.json');
  }

  static Future<CacheJson?> read(String userId) async {
    try {
      final file = await _file(userId);
      if (file == null || !await file.exists()) return null;
      final data = jsonDecode(await file.readAsString());
      return data is CacheJson && data['v'] == _version ? data : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String userId, CacheJson data) async {
    try {
      final file = await _file(userId);
      if (file == null) return;
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode({...data, 'v': _version}), flush: true);
      await temp.rename(file.path);
    } catch (_) {}
  }

  /// Removes every account's cache from this device (sign-out).
  static Future<void> clearAll() async {
    if (kIsWeb) return;
    try {
      final dir = await getApplicationSupportDirectory();
      await for (final entry in dir.list()) {
        if (entry is File && entry.uri.pathSegments.last.startsWith(_prefix)) await entry.delete();
      }
    } catch (_) {}
  }
}
