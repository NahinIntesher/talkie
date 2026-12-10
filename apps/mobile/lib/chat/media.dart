import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mime/mime.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/api.dart';
import '../core/crypto.dart';
import 'models.dart';

/// Encrypted media: files are encrypted on the phone, uploaded in parts, and decrypted after download.
class Media {
  Media._();

  /// Encrypts and uploads; returns the reference fields to put inside the message.
  static Future<({String mediaId, String key, String header})> uploadEncrypted(Uint8List bytes, String purpose, {void Function(double)? onProgress}) async {
    final device = _cacheDevice();
    final encrypted = await Crypto.instance.encryptFile(bytes);
    _checkDevice(device);
    final created = await api.post('/media/uploads', {'purpose': purpose, 'byteSize': encrypted.data.length, 'contentType': 'application/octet-stream'});
    final mediaId = created['mediaId'] as String;
    await _putParts(mediaId, encrypted.data, (created['partSize'] as num).toInt(), onProgress, device: device);
    _checkDevice(device);
    await api.post('/media/uploads/$mediaId/complete');
    _checkDevice(device);
    final key = _cacheKey(mediaId, encrypted.key, encrypted.header);
    await _writeCached(device, key, mediaId, bytes);
    return (mediaId: mediaId, key: encrypted.key, header: encrypted.header);
  }

  /// Profile and group photos (the server re-encodes them; not end-to-end encrypted).
  static Future<String> uploadPhoto(Uint8List bytes, String purpose, String contentType) async {
    final created = await api.post('/media/uploads', {'purpose': purpose, 'byteSize': bytes.length, 'contentType': contentType});
    final mediaId = created['mediaId'] as String;
    await _putParts(mediaId, bytes, (created['partSize'] as num).toInt(), null);
    await api.post('/media/uploads/$mediaId/complete');
    return mediaId;
  }

  static Future<void> _putParts(String mediaId, Uint8List data, int partSize, void Function(double)? onProgress, {String? device}) async {
    var index = 0;
    for (var offset = 0; offset < data.length; offset += partSize, index++) {
      if (device != null) _checkDevice(device);
      final end = (offset + partSize).clamp(0, data.length);
      await api.putBytes('/media/uploads/$mediaId/parts/$index', Uint8List.sublistView(data, offset, end));
      onProgress?.call(end / data.length);
    }
  }

  static final _jobs = <String, Future<File>>{};
  static final _cacheChanges = StreamController<String>.broadcast();
  static Stream<String> get cacheChanges => _cacheChanges.stream;

  static final _id = RegExp(r'^[1-9][0-9]{0,19}$');
  static String _cacheDevice() {
    final device = api.mediaCacheDevice;
    if (device == null || !_id.hasMatch(device)) throw StateError('No signed-in device');
    return device;
  }

  static void _checkDevice(String device) {
    if (api.mediaCacheDevice != device) throw StateError('This device signed out');
  }

  static String _cacheKey(String id, String key, String header) => base64UrlEncode(
    Crypto.instance.sodium.crypto.genericHash(message: Uint8List.fromList(utf8.encode(jsonEncode([id, key, header]))), outLen: 32),
  );

  static Future<Directory> _cacheDirectory(String device) async => Directory('${(await getTemporaryDirectory()).path}/media-v2/$device');

