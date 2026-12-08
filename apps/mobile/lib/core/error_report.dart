import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'config.dart';

/// Sends crashes and unhandled errors to the server log so problems people hit are seen. Only the error itself
/// goes out (never message text or keys), at most a few a minute and each one once.
class ErrorReport {
  ErrorReport._();

  static final _seen = <String>{};
  static var _minuteStart = DateTime.fromMillisecondsSinceEpoch(0);
  static var _sent = 0;

  /// Catches Flutter framework errors and errors no one else handled. Debug builds keep the usual red screen and
  /// console output; release builds also stop `debugPrint` from writing to the system log.
  static void install() {
    if (kReleaseMode) debugPrint = (String? message, {int? wrapWidth}) {};
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      previous?.call(details);
      send(details.exception, details.stack);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      send(error, stack);
      return true;
    };
  }

  static void send(Object error, StackTrace? stack) {
    if (kDebugMode) return;
    final message = error.toString().trim();
    if (message.isEmpty) return;
    final trace = (stack ?? StackTrace.empty).toString();
    final key = '$message|${trace.length > 200 ? trace.substring(0, 200) : trace}';
    final now = DateTime.now();
    if (now.difference(_minuteStart).inSeconds > 60) {
      _minuteStart = now;
      _sent = 0;
    }
    if (_seen.contains(key) || _sent >= 5) return;
    _seen.add(key);
    _sent++;
    unawaited(_post({
      'platform': Platform.isIOS ? 'ios' : 'android',
      'message': message.length > 500 ? message.substring(0, 500) : message,
      'stack': trace.length > 4000 ? trace.substring(0, 4000) : trace,
    }));
  }

  static Future<void> _post(Map<String, String> body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.postUrl(Uri.parse(Config.api('/notify/client-errors')));
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
      await (await request.close()).drain<void>();
    } catch (_) {
      // Offline or the server is busy: the report is not worth retrying.
    } finally {
      client.close();
    }
  }
}
