import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'config.dart';

enum UpdateResult { available, current, unavailable }

class AppUpdates extends ChangeNotifier {
  AppUpdates({http.Client? client, Future<int?> Function()? readVersion})
    : _client = client ?? http.Client(),
      _readVersion = readVersion ?? _installedBuild;

  final http.Client _client;
  final Future<int?> Function() _readVersion;
  Future<UpdateResult>? _pending;
  DateTime? _lastCheck;
  UpdateResult? _lastResult;
  int? _installed;
  int? _latest;
  bool _disposed = false;
  AppLifecycleListener? _lifecycle;
  Timer? _foregroundChecks;
  static const _storage = FlutterSecureStorage();
  static const _latestKey = 'talkie.latestBuild:${Config.origin}';

  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  int? get installed => _installed;
  int? get available =>
      _installed != null && _latest != null && _latest! > _installed!
      ? _latest
      : null;
  bool get initialCheckPending => supported && _lastResult == null;
  bool get checking => _pending != null;

  static Future<int?> _installedBuild() =>
      const MethodChannel('talkie/app-info').invokeMethod<int>('version');

  void start() {
    if (!supported || _lifecycle != null || _disposed) return;
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(check(manual: true)),
    );
    _foregroundChecks = Timer.periodic(const Duration(minutes: 15), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(check());
      }
    });
    unawaited(check());
  }

  Uri updatePage(String locale) => Uri.parse(Config.asset('/update')).replace(
    queryParameters: {
      'lang': locale,
      if (_installed != null) 'from': _installed.toString(),
    },
  );

  Future<UpdateResult> check({bool manual = false}) {
    if (!supported || _disposed) return Future.value(UpdateResult.unavailable);
    if (_pending case final pending?) return pending;
    final now = DateTime.now();
    final interval = Duration(
      minutes: _lastResult == UpdateResult.unavailable ? 1 : 15,
    );
    final recent = _lastCheck;
    if (!manual && recent != null && now.difference(recent) < interval) {
      return Future.value(_lastResult ?? UpdateResult.unavailable);
    }
    _lastCheck = now;
    final pending = _fetch().then((result) {
      _lastResult = result;
      _pending = null;
      if (!_disposed) notifyListeners();
      return result;
    });
    _pending = pending;
    notifyListeners();
    return pending;
  }

  Future<UpdateResult> _fetch() async {
    try {
      _installed ??= await _readVersion().timeout(const Duration(seconds: 2));
      if (_disposed || _installed == null || _installed! <= 0) {
        return UpdateResult.unavailable;
      }
      if (_latest == null) {
        try {
          _latest = int.tryParse(
            await _storage
                    .read(key: _latestKey)
                    .timeout(const Duration(seconds: 2)) ??
                '',
          );
        } catch (_) {
          // A storage error should not prevent checking the current release.
        }
      }
      if (_disposed) return UpdateResult.unavailable;
      if (available != null) notifyListeners();
      final response = await _client
          .get(
            Uri.parse(Config.api('/health?version=1')),
            headers: {
              'accept': 'application/json',
              'x-talkie-client': 'mobile',
              'x-talkie-device': 'Android',
            },
          )
          .timeout(const Duration(seconds: 7));
      if (response.statusCode != 200) return UpdateResult.unavailable;
      final data = jsonDecode(response.body);
      if (data is! Map ||
          data['version'] is! int ||
          (data['version'] as int) <= 0) {
        return UpdateResult.unavailable;
      }
      if (_disposed) return UpdateResult.unavailable;
      final published = data['version'] as int;
      if (_latest != published) {
        _latest = published;
        notifyListeners();
        try {
          await _storage
              .write(key: _latestKey, value: '$published')
              .timeout(const Duration(seconds: 2));
        } catch (_) {
          // Keep enforcing the confirmed version for this process.
        }
      }
      return available == null ? UpdateResult.current : UpdateResult.available;
    } catch (_) {
      return UpdateResult.unavailable;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _lifecycle?.dispose();
    _foregroundChecks?.cancel();
    _client.close();
    super.dispose();
  }
}
