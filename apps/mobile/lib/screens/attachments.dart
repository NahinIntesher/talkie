import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../chat/chat.dart';
import '../chat/media.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../ui/format.dart';
import '../ui/chat_theme.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class AttachmentView extends StatelessWidget {
  const AttachmentView({super.key, required this.message, required this.attachment, required this.mine, this.radius});
  final ChatMessage message;
  final Json attachment;
  final bool mine;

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
        return _Voice(attachment: attachment, mine: mine, pending: pending);
      default:
        return _Document(attachment: attachment, mine: mine, pending: pending,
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
  const PhotoAlbum({super.key, required this.message, required this.attachments});
  final ChatMessage message;
  final List<Json> attachments;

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
        borderRadius: BorderRadius.circular(13),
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
  Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => ChangeNotifierProvider.value(value: chat, child: ChangeNotifierProvider.value(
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
  bool failed = false;

  String _key(ChatMessage message, Json item) => '${message.id}/${item['mediaId']}';

  Future<void> older(Chat chat, String id) async {
    setState(() { loading = true; failed = false; });
    try {
      await chat.loadOlder(id);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final t = context.watch<Prefs>().t;
    final thread = chat.threads[widget.message.conversationId];
    final entries = <(ChatMessage, Json)>[
      for (final m in thread?.items ?? [widget.message])
        if (!m.deleted && (m.kind == 'image' || m.kind == 'video'))
          for (final a in m.attachments)
            if ((a['key'] as String? ?? '').isNotEmpty) (m, a),
    ];
    if (entries.isEmpty) entries.add((widget.message, widget.attachment));
    final located = entries.indexWhere((entry) => _key(entry.$1, entry.$2) == selected);
    final index = located < 0 ? 0 : located;
    final (message, item) = entries[index];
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
      title: '${index + 1} / ${entries.length}',
      previous: index > 0 ? () => move(index - 1) : null,
      next: index + 1 < entries.length ? () => move(index + 1) : null,
      previousLabel: previous,
      nextLabel: next,
      footer: SizedBox(height: 64, child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          if (thread?.hasMore == true)
            TextButton(onPressed: loading ? null : () => older(chat, widget.message.conversationId),
              child: Text(loading ? t('লোড হচ্ছে…', 'Loading…') : failed ? t('আবার চেষ্টা', 'Retry') : t('পুরোনো মিডিয়া', 'Older media'))),
          for (var i = (index - 8).clamp(0, entries.length); i < (index + 9).clamp(0, entries.length); i++)
            Padding(padding: const EdgeInsets.only(right: 5), child: OutlinedButton(
              style: OutlinedButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(48, 44),
                side: BorderSide(color: i == index ? const Color(0xffffb42f) : Colors.white30)),
              onPressed: () => move(i),
              child: _GalleryThumbnail(ref: entries[i].$2, video: visualIsVideo(entries[i].$1, entries[i].$2)),
            )),
        ],
      )),
    );
  }
}

class _GalleryThumbnail extends StatelessWidget {
  const _GalleryThumbnail({required this.ref, required this.video});
  final Json ref;
  final bool video;
  @override
  Widget build(BuildContext context) {
    final bytes = Media.thumbBytes(ref['thumb'] as String?);
    return SizedBox(width: 46, height: 46, child: bytes == null
        ? Icon(video ? LucideIcons.video : LucideIcons.image, color: Colors.white70, size: 18)
        : Image.memory(bytes, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(LucideIcons.image, color: Colors.white70)));
  }
}

class _SaveAttachmentButton extends StatefulWidget {
  const _SaveAttachmentButton({required this.attachment, required this.destination, required this.color});
  final Json attachment;
  final AttachmentDestination destination;
  final Color color;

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
    final label = widget.destination == AttachmentDestination.downloads
        ? t('ডাউনলোড করুন', 'Download')
        : t('গ্যালারিতে সেভ করুন', 'Save to Gallery');
    return IconButton(
      color: widget.color,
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
  const MediaViewer({super.key, required this.attachment, required this.video, this.title, this.footer,
    this.previous, this.next, this.previousLabel = 'Previous media', this.nextLabel = 'Next media'});
  final Json attachment;
  final bool video;
  final String? title;
  final Widget? footer;
  final VoidCallback? previous, next;
  final String previousLabel, nextLabel;
  @override
  State<MediaViewer> createState() => _MediaViewerState();
}

class _MediaViewerState extends State<MediaViewer> {
  final zoom = TransformationController();
  final pointers = <int>{};
  Offset? swipeStart;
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

