import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:provider/provider.dart';

import '../chat/attachment_upload.dart';
import '../chat/chat.dart';
import '../chat/link_preview.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../ui/widgets.dart';
import 'chat_picker.dart';

Future<void> showIncomingShare(BuildContext context, Map<Object?, Object?> share) async {
  final t = context.read<Prefs>().t;
  final chat = context.read<Chat>();
  final caption = share['text'] as String?;
  final files = <XFile>[
    for (final item in share['files'] as List? ?? const [])
      if (item is Map && item['path'] is String && item['name'] is String && item['mime'] is String)
        XFile(item['path'] as String, name: item['name'] as String, mimeType: item['mime'] as String),
  ];
  final skipped = share['skipped'] as int? ?? 0;
  if (skipped > 0) {
    showMessage(context, t('$skippedটি ফাইল নেওয়া যায়নি। প্রতি ফাইল সর্বোচ্চ ১২৮ MB।',
      'Couldn’t import $skipped file(s). The limit is 128 MB per file.'), error: true);
  }
  if (files.isEmpty && (caption == null || skipped > 0)) return;
  final fileLabel = files.isEmpty ? null : files.length == 1 ? files.single.name
      : t('${files.length}টি ফাইল · ${files.first.name}', '${files.length} files · ${files.first.name}');
  final preview = [if (fileLabel != null) fileLabel, if (caption != null) caption].join('\n');
  final recipients = await pickChats(context, title: t('টকিতে শেয়ার করুন', 'Share to Talkie'),
    preview: preview, sendableOnly: true, filePreview: files.isNotEmpty);
  if (recipients == null || recipients.isEmpty || !context.mounted) {
    await _deleteShareCopies(files);
    return;
  }

  var sent = 0;
  if (files.isEmpty) {
    final url = previewUrl(caption!);
    final link = url == null ? null : await fetchLinkPreview(caption, url);
    if (!context.mounted) return;
    for (final conversation in recipients) {
      try {
        await chat.sendText(conversation.id, caption, linkPreview: link, omitLinkPreview: url != null && link == null);
        sent++;
      } catch (_) { /* The failed message remains in the chat. */ }
    }
  } else {
    final visual = <XFile>[], documents = <XFile>[];
    final visuals = <Json>[], documentPreviews = <Json>[];
    final stamp = DateTime.now().microsecondsSinceEpoch;
    for (final (index, file) in files.indexed) {
      final mime = file.mimeType!;
      final item = <String, dynamic>{
        'mediaId': 'local-share-$stamp-$index', 'key': '', 'header': '',
        'name': file.name, 'mime': mime, 'size': await file.length(),
      };
      if (mime.startsWith('image/') || mime.startsWith('video/')) {
        try { item.addAll(await visualAttachmentMetadata(file, null, mime.startsWith('video/'))); }
        catch (_) { /* The attachment can still be sent without an inline thumbnail. */ }
        visual.add(file);
        visuals.add(item);
      } else {
        documents.add(file);
        documentPreviews.add(item);
      }
    }
    if (!context.mounted) {
      await _deleteShareCopies(files);
      return;
    }
    for (final conversation in recipients) {
      var complete = true;
      if (visual.isNotEmpty) {
        try {
          await uploadAttachmentBatch(chat, conversation.id, visual, visuals,
            visual.every((file) => file.mimeType!.startsWith('video/')) ? 'video' : 'image', caption: caption);
        } catch (_) { complete = false; }
      }
      if (documents.isNotEmpty) {
        try {
          await uploadAttachmentBatch(chat, conversation.id, documents, documentPreviews,
            'document', caption: visual.isEmpty ? caption : null);
        } catch (_) { complete = false; }
      }
      if (complete) sent++;
    }
    // Failed sends can still retry from the private cache.
    if (sent == recipients.length) await _deleteShareCopies(files);
  }
  if (context.mounted) {
    showMessage(context, sent == recipients.length ? t('শেয়ার করা হয়েছে', 'Shared to Talkie')
        : t('$sent/${recipients.length}টি চ্যাটে সবকিছু পাঠানো হয়েছে', 'Completed sharing to $sent of ${recipients.length} chats'),
      error: sent < recipients.length);
  }
}

Future<void> _deleteShareCopies(List<XFile> files) async {
  for (final file in files) {
    try { await File(file.path).delete(); } on FileSystemException { /* Android can clear its cache independently. */ }
  }
}
