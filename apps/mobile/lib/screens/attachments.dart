import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../chat/chat.dart';
import '../chat/media.dart';
import '../chat/models.dart';
import '../chat/voice_playback.dart';
import '../core/api.dart';
import '../core/prefs.dart';
import '../ui/format.dart';
import '../ui/chat_theme.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'chat_picker.dart';
import 'external_share.dart';
import 'pdf_reader.dart';

class AttachmentView extends StatelessWidget {
  const AttachmentView({super.key, required this.message, required this.attachment, required this.mine, this.radius, this.voiceMeta});
  final ChatMessage message;
  final Json attachment;
  final bool mine;
  final Widget? voiceMeta;

  /// Corner rounding for a photo or video; the bubble may clip it itself (0).
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final pending = (attachment['key'] as String? ?? '').isEmpty;
    switch (message.kind) {
      case 'image':
        return _Visual(attachment: attachment, pending: pending, video: visualIsVideo(message, attachment), radius: radius,
          onOpen: () => openChatMedia(context, message, attachment));
      case 'video':
        return _Visual(attachment: attachment, pending: pending, video: true, radius: radius,
          onOpen: () => openChatMedia(context, message, attachment));
      case 'voice':
        return _Voice(message: message, attachment: attachment, mine: mine, pending: pending, meta: voiceMeta);
      default:
        return _Document(key: ValueKey(attachment['mediaId']), attachment: attachment, mine: mine, pending: pending,
          progress: context.select<Chat, double?>((chat) => chat.uploads[message.id]), failed: message.local == 'failed');
    }
  }
}

/// One photo or video as a square tile (for a chat's media grid); tap to open it full screen.
class MediaThumb extends StatelessWidget {
  const MediaThumb({super.key, required this.message, required this.attachment});
  final ChatMessage message;
  final Json attachment;

  @override
  Widget build(BuildContext context) {
    final video = visualIsVideo(message, attachment);
    return GestureDetector(
      onTap: () => openChatMedia(context, message, attachment),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Stack(fit: StackFit.expand, children: [
          FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, child: _Visual(key: ValueKey(attachment['mediaId']), attachment: attachment, pending: false, video: video, tile: true)),
          if (video)
            const Positioned(left: 6, bottom: 5, child: Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 22, shadows: [Shadow(color: Color(0x99000000), blurRadius: 6)])),
        ]),
      ),
    );
  }
}

class PhotoAlbum extends StatelessWidget {
  const PhotoAlbum({super.key, required this.message, required this.attachments, this.radius = 13});
  final ChatMessage message;
  final List<Json> attachments;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final t = context.read<Prefs>().t;
    final count = attachments.length;
    void open(int index) {
      final item = attachments[index];
      if ((item['key'] as String? ?? '').isEmpty) return;
      openChatMedia(context, message, item);
    }
    Widget tile(int index, {bool more = false}) {
      final item = attachments[index];
      final video = visualIsVideo(message, item);
      return Semantics(
        button: true,
        label: more ? t('সব মিডিয়া দেখুন', 'View all media') : video ? t('ভিডিও ${index + 1}', 'Video ${index + 1}') : t('ছবি ${index + 1}', 'Photo ${index + 1}'),
        child: InkWell(
          onTap: () => open(index),
          child: Stack(fit: StackFit.expand, children: [
            _Visual(key: ValueKey(item['mediaId']), attachment: item, pending: (item['key'] as String? ?? '').isEmpty,
              video: video, tile: true),
            if (more) ColoredBox(color: Colors.black54, child: Center(child: Text('+${count - 3}',
              style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)))),
          ]),
        ),
      );
    }
    return SizedBox(
      width: (MediaQuery.sizeOf(context).width * 0.68).clamp(0.0, 370.0),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: AspectRatio(
          aspectRatio: count == 2 ? 1.55 : 1,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: count < 4 ? tile(0) : Column(children: [
              Expanded(child: tile(0)), const SizedBox(height: 3), Expanded(child: tile(2)),
            ])),
            const SizedBox(width: 3),
            Expanded(child: count == 2 ? tile(1) : Column(children: [
              Expanded(child: tile(1)), const SizedBox(height: 3),
              Expanded(child: tile(count == 3 ? 2 : 3, more: count > 4)),
            ])),
          ]),
        ),
      ),
    );
  }
}

class _Visual extends StatefulWidget {
  const _Visual({super.key, required this.attachment, required this.pending, required this.video, this.tile = false, this.radius, this.onOpen});
  final Json attachment;
  final bool pending;
  final bool video;
  final bool tile;
  final double? radius;
  final VoidCallback? onOpen;
  @override
  State<_Visual> createState() => _VisualState();
}

class _VisualState extends State<_Visual> {
  File? file;
  Uint8List? still;
  bool failed = false;

  /// Videos larger than this wait for a tap instead of loading in the chat (only their small preview shows).
  static const _autoVideoBytes = 40 * 1024 * 1024;

  bool get _autoLoad {
    if (widget.pending) return false;
    if (!widget.video) return true;
    final size = (widget.attachment['size'] as num?)?.toInt() ?? 0;
    return size <= _autoVideoBytes;
  }

  @override
  void initState() {
    super.initState();
    if (_autoLoad) _load();
  }

  @override
  void didUpdateWidget(_Visual old) {
    super.didUpdateWidget(old);
    if (_autoLoad && (old.pending || old.attachment['mediaId'] != widget.attachment['mediaId'])) {
      file = null;
      still = null;
      failed = false;
      _load();
    }
  }