  void _swipePhoto(PointerUpEvent event) {
    pointers.remove(event.pointer);
    final start = swipeStart;
    swipeStart = null;
    if (start == null || zoom.value.getMaxScaleOnAxis() > 1.01) return;
    final delta = event.position - start;
    if (delta.dx.abs() < 55 || delta.dx.abs() < delta.dy.abs() * 1.4) return;
    (delta.dx < 0 ? widget.next : widget.previous)?.call();
  }

  @override
  Widget build(BuildContext context) {
    final c = player;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white,
        title: widget.title == null ? null : Text(widget.title!),
        actions: [
          if (Media.canExport && widget.attachment['key'] is String && (widget.attachment['key'] as String).isNotEmpty)
            _SaveAttachmentButton(
              attachment: widget.attachment,
              destination: widget.video ? AttachmentDestination.video : AttachmentDestination.image,
              color: Colors.white,
            ),
        ]),
      body: SafeArea(top: false, child: Center(
        child: failed
            ? const Icon(LucideIcons.imageOff, color: Colors.white54, size: 48)
            : file != null
                ? Listener(
                    onPointerDown: (event) {
                      pointers.add(event.pointer);
                      swipeStart = pointers.length == 1 ? event.position : null;
                    },
                    onPointerUp: _swipePhoto,
                    onPointerCancel: (event) {
                      pointers.remove(event.pointer);
                      swipeStart = null;
                    },
                    behavior: HitTestBehavior.opaque,
                    child: InteractiveViewer(transformationController: zoom, maxScale: 5, child: Image.file(file!)),
                  )
                : c != null
                    ? _VideoPlayerView(controller: c, previous: widget.previous, next: widget.next)
                    : const CircularProgressIndicator(color: Colors.white),
      )),
      bottomNavigationBar: widget.footer == null ? null : SafeArea(top: false, child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(tooltip: widget.previousLabel, color: Colors.white,
              disabledColor: Colors.white30, icon: const Icon(LucideIcons.chevronLeft), onPressed: widget.previous),
            const SizedBox(width: 16),
            IconButton(tooltip: widget.nextLabel, color: Colors.white,
              disabledColor: Colors.white30, icon: const Icon(LucideIcons.chevronRight), onPressed: widget.next),
          ]),
          widget.footer!,
        ],
      )),
    );
  }
}

class _Voice extends StatefulWidget {
  const _Voice({required this.attachment, required this.mine, required this.pending});
  final Json attachment;
  final bool mine;
  final bool pending;
  @override
  State<_Voice> createState() => _VoiceState();
}

class _VoiceState extends State<_Voice> {
  final player = AudioPlayer();
  bool loading = false;
  bool ready = false;
  int speed = 0;
  static const _speeds = [1.0, 1.5, 2.0];
  StreamSubscription<PlayerState>? sub;

  void _cycleSpeed() {
    setState(() => speed = (speed + 1) % _speeds.length);
    unawaited(player.setSpeed(_speeds[speed]));
  }

  Future<void> _seek(double fraction, int total) async {
    if (widget.pending || total <= 0) return;
    if (!ready) {
      await toggle();
      if (!ready) return;
    }
    await player.seek(Duration(milliseconds: (total * fraction.clamp(0, 1)).round()));
  }