  static Future<void> clearDeviceCache(String device) async {
    if (!_id.hasMatch(device)) return;
    _jobs.removeWhere((key, _) => key.startsWith('$device:'));
    final dir = await _cacheDirectory(device);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  static Future<File> _writeCached(String device, String key, String mediaId, Uint8List bytes) async {
    final dir = await _cacheDirectory(device);
    _checkDevice(device);
    await dir.create(recursive: true);
    _checkDevice(device);
    final file = File('${dir.path}/$key');
    await file.writeAsBytes(bytes, flush: true);
    _checkDevice(device);
    _cacheChanges.add(mediaId);
    return file;
  }

  /// Check the local decrypted file without fetching its thumbnail or downloading it.
  static Future<bool> hasCached(Json ref) async {
    try {
      final id = ref['mediaId'] as String;
      if (!_id.hasMatch(id)) return false;
      final device = _cacheDevice();
      final key = _cacheKey(id, ref['key'] as String, ref['header'] as String);
      final dir = await _cacheDirectory(device);
      _checkDevice(device);
      final size = (await File('${dir.path}/$key').stat()).size;
      final expected = ref['size'];
      return size > 0 && (expected is! int || expected <= 0 || size == expected);
    } catch (_) {
      return false;
    }
  }

  /// The decrypted file on disk (downloaded once, then kept in the app's cache folder).
  static Future<File> open(Json ref) async {
    final mediaId = ref['mediaId'] as String;
    if (!_id.hasMatch(mediaId)) throw FormatException('Invalid media ID');
    final device = _cacheDevice();
    final key = ref['key'] as String;
    final header = ref['header'] as String;
    final cacheKey = _cacheKey(mediaId, key, header);
    final jobId = '$device:$cacheKey';
    final job = _jobs[jobId] ??= () async {
      final dir = await _cacheDirectory(device);
      _checkDevice(device);
      final file = File('${dir.path}/$cacheKey');
      if (file.existsSync() && file.lengthSync() > 0) return file;
      final data = await api.getBytes('/media/files/$mediaId');
      _checkDevice(device);
      final plain = await Crypto.instance.decryptFile(data, key, header);
      return _writeCached(device, cacheKey, mediaId, plain);
    }();
    try {
      final file = await job;
      _checkDevice(device);
      return file;
    } finally {
      // Retain only in-flight work. The OS may evict a cached file at any time.
      if (identical(_jobs[jobId], job)) _jobs.remove(jobId);
    }
  }

  /// Keeps the original file name and extension so other apps can open it.
  static Future<File> openNamed(Json ref) async {
    final file = await open(ref);
    final name = (ref['name'] as String? ?? 'file').replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final named = File('${file.parent.path}/${ref['mediaId']}-$name');
    if (!named.existsSync()) await file.copy(named.path);
    return named;
  }

  /// A tiny preview (data URL) and the size of an image.
  static Future<({int width, int height, String thumb})> describeImage(Uint8List bytes) async {
    final full = await ui.instantiateImageCodec(bytes);
    final frame = await full.getNextFrame();
    final width = frame.image.width, height = frame.image.height;
    frame.image.dispose();
    final small = await ui.instantiateImageCodec(bytes, targetWidth: width >= height ? 32 : null, targetHeight: height > width ? 32 : null);
    final smallFrame = await small.getNextFrame();
    final png = await smallFrame.image.toByteData(format: ui.ImageByteFormat.png);
    smallFrame.image.dispose();
    return (width: width, height: height, thumb: 'data:image/png;base64,${base64Encode(png!.buffer.asUint8List())}');
  }

  static const _tools = MethodChannel('talkie/media');
  static final _frames = <String, Future<VideoFrame?>>{};

  static bool get canExport => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> isMediaMuted() async {
    if (!canExport) return false;
    try {
      return await _tools.invokeMethod<bool>('mediaMuted') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<File> _downloadMarker(String device, Json ref) async {
    final root = await getApplicationSupportDirectory();
    final key = _cacheKey(ref['mediaId'] as String, ref['key'] as String, ref['header'] as String);
    return File('${root.path}/downloads-v1/$device/$key');
  }

  static Future<bool> isDownloadSaved(Json ref) async {
    try {
      final device = _cacheDevice();
      final saved = await (await _downloadMarker(device, ref)).exists();
      return api.mediaCacheDevice == device && saved;
    } catch (_) {
      return false;
    }
  }

  /// Copies an authenticated, decrypted attachment out of Talkie's private cache.
  static Future<void> saveAttachment(Json ref, AttachmentDestination destination) async {
    final device = _cacheDevice();
    final file = await open(ref);
    final name = (ref['name'] as String?)?.trim();
    final extensionMime = name == null ? null : lookupMimeType(name);
    final mime = ref['mime'] as String?;
    final (prefix, fallbackMime, fallbackName) = switch (destination) {
      AttachmentDestination.image => ('image/', 'image/jpeg', 'photo.jpg'),
      AttachmentDestination.video => ('video/', 'video/mp4', 'video.mp4'),
      AttachmentDestination.downloads => ('', 'application/octet-stream', 'attachment'),
    };
    final type = [mime, extensionMime].whereType<String>().firstWhere(
      (value) => value.contains('/') && value != 'application/octet-stream' && value.startsWith(prefix),
      orElse: () => fallbackMime,
    );
    Future<void> save() {
      _checkDevice(device);
      return _tools.invokeMethod<void>('saveAttachment', {
        'path': file.path,
        'name': name == null || name.isEmpty ? fallbackName : name,
        'mime': type,
        'destination': destination.name,
      });
    }
    try {
      await save();
    } on PlatformException catch (error) {
      if (error.code != 'storage_permission' || !(await Permission.storage.request()).isGranted) rethrow;
      await save();
    }
    if (destination == AttachmentDestination.downloads && api.mediaCacheDevice == device) {
      try {
        final marker = await _downloadMarker(device, ref);
        await marker.create(recursive: true);
      } catch (_) {
        // An unavailable marker must not report a successful file copy as failed.
      }
    }
  }

  /// The first picture of a video file (JPEG), for its preview in the chat. Null where the phone can't read it.
  static Future<VideoFrame?> videoFrame(String path, {int size = 640, int quality = 80}) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return Future.value(null);
    return _frames['$path@$size'] ??= () async {
      try {
        final r = await _tools.invokeMapMethod<String, Object?>('videoFrame', {'path': path, 'size': size, 'quality': quality});
        final bytes = r?['bytes'];
        if (bytes is! Uint8List) return null;
        return (bytes: bytes, width: (r!['width'] as num).toInt(), height: (r['height'] as num).toInt());
      } catch (_) {
        return null;
      }
    }();
  }

  static Uint8List? thumbBytes(String? dataUrl) {
    if (dataUrl == null || !dataUrl.contains(',')) return null;
    try {
      return base64Decode(dataUrl.substring(dataUrl.indexOf(',') + 1));
    } catch (_) {
      return null;
    }
  }
}

/// A still from a video: JPEG bytes and the picture's real size (turned the right way up).
typedef VideoFrame = ({Uint8List bytes, int width, int height});

enum AttachmentDestination { image, video, downloads }