  Future<void> _load() async {
    final attachment = widget.attachment;
    bool same() => mounted && widget.attachment['mediaId'] == attachment['mediaId'];
    try {
      final f = await Media.open(attachment);
      if (!same()) return;
      if (!widget.video) return setState(() => file = f);
      // A video shows its first frame, sharp, once the file is here (the small preview shows until then).
      final frame = await Media.videoFrame(f.path);
      if (same() && frame != null) setState(() => still = frame.bytes);
    } catch (_) {
      if (same() && !widget.video) setState(() => failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.attachment;
    final w = (a['width'] as num?)?.toDouble() ?? 1;
    final h = (a['height'] as num?)?.toDouble() ?? 1;
    final maxW = MediaQuery.sizeOf(context).width * 0.7;
    final ratio = (w / h).clamp(0.6, 1.8);
    final thumb = Media.thumbBytes(a['thumb'] as String?);
    return GestureDetector(
      onTap: widget.pending || widget.tile ? null : widget.onOpen,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.tile ? 0 : widget.radius ?? 13),
        child: SizedBox(
          width: maxW,
          height: maxW / ratio,
          child: Stack(fit: StackFit.expand, children: [
            if (thumb != null) Image.memory(thumb, fit: BoxFit.cover, filterQuality: FilterQuality.medium, gaplessPlayback: true) else Container(color: Colors.black26),
            if (file != null) Image.file(file!, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: widget.tile ? 480 : null),
            if (still != null) Image.memory(still!, fit: BoxFit.cover, gaplessPlayback: true),
            // A soft shade at the bottom keeps the time (and a video's length) readable on any picture.
            if (!widget.tile)
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 56,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x00000000), Color(0x73000000)],
                      ),
                    ),
                  ),
                ),
              ),
            if (widget.video)
              Center(
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.42), shape: BoxShape.circle),
                  child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 38),
                ),
              ),
            if (widget.video && a['durationMs'] != null)
              Positioned(
                left: 10,
                bottom: 7,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(LucideIcons.video, size: 14, color: Colors.white, shadows: _shade),
                  const SizedBox(width: 5),
                  Text(duration((a['durationMs'] as num).toInt()),
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700, shadows: _shade)),
                ]),
              ),
            if (!widget.video && file == null && !failed && !widget.pending && (!widget.tile || thumb == null)) const Center(child: SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))),
            if (failed) const Center(child: Icon(LucideIcons.imageOff, color: Colors.white70)),
          ]),
        ),
      ),
    );
  }
}

bool visualIsVideo(ChatMessage message, Json attachment) =>
    message.kind == 'video' || (attachment['mime'] as String? ?? '').startsWith('video/');

void openChatMedia(BuildContext context, ChatMessage message, Json attachment) {
  final chat = context.read<Chat>();
  final prefs = context.read<Prefs>();
  Navigator.of(context).push(PageRouteBuilder<void>(
    opaque: false,
    transitionDuration: const Duration(milliseconds: 200),
    reverseTransitionDuration: const Duration(milliseconds: 160),
    transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
    pageBuilder: (_, _, _) => ChangeNotifierProvider.value(value: chat, child: ChangeNotifierProvider.value(
      value: prefs, child: _ChatMediaGallery(message: message, attachment: attachment),
    )),
  ));
}

class _ChatMediaGallery extends StatefulWidget {
  const _ChatMediaGallery({required this.message, required this.attachment});
  final ChatMessage message;
  final Json attachment;

  @override
  State<_ChatMediaGallery> createState() => _ChatMediaGalleryState();
}

class _ChatMediaGalleryState extends State<_ChatMediaGallery> {
  late String selected = _key(widget.message, widget.attachment);
  bool loading = false;
  bool forwarding = false;

  String _key(ChatMessage message, Json item) => '${message.id}/${item['mediaId']}';

  List<(ChatMessage, Json)> _entries(Chat chat) => [
    for (final m in chat.threads[widget.message.conversationId]?.items ?? [widget.message])
      if (!m.deleted && (m.kind == 'image' || m.kind == 'video'))
        for (final a in m.attachments)
          if ((a['key'] as String? ?? '').isNotEmpty) (m, a),
  ];

