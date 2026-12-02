import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mime/mime.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../chat/media.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../core/session.dart';
import '../status/status_screen.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'thread.dart';

/// The Chats camera: take a photo, then send it to a chat or post it as status.
Future<void> openCameraShare(BuildContext context) async {
  final picked = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2560, maxHeight: 2560, imageQuality: 86);
  if (picked == null || !context.mounted) return;
  final target = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: context.palette.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (_) => const _SendTo(),
  );
  if (target == null || !context.mounted) return;
  if (target == _status) return postStatusMedia(context, picked);
  if (target is Conversation) {
    final chat = context.read<Chat>();
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ThreadScreen(conversationId: target.id)));
    try {
      await _sendPhoto(chat, target.id, picked);
    } catch (err) {
      if (context.mounted) showMessage(context, '$err', error: true);
    }
  }
}

const _status = 'status';

Future<void> _sendPhoto(Chat chat, String conversationId, XFile picked) async {
  final bytes = await picked.readAsBytes();
  final mime = lookupMimeType(picked.path) ?? 'image/jpeg';
  final info = await Media.describeImage(bytes);
  final preview = <String, dynamic>{
    'mediaId': 'local-${DateTime.now().microsecondsSinceEpoch}',
    'key': '',
    'header': '',
    'mime': mime,
    'name': picked.name,
    'size': bytes.length,
    'width': info.width,
    'height': info.height,
    'thumb': info.thumb,
  };
  await chat.sendWithUpload(conversationId, 'image', {'v': 1, 'attachments': [preview]}, (localId) async {
    chat.setProgress(localId, 0);
    final uploaded = await Media.uploadEncrypted(bytes, 'message', onProgress: (f) => chat.setProgress(localId, f));
    return (body: {'attachments': [{...preview, 'mediaId': uploaded.mediaId, 'key': uploaded.key, 'header': uploaded.header}]}, mediaIds: [uploaded.mediaId]);
  });
}

class _SendTo extends StatelessWidget {
  const _SendTo();

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final t = context.watch<Prefs>().t;
    final p = context.palette;
    final session = context.read<Session>();
    final me = session.user?['displayName'] as String? ?? 'Talkie';
    final chats = chat.ordered(archived: false).where((c) => c.active).toList();
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (_, controller) => ListView(controller: controller, padding: const EdgeInsets.only(bottom: 16), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(t('পাঠান', 'Send to'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          leading: Stack(clipBehavior: Clip.none, children: [
            Avatar(name: me, url: session.user?['avatarUrl'] as String?, size: 46),
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(color: p.brand, shape: BoxShape.circle, border: Border.all(color: p.surface, width: 2)),
                child: const Icon(LucideIcons.circleDashed, size: 12, color: Palette.onBrand),
              ),
            ),
          ]),
          title: Text(t('আমার স্ট্যাটাস', 'My status'), style: const TextStyle(fontWeight: FontWeight.w800)),
          onTap: () => Navigator.of(context).pop(_status),
        ),
        if (chats.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
            child: Text(t('সাম্প্রতিক চ্যাট', 'Recent chats'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.subtle)),
          ),
        for (final c in chats)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            leading: Avatar(name: chat.titleOf(c), url: chat.avatarOf(c), size: 46, group: c.isGroup && chat.avatarOf(c) == null),
            title: Text(chat.titleOf(c), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
            onTap: () => Navigator.of(context).pop(c),
          ),
      ]),
    );
  }
}