  @override
  void initState() {
    super.initState();
    sub = player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed) {
        player.pause();
        player.seek(Duration.zero);
      }
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    sub?.cancel();
    player.dispose();
    super.dispose();
  }

  Future<void> toggle() async {
    if (player.playing) return player.pause();
    if (!ready) {
      setState(() => loading = true);
      try {
        final file = await Media.open(widget.attachment);
        await player.setFilePath(file.path);
        ready = true;
      } catch (_) {
        if (mounted) setState(() => loading = false);
        return;
      }
      if (mounted) setState(() => loading = false);
    }
    player.play();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ink = ChatThemeScope.of(context).ink;
    final fg = widget.mine ? ink : p.brand;
    final dim = widget.mine ? ink.withValues(alpha: 0.38) : p.surface3;
    final bars = ((widget.attachment['waveform'] as List?) ?? List.filled(48, 30)).map((v) => (v as num).toDouble()).toList();
    final total = (widget.attachment['durationMs'] as num?)?.toInt() ?? 0;
    return SizedBox(
      width: 230,
      child: Row(children: [
        GestureDetector(
          onTap: widget.pending ? null : toggle,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: widget.mine ? ink.withValues(alpha: 0.16) : p.brandSoft, shape: BoxShape.circle),
            child: loading
                ? Padding(padding: const EdgeInsets.all(11), child: CircularProgressIndicator(strokeWidth: 2, color: fg))
                : Icon(player.playing ? LucideIcons.pause : LucideIcons.play, color: fg, size: 20),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: StreamBuilder<Duration>(
            stream: player.positionStream,
            builder: (context, snap) {
              final pos = snap.data?.inMilliseconds ?? 0;
              final fraction = total == 0 ? 0.0 : pos / total;
              return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                LayoutBuilder(
                  builder: (context, box) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) => _seek(d.localPosition.dx / box.maxWidth, total),
                    onHorizontalDragUpdate: (d) => _seek(d.localPosition.dx / box.maxWidth, total),
                    child: SizedBox(
                  height: 28,
                  child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                    for (var i = 0; i < bars.length; i += 2)
                      Expanded(
                        child: Container(
                          height: 4 + 22 * (bars[i] / 100).clamp(0, 1),
                          margin: const EdgeInsets.symmetric(horizontal: 0.8),
                          decoration: BoxDecoration(color: i / bars.length <= fraction && pos > 0 ? fg : dim, borderRadius: BorderRadius.circular(9)),
                        ),
                      ),
                  ]),
                ),
                  ),
                ),
                Row(children: [
                  Text(duration(pos > 0 ? pos : total), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: widget.mine ? ink : p.muted)),
                  const Spacer(),
                  if (ready)
                    GestureDetector(
                      onTap: _cycleSpeed,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                        decoration: BoxDecoration(color: widget.mine ? ink.withValues(alpha: 0.16) : p.surface3, borderRadius: BorderRadius.circular(99)),
                        child: Text('${_speeds[speed] == 1.5 ? '1.5' : _speeds[speed].toInt()}×', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: widget.mine ? ink : p.muted)),
                      ),
                    ),
                ]),
              ]);
            },
          ),
        ),
      ]),
    );
  }
}

class _Document extends StatefulWidget {
  const _Document({required this.attachment, required this.mine, required this.pending, required this.progress, required this.failed});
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

  Future<void> open() async {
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
    final pdf = ext == 'PDF' || a['mime'] == 'application/pdf';
    final status = widget.failed ? t('পাঠানো যায়নি', 'Failed to send')
        : widget.pending ? (widget.progress == null ? t('পাঠানো হচ্ছে…', 'Sending…') : '${(widget.progress! * 100).round()}%')
        : loading ? t('ফাইল খোলা হচ্ছে…', 'Opening…')
        : [pdf ? 'PDF' : ext, fileSize((a['size'] as num?)?.toInt() ?? 0)].where((s) => s.isNotEmpty).join(' · ');
    return InkWell(
      onTap: widget.pending || loading ? null : open,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: 240,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: widget.mine ? fg.withValues(alpha: 0.06) : p.surface3.withValues(alpha: .55), borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: pdf ? const Color(0xff993e53) : fg.withValues(alpha: .12), borderRadius: BorderRadius.circular(9)),
            child: pdf ? const Center(child: Text('PDF', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800))) : Icon(LucideIcons.fileText, color: fg),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontWeight: FontWeight.w500)),
              Text(status, style: TextStyle(fontSize: 12, color: fg, fontWeight: FontWeight.w400)),
            ]),
          ),
          const SizedBox(width: 8),
          if ((loading || widget.pending) && !widget.failed)
            SizedBox.square(dimension: 18, child: CircularProgressIndicator(value: widget.progress, strokeWidth: 2, color: fg))
          else if (Media.canExport && !widget.failed && !widget.pending)
            _SaveAttachmentButton(attachment: a, destination: AttachmentDestination.downloads, color: fg)
          else Icon(widget.failed ? LucideIcons.circleAlert : LucideIcons.arrowUpRight, size: 18, color: fg),
        ]),
      ),
    );
  }
}