  Future<void> _older(Chat chat, String id) async {
    if (loading) return;
    setState(() => loading = true);
    try {
      await chat.loadOlder(id);
      if (!mounted) return;
      final entries = _entries(chat);
      final index = entries.indexWhere((entry) => _key(entry.$1, entry.$2) == selected);
      if (index > 0) setState(() => selected = _key(entries[index - 1].$1, entries[index - 1].$2));
    } catch (_) {
      if (mounted) showMessage(context, context.read<Prefs>().t('পুরোনো মিডিয়া লোড হয়নি', 'Couldn’t load older media'), error: true);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _forward(Chat chat, ChatMessage message, Json attachment) async {
    if (forwarding) return;
    final t = context.read<Prefs>().t;
    setState(() => forwarding = true);
    try {
      final targets = await pickChats(context, title: t('ফরওয়ার্ড করুন', 'Forward to'), preview: attachment['name'] as String?);
      if (!mounted || targets == null || targets.isEmpty) return;
      final current = chat.findMessage(message.conversationId, message.id);
      if (current == null || !Chat.canForward(current)) {
        showMessage(context, t('মিডিয়া আর পাওয়া যাচ্ছে না', 'This media is no longer available'), error: true);
        return;
      }
      for (final target in targets) {
        await chat.forward(target.id, current, mediaId: attachment['mediaId'] as String);
      }
      if (mounted) showMessage(context, t('মিডিয়া ফরওয়ার্ড হয়েছে', 'Media forwarded'));
    } catch (_) {
      if (mounted) showMessage(context, t('মিডিয়া ফরওয়ার্ড করা যায়নি', 'Couldn’t forward the media'), error: true);
    } finally {
      if (mounted) setState(() => forwarding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final thread = chat.threads[widget.message.conversationId];
    final entries = _entries(chat);
    if (entries.isEmpty) {
      return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
        body: Center(child: Text(t('মিডিয়া আর পাওয়া যাচ্ছে না', 'This media is no longer available'), style: const TextStyle(color: Colors.white))),
      );
    }
    final located = entries.indexWhere((entry) => _key(entry.$1, entry.$2) == selected);
    final index = located < 0 ? 0 : located;
    final (message, item) = entries[index];
    final conversation = chat.conversations[message.conversationId];
    final canReply = conversation != null && chat.canSendTo(conversation);
    final previous = t('আগের মিডিয়া', 'Previous media');
    final next = t('পরের মিডিয়া', 'Next media');
    void move(int to) {
      if (to >= 0 && to < entries.length) {
        final entry = entries[to];
        setState(() => selected = _key(entry.$1, entry.$2));
      }
    }
    return MediaViewer(
      key: ValueKey(_key(message, item)),
      attachment: item,
      video: visualIsVideo(message, item),
      title: chat.nameOf(message.senderId, you: t('আপনি', 'You')),
      subtitle: '${dayLabel(message.time, prefs)}, ${clock(message.time, prefs)}',
      previous: index > 0 ? () => move(index - 1) : thread?.hasMore == true && !loading ? () => _older(chat, message.conversationId) : null,
      next: index + 1 < entries.length ? () => move(index + 1) : null,
      previousAttachment: index > 0 ? entries[index - 1].$2 : null,
      nextAttachment: index + 1 < entries.length ? entries[index + 1].$2 : null,
      previousLabel: previous,
      nextLabel: next,
      onForward: !forwarding && Chat.canForward(message) ? () => _forward(chat, message, item) : null,
      onShare: () => shareOutsideTalkie(context, message, attachment: item),
      footer: canReply ? _MediaReplyBox(message: message, attachment: item) : null,
    );
  }
}

class _MediaReplyBox extends StatefulWidget {
  const _MediaReplyBox({required this.message, required this.attachment});
  final ChatMessage message;
  final Json attachment;

  @override
  State<_MediaReplyBox> createState() => _MediaReplyBoxState();
}

class _MediaReplyBoxState extends State<_MediaReplyBox> {
  final text = TextEditingController();
  bool sending = false;

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final reply = text.text.trim();
    if (sending || reply.isEmpty) return;
    final chat = context.read<Chat>();
    final t = context.read<Prefs>().t;
    final id = widget.message.conversationId;
    final conversation = chat.conversations[id];
    final message = chat.findMessage(id, widget.message.id);
    if (conversation == null || !chat.canSendTo(conversation) || message == null || message.deleted) return;
    setState(() => sending = true);
    text.clear();
    FocusScope.of(context).unfocus();
    try {
      await chat.sendText(id, reply, replyToId: message.id, replyMediaId: widget.attachment['mediaId'] as String?);
      if (mounted) showMessage(context, t('উত্তর পাঠানো হয়েছে', 'Reply sent'));
    } catch (_) {
      if (mounted) showMessage(context, t('উত্তর পাঠানো যায়নি', 'Couldn’t send your reply'), error: true);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Prefs>().t;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
      child: Material(
        color: const Color(0xee20272b), borderRadius: BorderRadius.circular(24),
        child: Row(children: [
          Expanded(child: TextField(
            controller: text,
            textInputAction: TextInputAction.send,
            maxLength: 65000,
            minLines: 1, maxLines: 3,
            style: const TextStyle(color: Colors.white),
            onSubmitted: (_) => _send(),
            decoration: InputDecoration(
              hintText: t('উত্তর দিন', 'Reply'), counterText: '', filled: false,
              hintStyle: const TextStyle(color: Colors.white70),
              border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none,
            ),
          )),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: text,
            builder: (_, value, _) => IconButton(
              tooltip: t('উত্তর পাঠান', 'Send reply'),
              onPressed: sending || value.text.trim().isEmpty ? null : _send,
              color: Palette.dark.brand, disabledColor: Colors.white38,
              icon: const Icon(LucideIcons.send, size: 20),
            ),
          ),
        ]),
      ),
    );
  }
}

class _SaveAttachmentButton extends StatefulWidget {
  const _SaveAttachmentButton({required this.attachment, required this.destination, required this.color, this.onSaved});
  final Json attachment;
  final AttachmentDestination destination;
  final Color color;
  final VoidCallback? onSaved;

  @override
  State<_SaveAttachmentButton> createState() => _SaveAttachmentButtonState();
}

class _SaveAttachmentButtonState extends State<_SaveAttachmentButton> {
  bool saving = false;

  Future<void> save() async {
    if (saving) return;
    final t = context.read<Prefs>().t;
    final gallery = widget.destination != AttachmentDestination.downloads;
    setState(() => saving = true);
    try {
      await Media.saveAttachment(widget.attachment, widget.destination);
      if (mounted) {
        showMessage(context, gallery
            ? t('গ্যালারিতে সেভ হয়েছে', 'Saved to Gallery')
            : t('Downloads-এ সেভ হয়েছে', 'Saved to Downloads'));
        widget.onSaved?.call();
      }
    } catch (error) {
      if (mounted) {
        final permission = error is PlatformException && error.code == 'storage_permission';
        showMessage(context, permission
            ? t('সেভ করতে স্টোরেজের অনুমতি দিন।', 'Allow storage access to save the attachment.')
            : t('সেভ হয়নি। আবার চেষ্টা করুন।', 'Couldn’t save. Try again.'), error: true);
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Prefs>().t;
    final download = widget.destination == AttachmentDestination.downloads;
    final label = download
        ? t('ডাউনলোড করুন', 'Download')
        : t('গ্যালারিতে সেভ করুন', 'Save to Gallery');
    return IconButton(
      color: widget.color,
      style: download ? IconButton.styleFrom(
        backgroundColor: widget.color.withValues(alpha: .12),
        minimumSize: const Size.square(44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ) : null,
      tooltip: saving ? t('সেভ হচ্ছে…', 'Saving…') : label,
      onPressed: saving ? null : save,
      icon: saving
          ? SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: widget.color))
          : const Icon(LucideIcons.download, size: 20),
    );
  }
}

/// Full-screen photo or video.
class MediaViewer extends StatefulWidget {
  const MediaViewer({super.key, required this.attachment, required this.video, this.title, this.subtitle, this.footer,
    this.previous, this.next, this.previousAttachment, this.nextAttachment, this.onForward, this.onShare,
    this.previousLabel = 'Previous media', this.nextLabel = 'Next media'});
  final Json attachment;
  final bool video;
  final String? title;
  final String? subtitle;
  final Widget? footer;
  final VoidCallback? previous, next, onForward, onShare;
  final Json? previousAttachment, nextAttachment;
  final String previousLabel, nextLabel;
  @override
  State<MediaViewer> createState() => _MediaViewerState();
}

class _MediaViewerState extends State<MediaViewer> {
  final zoom = TransformationController();
  final pointers = <int>{};
  Offset? swipeStart;
  Axis? swipeAxis;
  Offset drag = Offset.zero;
  VoidCallback? afterSlide;
  bool chromeVisible = true;
  File? file;
  VideoPlayerController? player;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    VideoPlayerController? pending;
    try {
      final f = await Media.open(widget.attachment);
      if (!mounted) return;
      if (widget.video) {
        final c = VideoPlayerController.file(f);
        pending = c;
        await c.initialize();
        if (!mounted) return;
        await c.play();
        if (!mounted) return;
        setState(() => player = c);
        pending = null;
      } else {
        setState(() => file = f);
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      await pending?.dispose();
    }
  }

