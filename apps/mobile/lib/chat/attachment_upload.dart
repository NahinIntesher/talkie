import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart' show XFile;
import 'package:video_player/video_player.dart';

import 'chat.dart';
import 'media.dart';
import 'models.dart';

Future<void> uploadAttachmentBatch(Chat chat, String conversationId, List<XFile> files, List<Json> previews,
    String kind, {String? replyToId, String? caption}) async {
  final attachments = <Json>[];
  final ids = <String>[];
  await chat.sendWithUpload(conversationId, kind, {
    'v': 1, 'attachments': previews, if (caption?.isNotEmpty == true) 'text': caption,
  }, (localId) async {
    chat.setProgress(localId, attachments.length / files.length);
    for (var i = attachments.length; i < files.length; i++) {
      final uploaded = await Media.uploadEncrypted(await files[i].readAsBytes(), 'message',
        onProgress: (progress) => chat.setProgress(localId, (i + progress) / files.length));
      attachments.add({...previews[i], 'mediaId': uploaded.mediaId, 'key': uploaded.key, 'header': uploaded.header});
      ids.add(uploaded.mediaId);
    }
    return (body: {'attachments': attachments}, mediaIds: ids);
  }, replyToId: replyToId);
}

Future<Json> visualAttachmentMetadata(XFile file, Uint8List? bytes, bool video) async {
  if (!video) {
    final info = await Media.describeImage(bytes ?? await file.readAsBytes());
    return {'width': info.width, 'height': info.height, 'thumb': info.thumb};
  }
  final extra = <String, dynamic>{};
  final controller = VideoPlayerController.file(File(file.path));
  try {
    await controller.initialize().timeout(const Duration(seconds: 5));
    extra.addAll({'width': controller.value.size.width.round(), 'height': controller.value.size.height.round(),
      'durationMs': controller.value.duration.inMilliseconds});
  } catch (_) {
    // Send videos even when this device cannot extract their duration or preview.
  } finally {
    await controller.dispose();
  }
  final still = await Media.videoFrame(file.path, size: 120, quality: 60);
  if (still != null) {
    extra['thumb'] = 'data:image/jpeg;base64,${base64Encode(still.bytes)}';
    extra['width'] = still.width;
    extra['height'] = still.height;
  }
  return extra;
}