class PollView extends StatelessWidget {
  const PollView({super.key, required this.message, required this.mine});
  final ChatMessage message;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final chat = context.read<Chat>();
    final prefs = context.read<Prefs>();
    final p = context.palette;
    final poll = message.poll!;
    final options = List<String>.from(poll['options'] as List);
    final multiple = poll['multiple'] == true;
    // The server cannot read the poll, so a modified app could vote for a missing option or several in a
    // single-choice poll: only votes the poll allows are counted (one per person, the first option they chose).
    final counted = <String>{};
    final votes = <int, List<String>>{};
    final sorted = [...?message.pollVotes]..sort((a, b) => a.key.compareTo(b.key));
    for (final v in sorted) {
      if (v.key < 0 || v.key >= options.length) continue;
      votes[v.key] = multiple ? v.value : [for (final u in v.value) if (counted.add(u)) u];
    }
    final voters = votes.values.expand((u) => u).toSet().length;
    final mineSelected = votes.entries.where((e) => e.value.contains(chat.me)).map((e) => e.key).toSet();
    final fg = mine ? ChatThemeScope.of(context).ink : p.text;
    return SizedBox(
      width: 250,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(poll['question'] as String? ?? '', style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: 16)),
        const SizedBox(height: 8),
        for (var i = 0; i < options.length; i++)
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: message.local != null
                ? null
                : () {
                    final next = {...mineSelected};
                    if (next.contains(i)) {
                      next.remove(i);
                    } else {
                      if (!multiple) next.clear();
                      next.add(i);
                    }
                    chat.vote(message.conversationId, message.id, next.toList()).catchError((_) {});
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(children: [
                Icon(mineSelected.contains(i) ? LucideIcons.circleCheck : LucideIcons.circle, size: 20, color: mine ? fg : p.brand),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(options[i], style: TextStyle(color: fg, fontWeight: FontWeight.w400))),
                      Text(digits('${votes[i]?.length ?? 0}', prefs), style: TextStyle(color: fg, fontWeight: FontWeight.w700)),
                    ]),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                      value: voters == 0 ? 0 : (votes[i]?.length ?? 0) / voters,
                      minHeight: 5,
                      borderRadius: BorderRadius.circular(9),
                      color: mine ? fg : p.brand,
                      backgroundColor: mine ? fg.withValues(alpha: 0.16) : p.surface3,
                    ),
                  ]),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}

const _shade = [Shadow(color: Color(0x99000000), blurRadius: 4)];

/// Full-screen video: tap to pause or play; underneath, the time played, a seek bar in Talkie's colour and the length.
class _VideoPlayerView extends StatelessWidget {
  const _VideoPlayerView({required this.controller, this.previous, this.next});
  final VideoPlayerController controller;
  final VoidCallback? previous, next;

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
        return Stack(fit: StackFit.expand, children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragEnd: previous == null && next == null ? null : (details) {
              final velocity = details.primaryVelocity ?? 0;
              if (velocity.abs() >= 200) (velocity < 0 ? next : previous)?.call();
            },
            onTap: () async {
              if (v.isPlaying) return c.pause();
              if (v.isCompleted || (total > 0 && at >= total - 150)) await c.seekTo(Duration.zero);
              await c.play();
            },
            child: Center(child: AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(c))),
          ),
          if (!v.isPlaying)
            IgnorePointer(
              child: Center(
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), shape: BoxShape.circle),
                  child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 44),
                ),
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00000000), Color(0x99000000)]),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 18, 16, 14),
                child: Row(children: [
                  IconButton(
                    onPressed: () => v.isPlaying ? c.pause() : c.play(),
                    icon: Icon(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 30),
                  ),
                  Text(_clock(v.position), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13, fontFeatures: [FontFeature.tabularFigures()])),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        activeTrackColor: p.brand,
                        inactiveTrackColor: Colors.white.withValues(alpha: 0.28),
                        secondaryActiveTrackColor: Colors.white.withValues(alpha: 0.45),
                        thumbColor: p.brand,
                        overlayColor: p.brand.withValues(alpha: 0.18),
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                      ),
                      child: Slider(
                        value: total == 0 ? 0 : at / total,
                        secondaryTrackValue: total == 0 || v.buffered.isEmpty ? null : (v.buffered.last.end.inMilliseconds / total).clamp(0.0, 1.0),
                        onChanged: total == 0 ? null : (x) => c.seekTo(Duration(milliseconds: (x * total).round())),
                      ),
                    ),
                  ),
                  Text(_clock(v.duration), style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w700, fontSize: 13, fontFeatures: [FontFeature.tabularFigures()])),
                ]),
              ),
            ),
          ),
        ]);
      },
    );
  }
}