  @override
  void dispose() {
    zoom.dispose();
    player?.dispose();
    super.dispose();
  }

  void _startSwipe(PointerDownEvent event) {
    pointers.add(event.pointer);
    swipeStart = pointers.length == 1 && afterSlide == null && zoom.value.getMaxScaleOnAxis() <= 1.01
        && MediaQuery.viewInsetsOf(context).bottom == 0 ? event.position : null;
    swipeAxis = null;
    if (pointers.length > 1 && afterSlide == null && drag != Offset.zero) setState(() => drag = Offset.zero);
  }

  void _updateSwipe(PointerMoveEvent event, Size size) {
    final start = swipeStart;
    if (start == null || pointers.length != 1) return;
    if (zoom.value.getMaxScaleOnAxis() > 1.01) {
      swipeStart = null;
      if (drag != Offset.zero) setState(() => drag = Offset.zero);
      return;
    }
    final delta = event.position - start;
    if (swipeAxis == null && delta.distance < 14) return;
    swipeAxis ??= delta.dx.abs() > delta.dy.abs() ? Axis.horizontal : Axis.vertical;
    final Offset nextDrag;
    if (swipeAxis == Axis.horizontal) {
      final canMove = delta.dx < 0 ? widget.next != null : widget.previous != null;
      final distance = delta.dx.clamp(-size.width, size.width).toDouble();
      nextDrag = Offset(canMove ? distance : distance * .18, 0);
    } else {
      nextDrag = Offset(0, delta.dy.clamp(0.0, size.height).toDouble());
    }
    if (nextDrag != drag) setState(() => drag = nextDrag);
  }

  void _endSwipe(int pointer, Size size, {bool cancelled = false}) {
    pointers.remove(pointer);
    if (pointers.isNotEmpty || swipeStart == null || afterSlide != null) return;
    swipeStart = null;
    if (drag == Offset.zero) return;
    final canSwipe = !cancelled && zoom.value.getMaxScaleOnAxis() <= 1.01;
    final target = drag.dx < 0 ? widget.next : widget.previous;
    if (canSwipe && drag.dy >= size.height * .45) {
      _slideTo(Offset(0, size.height), () => Navigator.of(context).maybePop());
    } else if (canSwipe && drag.dx.abs() >= size.width * .19 && target != null) {
      _slideTo(Offset(drag.dx.sign * size.width, 0), target);
    } else {
      setState(() => drag = Offset.zero);
    }
  }

  void _slideTo(Offset destination, VoidCallback action) {
    if (drag == destination) {
      setState(() => drag = Offset.zero);
      action();
      return;
    }
    setState(() {
      afterSlide = action;
      drag = destination;
    });
  }

  void _finishSlide() {
    final action = afterSlide;
    if (action == null) return;
    setState(() {
      afterSlide = null;
      drag = Offset.zero;
    });
    action();
  }

  Widget _preview(Json? attachment) {
    final thumb = Media.thumbBytes(attachment?['thumb'] as String?);
    return SizedBox.expand(child: ColoredBox(
      color: Colors.black,
      child: thumb == null ? const Center(child: Icon(LucideIcons.image, color: Colors.white38, size: 34))
          : Image.memory(thumb, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox.shrink()),
    ));
  }

  Widget _content(String Function(String, String) t) {
    final current = file;
    final video = player;
    void toggleChrome() {
      if (MediaQuery.viewInsetsOf(context).bottom == 0) setState(() => chromeVisible = !chromeVisible);
    }
    if (current != null) {
      return GestureDetector(
        onTap: toggleChrome,
        child: InteractiveViewer(
          transformationController: zoom, maxScale: 5,
          child: SizedBox.expand(child: Image.file(current, fit: BoxFit.contain, gaplessPlayback: true)),
        ),
      );
    }
    if (video != null) {
      return ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: video,
        builder: (_, value, _) => Stack(fit: StackFit.expand, children: [
          GestureDetector(behavior: HitTestBehavior.opaque, onTap: toggleChrome,
            child: Center(child: AspectRatio(aspectRatio: value.aspectRatio, child: VideoPlayer(video)))),
          if (!value.isPlaying)
            Center(child: IconButton(
              tooltip: t('ভিডিও চালান', 'Play video'), color: Colors.white,
              style: IconButton.styleFrom(backgroundColor: const Color(0x99000000), minimumSize: const Size.square(60)),
              onPressed: () async {
                if (value.isCompleted) await video.seekTo(Duration.zero);
                if (mounted) await video.play();
              },
              icon: const Icon(Icons.play_arrow_rounded, size: 40),
            )),
        ]),
      );
    }
    return Stack(fit: StackFit.expand, children: [
      _preview(widget.attachment),
      if (failed)
        Center(child: FilledButton.tonal(
          onPressed: () { setState(() => failed = false); unawaited(_load()); },
          child: Text(t('আবার চেষ্টা করুন', 'Retry loading media')),
        ))
      else const Center(child: CircularProgressIndicator(color: Colors.white)),
    ]);
  }

  void _showDetails(String Function(String, String) t) {
    final attachment = widget.attachment;
    final bytes = (attachment['size'] as num?)?.toInt();
    final dimensions = [attachment['width'], attachment['height']].whereType<num>().toList();
    showModalBottomSheet<void>(
      context: context, showDragHandle: true, useSafeArea: true,
      builder: (sheet) => SafeArea(top: false, child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t('মিডিয়ার তথ্য', 'Media details'), style: Theme.of(sheet).textTheme.titleLarge),
          const SizedBox(height: 10),
          Text(attachment['name'] as String? ?? ''),
          if (widget.subtitle != null) Text(widget.subtitle!, style: TextStyle(color: sheet.palette.muted)),
          const SizedBox(height: 5),
          Text([
            widget.video ? t('ভিডিও', 'Video') : t('ছবি', 'Photo'),
            if (bytes != null && bytes > 0) fileSize(bytes),
            if (dimensions.length == 2) '${dimensions[0].round()} × ${dimensions[1].round()}',
          ].join(' · '), style: TextStyle(color: sheet.palette.muted)),
        ]),
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<Prefs?>();
    String t(String bn, String en) => prefs?.t(bn, en) ?? en;
    final video = player;
    final canSave = Media.canExport && (widget.attachment['key'] as String? ?? '').isNotEmpty;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: LayoutBuilder(builder: (context, bounds) {
          final size = bounds.biggest;
          return TweenAnimationBuilder<Offset>(
            tween: Tween(end: drag),
            duration: swipeStart != null ? Duration.zero : const Duration(milliseconds: 170),
            curve: Curves.easeOutCubic,
            onEnd: _finishSlide,
            child: SafeArea(child: Semantics(
              label: widget.video ? t('ভিডিও ভিউয়ার', 'Video viewer') : t('ছবি ভিউয়ার', 'Photo viewer'),
              customSemanticsActions: {
                if (widget.previous != null) CustomSemanticsAction(label: widget.previousLabel): widget.previous!,
                if (widget.next != null) CustomSemanticsAction(label: widget.nextLabel): widget.next!,
              },
              child: Listener(
                key: const ValueKey('media-viewer-viewport'),
                behavior: HitTestBehavior.opaque,
                onPointerDown: _startSwipe,
                onPointerMove: (event) => _updateSwipe(event, size),
                onPointerUp: (event) => _endSwipe(event.pointer, size),
                onPointerCancel: (event) => _endSwipe(event.pointer, size, cancelled: true),
                child: SizedBox.expand(child: _content(t)),
              ),
            )),
            builder: (context, offset, media) {
              final dim = (1 - offset.dy / size.height).clamp(0.0, 1.0);
              return ColoredBox(
                color: Colors.black.withValues(alpha: dim),
                child: ClipRect(child: Stack(fit: StackFit.expand, children: [
                  if (offset.dx != 0)
                    Positioned.fill(child: Transform.translate(
                      offset: Offset(offset.dx + (offset.dx < 0 ? size.width : -size.width), 0),
                      child: SafeArea(child: _preview(offset.dx < 0 ? widget.nextAttachment : widget.previousAttachment)),
                    )),
                  Transform.translate(offset: offset, child: media),
                  if (chromeVisible && offset.dy == 0)
                    Positioned(top: 0, left: 0, right: 0, child: SafeArea(bottom: false, child: Material(
                      color: const Color(0xdd151b20),
                      child: Row(children: [
                        IconButton(tooltip: t('বন্ধ করুন', 'Close viewer'), color: Colors.white,
                          onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(LucideIcons.x)),
                        Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(widget.title ?? (widget.attachment['name'] as String? ?? ''),
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                            if (widget.subtitle != null)
                              Text(widget.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white70, fontSize: 11)),
                          ],
                        ))),
                        if (canSave) _SaveAttachmentButton(attachment: widget.attachment, color: Colors.white,
                          destination: widget.video ? AttachmentDestination.video : AttachmentDestination.image),
                        if (widget.onForward != null)
                          IconButton(tooltip: t('ফরওয়ার্ড', 'Forward'), color: Colors.white,
                            onPressed: widget.onForward, icon: const ForwardMessageIcon()),
                        if (widget.onShare != null)
                          IconButton(tooltip: t('অন্য অ্যাপে শেয়ার', 'Share to another app'), color: Colors.white,
                            onPressed: widget.onShare, icon: const Icon(LucideIcons.share2, size: 19)),
                        IconButton(tooltip: t('মিডিয়ার তথ্য', 'Media details'), color: Colors.white,
                          onPressed: () => _showDetails(t), icon: const Icon(LucideIcons.info, size: 20)),
                      ]),
                    ))),
                  if (chromeVisible && offset.dy == 0 && (video != null || widget.footer != null))
                    Positioned(bottom: 0, left: 0, right: 0, child: SafeArea(top: false, child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (video != null) _MediaVideoControls(controller: video),
                        if (widget.footer != null) widget.footer!,
                      ],
                    ))),
                ])),
              );
            },
          );
        }),
      ),
    );
  }
}

class _Voice extends StatefulWidget {
  const _Voice({required this.message, required this.attachment, required this.mine, required this.pending, this.meta});
  final ChatMessage message;
  final Json attachment;
  final bool mine, pending;
  final Widget? meta;

  @override
  State<_Voice> createState() => _VoiceState();
}

class _VoiceState extends State<_Voice> {
  double? scrub;

  Future<void> _toggle(VoicePlayback voice) async {
    final started = await voice.toggle(widget.message);
    if (!started || !mounted || !await Media.isMediaMuted()) return;
    if (!mounted || !voice.isCurrent(widget.message) || !voice.playing) return;
    final t = context.read<Prefs>().t;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        content: Row(children: [
          const Icon(LucideIcons.volume2, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(t('ভলিউম বাড়ান', 'Please turn the volume up'))),
        ]),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final p = context.palette;
    final colors = ChatThemeScope.of(context);
    final foreground = widget.mine ? colors.ink : p.text;
    final secondary = widget.mine ? colors.meta : p.muted;
    final accent = widget.mine ? colors.ink : p.brand;
    final voice = chat.voice;
    final t = prefs.t;
    final waveform = (widget.attachment['waveform'] as List?)?.whereType<num>().toList() ?? const <num>[];
    final savedDuration = (widget.attachment['durationMs'] as num?)?.toInt() ?? 0;
    final name = chat.nameOf(widget.message.senderId, you: t('আপনি', 'You'));
    final url = chat.profiles[widget.message.senderId]?.avatarUrl ??
        (widget.mine ? (chat.session.user?['avatarUrl'] as String?) : null);
    return ListenableBuilder(
      listenable: voice,
      builder: (_, _) {
        final active = voice.isCurrent(widget.message);
        final playing = active && voice.playing;
        final loading = active && voice.loading;
        final failed = active && voice.failed;
        final rate = voice.speed.toString().replaceFirst(RegExp(r'\.0$'), '');
        final canPlay = !widget.pending && widget.message.local == null;
        final badge = SizedBox(width: 46, child: playing
          ? TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: foreground,
                backgroundColor: foreground.withValues(alpha: .10)),
              onPressed: voice.cycleSpeed,
              child: Text('$rate×', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            )
          : Stack(children: [
              Avatar(name: name, url: url, size: 41),
              Positioned(right: 1, bottom: 0, child: DecoratedBox(
                decoration: BoxDecoration(color: widget.mine ? colors.bubble : colors.incoming, shape: BoxShape.circle),
                child: Padding(padding: const EdgeInsets.all(2), child: Icon(LucideIcons.mic, color: accent, size: 13)),
              )),
            ]));
        return SizedBox(
          width: 270,
          child: Row(children: [
            if (widget.mine) badge,
            IconButton(
              tooltip: playing ? t('বিরতি', 'Pause voice message') : t('ভয়েস চালান', 'Play voice message'),
              onPressed: !canPlay || loading ? null : () => _toggle(voice),
              color: foreground,
              style: IconButton.styleFrom(backgroundColor: foreground.withValues(alpha: .10),
                minimumSize: const Size.square(44), padding: EdgeInsets.zero),
              icon: loading ? SizedBox.square(dimension: 19,
                child: CircularProgressIndicator(strokeWidth: 2, color: accent))
                : Icon(playing ? Icons.pause_rounded : failed ? LucideIcons.rotateCw : Icons.play_arrow_rounded, size: failed ? 19 : 26),
            ),
            const SizedBox(width: 4),
            Expanded(child: StreamBuilder<Duration>(
              stream: active ? voice.player.positionStream : null,
              builder: (_, _) {
                final pos = active && !loading && !failed ? voice.player.position.inMilliseconds : 0;
                final total = active && !loading ? voice.player.duration?.inMilliseconds ?? savedDuration : savedDuration;
                final fraction = total > 0 ? (pos / total).clamp(0.0, 1.0) : 0.0;
                final progress = active && !loading && !failed ? scrub ?? fraction : 0.0;
                return Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(height: 29, child: Stack(fit: StackFit.expand, children: [
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: VoiceWaveform(
                      samples: waveform, color: foreground.withValues(alpha: .28), activeColor: accent, progress: progress,
                    )),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 1, activeTrackColor: Colors.transparent, inactiveTrackColor: Colors.transparent,
                        thumbColor: accent, disabledThumbColor: accent, overlayColor: Colors.transparent,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5, disabledThumbRadius: 5),
                      ),
                      child: Slider(
                        value: progress,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        semanticFormatterCallback: (value) => duration((value * total).round()),
                        onChanged: !active || loading || total <= 0 ? null : (value) => setState(() => scrub = value),
                        onChangeEnd: (value) async {
                          if (voice.isCurrent(widget.message)) {
                            try { await voice.player.seek(Duration(milliseconds: (value * total).round())); } catch (_) {}
                          }
                          if (mounted) setState(() => scrub = null);
                        },
                      ),
                    ),
                  ])),
                  SizedBox(width: double.infinity, child: Wrap(alignment: WrapAlignment.spaceBetween, runSpacing: 2, spacing: 5, children: [
                    Text(duration(pos > 0 ? pos : total), style: TextStyle(fontSize: 11, color: secondary)),
                    if (widget.meta != null) widget.meta!,
                  ])),
                ]);
              },
            )),
            if (!widget.mine) ...[const SizedBox(width: 6), badge],
          ]),
        );
      },
    );
  }
}

class _Document extends StatefulWidget {
  const _Document({super.key, required this.attachment, required this.mine, required this.pending, required this.progress, required this.failed});
  final Json attachment;
  final bool mine;
  final bool pending;
  final double? progress;
  final bool failed;
  @override
  State<_Document> createState() => _DocumentState();
}

class _DocumentState extends State<_Document> {
  bool loading = false;
  bool savedPdf = false;

  bool get isPdf => widget.attachment['mime'] == 'application/pdf' ||
      ((widget.attachment['name'] as String?)?.toLowerCase().endsWith('.pdf') ?? false);

  @override
  void initState() {
    super.initState();
    _restoreDownload();
  }

  @override
  void didUpdateWidget(_Document oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.attachment['mediaId'] != oldWidget.attachment['mediaId'] ||
        widget.attachment['key'] != oldWidget.attachment['key'] || widget.mine != oldWidget.mine) {
      savedPdf = false;
      _restoreDownload();
    }
  }

  Future<void> _restoreDownload() async {
    if (widget.mine || widget.pending || !isPdf) return;
    final attachment = widget.attachment;
    final saved = await Media.isDownloadSaved(attachment);
    if (mounted && saved && widget.attachment['mediaId'] == attachment['mediaId'] &&
        widget.attachment['key'] == attachment['key']) {
      setState(() => savedPdf = true);
    }
  }

  Future<void> open() async {
    if (isPdf) {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PdfReader(attachment: widget.attachment)));
      if (mounted) await _restoreDownload();
      return;
    }
    setState(() => loading = true);
    try {
      final file = await Media.openNamed(widget.attachment);
      final result = await OpenFilex.open(file.path, type: widget.attachment['mime'] as String?);
      if (result.type != ResultType.done) throw StateError('Could not open attachment');
    } catch (_) {
      if (mounted) showMessage(context, context.read<Prefs>().t('ফাইলটি খোলা যায়নি', 'Couldn’t open file'), error: true);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final a = widget.attachment;
    final colors = ChatThemeScope.of(context);
    final fg = widget.mine ? colors.ink : p.text;
    final t = context.read<Prefs>().t;
    final name = a['name'] as String? ?? '';
    final ext = name.contains('.') ? name.split('.').last.toUpperCase() : '';
    final pdf = isPdf;
    final status = widget.failed ? t('পাঠানো যায়নি', 'Failed to send')
        : widget.pending ? (widget.progress == null ? t('পাঠানো হচ্ছে…', 'Sending…') : '${(widget.progress! * 100).round()}%')
        : loading ? t('ফাইল খোলা হচ্ছে…', 'Opening…')
        : [fileSize((a['size'] as num?)?.toInt() ?? 0), pdf ? 'PDF' : ext].where((s) => s.isNotEmpty).join(' · ');
    final Widget action;
    if ((loading || widget.pending) && !widget.failed) {
      action = SizedBox.square(dimension: 18, child: CircularProgressIndicator(value: widget.progress, strokeWidth: 2, color: fg));
    } else if (Media.canExport && !widget.failed) {
      action = _SaveAttachmentButton(attachment: a, destination: AttachmentDestination.downloads, color: fg,
        onSaved: !widget.mine && pdf ? () => setState(() => savedPdf = true) : null);
    } else {
      action = Icon(widget.failed ? LucideIcons.circleAlert : LucideIcons.arrowUpRight, size: 18, color: fg);
    }
    return Container(
      width: 260,
      padding: const EdgeInsets.fromLTRB(4, 3, 8, 3),
      decoration: BoxDecoration(color: widget.mine ? fg.withValues(alpha: 0.06) : p.surface3.withValues(alpha: .55), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Expanded(
          child: InkWell(
            onTap: widget.pending || widget.failed || loading ? null : open,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
              child: Row(children: [
                Container(
                  width: 40,
                  height: 42,
                  decoration: BoxDecoration(color: pdf ? const Color(0xff993e53) : fg.withValues(alpha: .12), borderRadius: BorderRadius.circular(9)),
                  child: pdf ? const Center(child: Text('PDF', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700))) : Icon(LucideIcons.fileText, color: fg),
                ),
                const SizedBox(width: 8),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontWeight: FontWeight.w500)),
                  Text(status, style: TextStyle(fontSize: 12, color: fg, fontWeight: FontWeight.w400)),
                ])),
              ]),
            ),
          ),
        ),
        if (!savedPdf || loading) ...[
          const SizedBox(width: 4),
          SizedBox(width: 44, child: Center(child: action)),
        ],
      ]),
    );
  }
}

// The server cannot read encrypted poll options. Ignore votes for nonexistent options and count
// each voter only once in single-choice polls, even if a modified client submits more.
Map<int, List<String>> _pollVotes(ChatMessage message, int optionCount, bool multiple) {
  final counted = <String>{};
  return {
    for (final entry in ([...?message.pollVotes]..sort((a, b) => a.key.compareTo(b.key))))
      if (entry.key >= 0 && entry.key < optionCount)
        entry.key: multiple ? entry.value : [for (final id in entry.value) if (counted.add(id)) id],
  };
}

class PollView extends StatefulWidget {
  const PollView({super.key, required this.message, required this.mine, this.meta});
  final ChatMessage message;
  final bool mine;
  final Widget? meta;

  static Color surface(BuildContext context, bool mine) => mine
      ? Color.alphaBlend(ChatThemeScope.of(context).bubble.withValues(alpha: .2), context.palette.surface)
      : context.palette.surface;

  @override
  State<PollView> createState() => _PollViewState();
}

class _PollViewState extends State<PollView> {
  bool saving = false;

  Future<void> _vote(List<int> next) async {
    if (saving) return;
    final chat = context.read<Chat>();
    final t = context.read<Prefs>().t;
    final message = widget.message;
    setState(() => saving = true);
    try {
      await chat.vote(message.conversationId, message.id, next, pollRevision: message.editedAt);
    } catch (error) {
      if (mounted) {
        final message = error is ApiError && error.details?['reason'] == 'poll_changed'
            ? t('পোল বদলেছে। নতুন অপশন দেখে ভোট দিন।', 'The poll changed. Review the updated options before voting.')
            : t('ভোট সেভ হয়নি। আবার চেষ্টা করুন।', 'Couldn’t save your vote. Try again.');
        showMessage(context, message, error: true);
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.read<Chat>();
    final prefs = context.read<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final message = widget.message;
    final poll = message.poll!;
    final options = List<String>.from(poll['options'] as List);
    final multiple = poll['multiple'] == true;
    final votes = _pollVotes(message, options.length, multiple);
    final voters = votes.values.expand((ids) => ids).toSet().length;
    final chosen = votes.entries.where((entry) => entry.value.contains(chat.me)).map((entry) => entry.key).toSet();
    final surface = PollView.surface(context, widget.mine);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = dark ? const Color(0xffffc735) : const Color(0xff895200);
    final divider = Color.alphaBlend(p.text.withValues(alpha: .12), surface);

    return SizedBox(
      width: 304,
      child: Material(
        color: surface,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(13))),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(poll['question'] as String? ?? '', style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w600, height: 1.38)),
              const SizedBox(height: 4),
              Row(children: [
                Icon(multiple ? LucideIcons.listChecks : LucideIcons.circleDot, size: 14, color: p.muted),
                const SizedBox(width: 5),
                Expanded(child: Text(multiple ? t('এক বা একাধিক বেছে নিন', 'Select one or more') : t('একটি বেছে নিন', 'Select one'),
                  style: TextStyle(color: p.muted, fontSize: 12))),
              ]),
            ]),
          ),
          for (var index = 0; index < options.length; index++)
            Padding(
              padding: const EdgeInsets.fromLTRB(7, 0, 7, 4),
              child: Semantics(
                selected: chosen.contains(index),
                button: true,
                child: Material(
                  color: surface,
                  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(11))),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: message.local != null || saving ? null : () {
                      final next = {...chosen};
                      if (!next.remove(index)) {
                        if (!multiple) next.clear();
                        next.add(index);
                      }
                      unawaited(_vote(next.toList()));
                    },
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 51),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Container(
                          width: 22, height: 22,
                          decoration: BoxDecoration(
                            color: chosen.contains(index) ? accent : Colors.transparent,
                            shape: BoxShape.circle,
                            border: Border.all(color: chosen.contains(index) ? accent : p.muted, width: 1.5),
                          ),
                          child: chosen.contains(index) ? Icon(LucideIcons.check, size: 14, color: dark ? const Color(0xff211400) : Colors.white) : null,
                        ),
                        const SizedBox(width: 9),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Expanded(child: Text(options[index], style: TextStyle(color: p.text, height: 1.35))),
                            const SizedBox(width: 6),
                            for (final id in (votes[index] ?? const <String>[]).take(2))
                              if (chat.profiles[id] case final profile?)
                                Padding(padding: const EdgeInsets.only(right: 4), child: ExcludeSemantics(
                                  child: Avatar(name: profile.name, url: profile.avatarUrl, size: 16),
                                )),
                            Text(digits((votes[index]?.length ?? 0).toString(), prefs), style: TextStyle(color: p.muted, fontSize: 12)),
                          ]),
                          const SizedBox(height: 7),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(9),
                            child: LinearProgressIndicator(
                              value: voters == 0 ? 0 : (votes[index]?.length ?? 0) / voters,
                              minHeight: 6,
                              color: accent,
                              backgroundColor: Color.alphaBlend(accent.withValues(alpha: .2), surface),
                            ),
                          ),
                        ])),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          if (widget.meta case final meta?)
            Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: Align(alignment: Alignment.centerRight, child: meta)),
          if (message.local == null)
            Column(children: [
              Divider(height: 1, color: divider),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  style: TextButton.styleFrom(foregroundColor: accent, minimumSize: const Size(0, 44)),
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    useSafeArea: true,
                    isScrollControlled: true,
                    showDragHandle: true,
                    backgroundColor: p.surface,
                    builder: (_) => _PollDetails(conversationId: message.conversationId, messageId: message.id),
                  ),
                  child: Text(t('ভোট দেখুন', 'View votes'), style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
            ]),
        ]),
      ),
    );
  }
}

class _PollDetails extends StatefulWidget {
  const _PollDetails({required this.conversationId, required this.messageId});
  final String conversationId, messageId;

  @override
  State<_PollDetails> createState() => _PollDetailsState();
}

class _PollDetailsState extends State<_PollDetails> {
  final requestedProfiles = <String>{};

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final message = chat.threads[widget.conversationId]?.items.where((m) => m.id == widget.messageId && !m.deleted).firstOrNull;
    final poll = message?.poll;
    if (message == null || poll == null) {
      return SafeArea(
        child: Padding(padding: const EdgeInsets.all(24),
          child: Text(t('পোলটি আর দেখা যাচ্ছে না', 'This poll is no longer available'))),
      );
    }

    final options = List<String>.from(poll['options'] as List);
    final votes = _pollVotes(message, options.length, poll['multiple'] == true);
    final voters = votes.values.expand((ids) => ids).toSet();
    final missing = voters.where((id) => !chat.profiles.containsKey(id) && requestedProfiles.add(id)).toList();
    if (missing.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(chat.loadProfiles(missing));
      });
    }

    return FractionallySizedBox(
      heightFactor: .78,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 10, 4),
          child: Row(children: [
            Expanded(child: Text(t('পোলের বিস্তারিত', 'Poll details'), style: Theme.of(context).textTheme.titleLarge)),
            IconButton(tooltip: t('বন্ধ করুন', 'Close'), icon: const Icon(LucideIcons.x), onPressed: () => Navigator.pop(context)),
          ]),
        ),
        Divider(height: 1, color: p.border),
        Expanded(child: SafeArea(
          top: false,
          child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(poll['question'] as String, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 6),
                Text(t('${digits('${voters.length}', prefs)} জন ভোট দিয়েছেন',
                    voters.length == 1 ? '1 person voted' : '${voters.length} people voted'),
                    style: TextStyle(color: p.muted)),
              ]),
            )),
            for (final (index, option) in options.indexed)
              _option(option, votes[index] ?? const [], chat, prefs, p),
          ],
          ),
        )),
      ]),
    );
  }

  Widget _option(String option, List<String> ids, Chat chat, Prefs prefs, Palette p) {
    final t = prefs.t;
    final count = digits('${ids.length}', prefs);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      sliver: DecoratedSliver(
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(13), border: Border.all(color: p.border)),
        sliver: SliverList.builder(
        itemCount: ids.isEmpty ? 2 : ids.length + 1,
        itemBuilder: (_, index) {
          if (index == 0) {
            return DecoratedBox(
              decoration: BoxDecoration(color: p.surface2, borderRadius: const BorderRadius.vertical(top: Radius.circular(13))),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(children: [
                  Expanded(child: Text(option, style: TextStyle(color: p.text, fontWeight: FontWeight.w600))),
                  const SizedBox(width: 12),
                  Text(t('$countটি ভোট', ids.length == 1 ? '1 vote' : '$count votes'), style: TextStyle(color: p.muted)),
                ]),
              ),
            );
          }
          if (ids.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Text(t('এখনও কেউ ভোট দেননি', 'No votes yet'), style: TextStyle(color: p.muted, fontSize: 13)),
            );
          }
          final id = ids[index - 1];
          final profile = chat.profiles[id];
          final name = id == chat.me ? t('আপনি', 'You') : profile?.name ?? t('অজানা ব্যবহারকারী', 'Unknown user');
          return Column(mainAxisSize: MainAxisSize.min, children: [
            Divider(height: 1, color: p.border),
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              leading: Avatar(name: name, url: profile?.avatarUrl, size: 32),
              title: Text(name, style: TextStyle(color: p.text, fontWeight: FontWeight.w400)),
            ),
          ]);
        },
        ),
      ),
    );
  }
}

const _shade = [Shadow(color: Color(0x99000000), blurRadius: 4)];

class _MediaVideoControls extends StatelessWidget {
  const _MediaVideoControls({required this.controller});
  final VideoPlayerController controller;

  String _clock(Duration d) {
    final s = d.inSeconds;
    return s >= 3600
        ? '${s ~/ 3600}:${(s % 3600 ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}'
        : '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = controller;
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: c,
      builder: (context, v, _) {
        final total = v.duration.inMilliseconds;
        final at = v.position.inMilliseconds.clamp(0, total == 0 ? 0 : total);
        return DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0xcc000000)]),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 16, 0),
            child: Row(children: [
              IconButton(
                onPressed: () async {
                  if (v.isPlaying) return c.pause();
                  if (v.isCompleted || (total > 0 && at >= total - 150)) await c.seekTo(Duration.zero);
                  if (context.mounted) await c.play();
                },
                icon: Icon(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 28),
              ),
              Text(_clock(v.position), style: const TextStyle(color: Colors.white, fontSize: 13, fontFeatures: [FontFeature.tabularFigures()])),
              Expanded(child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3, activeTrackColor: p.brand,
                  inactiveTrackColor: Colors.white.withValues(alpha: .28),
                  secondaryActiveTrackColor: Colors.white.withValues(alpha: .45),
                  thumbColor: p.brand,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                ),
                child: Slider(
                  value: total == 0 ? 0 : at / total,
                  secondaryTrackValue: total == 0 || v.buffered.isEmpty ? null : (v.buffered.last.end.inMilliseconds / total).clamp(0.0, 1.0),
                  onChanged: total == 0 ? null : (x) => c.seekTo(Duration(milliseconds: (x * total).round())),
                ),
              )),
              Text(_clock(v.duration), style: const TextStyle(color: Colors.white70, fontSize: 13, fontFeatures: [FontFeature.tabularFigures()])),
            ]),
          ),
        );
      },
    );
  }
}
