import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mime/mime.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../chat/chat.dart';
import '../chat/media.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../core/session.dart';
import '../ui/format.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'status.dart';
import 'status_photo_editor.dart';
import '../screens/empty_state.dart';

class StatusScreen extends StatelessWidget {
  const StatusScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final statuses = context.watch<Statuses>();
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final session = context.watch<Session>();
    final p = context.palette;
    final t = prefs.t;
    final recent = statuses.groups.where((g) => !g.allViewed && !statuses.muted.contains(g.ownerId)).toList();
    final viewed = statuses.groups.where((g) => g.allViewed && !statuses.muted.contains(g.ownerId)).toList();
    final mutedGroups = statuses.groups.where((g) => statuses.muted.contains(g.ownerId)).toList();
    final name = session.user?['displayName'] as String? ?? '';

    Future<void> muteMenu(StatusGroup g) async {
      final isMuted = statuses.muted.contains(g.ownerId);
      final who = chat.nameOf(g.ownerId);
      final choice = await showModalBottomSheet<bool>(
        context: context,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: Icon(isMuted ? LucideIcons.bell : LucideIcons.bellOff, color: p.muted),
              title: Text(isMuted ? t('$who-এর স্ট্যাটাস আনমিউট', 'Unmute $who') : t('$who-এর স্ট্যাটাস মিউট', 'Mute $who'), style: TextStyle(fontWeight: FontWeight.w700, color: p.text)),
              onTap: () => Navigator.pop(sheet, true),
            ),
            const SizedBox(height: 8),
          ]),
        ),
      );
      if (choice != true || !context.mounted) return;
      try {
        await statuses.mute(g.ownerId, !isMuted);
      } catch (error) {
        if (context.mounted) showMessage(context, '$error', error: true);
      }
    }

    Widget row(StatusGroup g, {bool dim = false}) => Opacity(
        opacity: dim ? 0.6 : 1,
        child: ListTile(
          onLongPress: () => muteMenu(g),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          leading: _Ring(segments: g.items.length, seen: g.allViewed, child: Avatar(name: chat.nameOf(g.ownerId), url: chat.profiles[g.ownerId]?.avatarUrl, size: 48)),
          title: Text(chat.nameOf(g.ownerId), style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(listTime(g.latest, prefs), style: TextStyle(color: p.subtle, fontWeight: FontWeight.w600)),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => StatusViewer(items: g.items))),
        ));

    return Scaffold(
      appBar: AppBar(title: PageTitle(t('স্ট্যাটাস', 'Status')), titleSpacing: 20, actions: [
        BarButton(
          icon: LucideIcons.pencil,
          tooltip: t('লেখা স্ট্যাটাস', 'Text status'),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _TextComposer())),
        ),
        BarButton(icon: LucideIcons.camera, tooltip: t('ছবি বা ভিডিও', 'Photo or video'), onPressed: () => _pickMedia(context)),
        const SizedBox(width: 12),
      ]),
      body: RefreshIndicator(
        onRefresh: statuses.load,
        child: CustomScrollView(physics: const AlwaysScrollableScrollPhysics(), slivers: [
          SliverList.list(children: [
          const SizedBox(height: 8),
          if (statuses.loadFailed)
            TextButton(onPressed: statuses.load, child: Text(t('স্ট্যাটাস আবার লোড করুন', 'Retry loading statuses'))),
          // "My status" as a card: views and reactions at a glance.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Material(
              color: p.surface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: p.border)),
              clipBehavior: Clip.antiAlias,
              child:
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                leading: statuses.mine.isEmpty
                    ? Stack(clipBehavior: Clip.none, children: [
                        Avatar(name: name, url: session.user?['avatarUrl'] as String?, size: 52),
                        Positioned(
                          right: -2,
                          bottom: -2,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(color: Palette.fill[1], shape: BoxShape.circle, border: Border.all(color: p.bg, width: 2.5)),
                            child: const Icon(LucideIcons.plus, size: 13, color: Palette.onBrand),
                          ),
                        ),
                      ])
                    : _Ring(segments: statuses.mine.length, seen: true, child: Avatar(name: name, url: session.user?['avatarUrl'] as String?, size: 48)),
                title: Text(t('আমার স্ট্যাটাস', 'My status'), style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: statuses.mine.isEmpty ? null : Text(listTime(statuses.mine.last.time, prefs), style: TextStyle(color: p.subtle, fontWeight: FontWeight.w600)),
                trailing: statuses.mine.isEmpty
                    ? null
                    : _Counts(
                        views: statuses.mine.fold(0, (sum, i) => sum + i.viewCount),
                        reactions: statuses.mine.fold(0, (sum, i) => sum + i.reactionCount),
                        color: p.subtle,
                      ),
                onTap: statuses.mine.isEmpty ? () => _pickMedia(context) : () => Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => StatusViewer(items: statuses.mine))),
              ),
            ),
          ),
          if (recent.isNotEmpty) _Header(t('সাম্প্রতিক', 'Recent')),
          ]),
          if (recent.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 210,
                  mainAxisExtent: 182,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                ),
                itemCount: recent.length,
                itemBuilder: (_, i) => _StoryCard(
                  group: recent[i],
                  name: chat.nameOf(recent[i].ownerId),
                  avatarUrl: chat.profiles[recent[i].ownerId]?.avatarUrl,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => StatusViewer(items: recent[i].items))),
                  onLongPress: () => muteMenu(recent[i]),
                ),
              ),
            ),
          SliverList.list(children: [
          if (viewed.isNotEmpty) _Header(t('দেখা হয়েছে', 'Viewed')),
          ...viewed.map(row),
          if (mutedGroups.isNotEmpty) _Header(t('মিউট করা', 'Muted')),
          ...mutedGroups.map((g) => row(g, dim: true)),
          const SizedBox(height: 100),
          ]),
        ]),
      ),
    );
  }

  static Future<void> _pickMedia(BuildContext context) async {
    final picked = await ImagePicker().pickMedia(maxWidth: 2560, maxHeight: 2560, imageQuality: 86);
    if (picked == null || !context.mounted) return;
    await postStatusMedia(context, picked);
  }
}

/// Posts a picked photo or video as the user's status.
Future<void> postStatusMedia(BuildContext context, XFile picked) async {
  final statuses = context.read<Statuses>();
  final t = context.read<Prefs>().t;
  final mime = picked.mimeType ?? lookupMimeType(picked.path) ?? 'image/jpeg';
  final video = mime.startsWith('video/');
  try {
    final bytes = await picked.readAsBytes();
    if (!context.mounted) return;
    if (bytes.length > 64 * 1024 * 1024) {
      return showMessage(context, t('সর্বোচ্চ ৬৪ MB', 'Up to 64 MB'), error: true);
    }
    final extra = <String, dynamic>{};
    var output = bytes;
    var outputMime = mime;
    var outputName = picked.name;
    if (video) {
      showMessage(context, t('পোস্ট হচ্ছে…', 'Posting…'));
      final c = VideoPlayerController.file(File(picked.path));
      try {
        await c.initialize();
        extra.addAll({'width': c.value.size.width.round(), 'height': c.value.size.height.round(), 'durationMs': c.value.duration.inMilliseconds});
      } finally {
        await c.dispose();
      }
    } else {
      final info = await Media.describeImage(bytes);
      if (!context.mounted) return;
      final photo = MemoryImage(bytes);
      await precacheImage(photo, context);
      if (!context.mounted) return;
      final edited = await Navigator.of(context).push<Uint8List>(MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => StatusPhotoEditor(photo: photo, pixelSize: Size(info.width.toDouble(), info.height.toDouble())),
      ));
      if (edited == null || !context.mounted) return;
      showMessage(context, t('পোস্ট হচ্ছে…', 'Posting…'));
      output = edited;
      if (!identical(edited, bytes)) {
        outputMime = 'image/png';
        outputName = '${picked.name.replaceFirst(RegExp(r'\.[^.]+$'), '')}.png';
      }
      final preview = identical(edited, bytes) ? info : await Media.describeImage(edited);
      extra.addAll({'width': preview.width, 'height': preview.height, 'thumb': preview.thumb});
    }
    final count = await statuses.postMedia(output, video: video, name: outputName, mime: outputMime, extra: extra);
    if (context.mounted) _posted(context, count);
  } catch (err) {
    if (context.mounted) showMessage(context, '$err', error: true);
  }
}

void _posted(BuildContext context, int count) {
  final t = context.read<Prefs>().t;
  showMessage(context, count == 0
      ? t('স্ট্যাটাস শুধু আপনি দেখতে পাবেন। প্রাইভেসি সেটিংস দেখুন।', 'Only you can see this status. Check your privacy settings.')
      : t('$count জনের সাথে শেয়ার হয়েছে', 'Shared with $count people'));
}

/// A tall preview card for a status that has not been seen yet.
class _StoryCard extends StatelessWidget {
  const _StoryCard({required this.group, required this.name, required this.avatarUrl, required this.onTap, this.onLongPress});
  final StatusGroup group;
  final String name;
  final String? avatarUrl;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final item = group.items.firstWhere((i) => !i.viewed, orElse: () => group.items.last);
    final body = item.body ?? const {};
    final attachment = body['attachment'] as Map<String, dynamic>?;
    final thumb = Media.thumbBytes(attachment?['thumb'] as String?);
    final bgHex = (body['background'] as String? ?? '#d97706').replaceFirst('#', '');
    final bg = Color(int.tryParse('ff$bgHex', radix: 16) ?? 0xFFD97706);
    final text = body['text'] as String? ?? '';
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Stack(fit: StackFit.expand, children: [
            if (thumb != null) Image.memory(thumb, fit: BoxFit.cover, gaplessPlayback: true),
            if (thumb == null && text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 44, 10, 34),
                child: Center(child: Text(text, maxLines: 4, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w800))),
              ),
            const DecoratedBox(
              decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.center, end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0xCD000000)])),
            ),
            Positioned(
              top: 8,
              left: 8,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Palette.fill[1], width: 2)),
                child: Avatar(name: name, url: avatarUrl, size: 30),
              ),
            ),
            Positioned(
              left: 9,
              right: 9,
              bottom: 9,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                Text(listTime(group.items.last.time, context.watch<Prefs>()), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => SectionLabel(label);
}

/// The segmented ring around a status avatar.
class _Ring extends StatelessWidget {
  const _Ring({required this.segments, required this.seen, required this.child});
  final int segments;
  final bool seen;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return CustomPaint(
      painter: _RingPainter(segments, seen ? p.surface3 : p.brand, seen ? null : p.accent),
      child: Padding(padding: const EdgeInsets.all(4), child: child),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.segments, this.color, this.color2);
  final int segments;
  final Color color;
  final Color? color2;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    if (color2 != null) {
      paint.shader = SweepGradient(colors: [color, color2!, color]).createShader(rect);
    } else {
      paint.color = color;
    }
    final gap = segments > 1 ? 0.12 : 0.0;
    final sweep = (2 * 3.14159265) / segments;
    for (var i = 0; i < segments; i++) {
      canvas.drawArc(rect.deflate(1.3), -3.14159265 / 2 + i * sweep + gap / 2, sweep - gap, false, paint);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.segments != segments || old.color != color;
}

class _TextComposer extends StatefulWidget {
  const _TextComposer();
  @override
  State<_TextComposer> createState() => _TextComposerState();
}

class _TextComposerState extends State<_TextComposer> {
  final text = TextEditingController();
  int background = 0;
  bool posting = false;

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.read<Prefs>().t;
    return Scaffold(
      backgroundColor: Color(statusBackgrounds[background]),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        actions: [IconButton(icon: const Icon(LucideIcons.palette), onPressed: () => setState(() => background = (background + 1) % statusBackgrounds.length))],
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: Colors.white,
        foregroundColor: Color(statusBackgrounds[background]),
        onPressed: posting || text.text.trim().isEmpty
            ? null
            : () async {
                final navigator = Navigator.of(context);
                setState(() => posting = true);
                try {
                  final count = await context.read<Statuses>().postText(text.text.trim(), statusBackgrounds[background]);
                  if (context.mounted) {
                    _posted(context, count);
                    navigator.pop();
                  }
                } catch (err) {
                  if (context.mounted) showMessage(context, '$err', error: true);
                  setState(() => posting = false);
                }
              },
        child: posting ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Icon(LucideIcons.sendHorizontal),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: TextField(
            controller: text,
            autofocus: true,
            maxLines: null,
            maxLength: 700,
            textAlign: TextAlign.center,
            onChanged: (_) => setState(() {}),
            cursorColor: Colors.white,
            style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w700, height: 1.3),
            decoration: InputDecoration(
              hintText: t('কিছু লিখুন', 'Type a status'),
              hintStyle: const TextStyle(color: Colors.white54),
              filled: false,
              counterText: '',
              border: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-screen status player: tap right for next, left for previous, hold to pause.
class StatusViewer extends StatefulWidget {
  const StatusViewer({super.key, required this.items});
  final List<StatusItem> items;
  @override
  State<StatusViewer> createState() => _StatusViewerState();
}

class _StatusViewerState extends State<StatusViewer> with SingleTickerProviderStateMixin {
  late final AnimationController progress = AnimationController(vsync: this, duration: const Duration(seconds: 5))
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) next();
    });
  int index = 0;
  File? file;
  VideoPlayerController? video;
  bool loading = false;
  List<Json>? seen;
  String? burst;
  int _burstTick = 0;

  StatusItem get item => widget.items[index];

  Future<void> _loadSeen() async {
    final shown = item;
    if (shown.ownerId != context.read<Chat>().me) return;
    final list = await context.read<Statuses>().viewers(shown).catchError((_) => <Json>[]);
    if (mounted && identical(shown, item)) setState(() => seen = list);
  }

  void _react(String emoji) {
    HapticFeedback.lightImpact();
    context.read<Statuses>().react(item, emoji);
    final tick = ++_burstTick;
    setState(() => burst = emoji);
    Future<void>.delayed(const Duration(milliseconds: 1100), () {
      if (mounted && tick == _burstTick) setState(() => burst = null);
    });
  }

  @override
  void initState() {
    super.initState();
    show();
  }

  @override
  void dispose() {
    progress.dispose();
    video?.dispose();
    super.dispose();
  }

  Future<void> show() async {
    progress.stop();
    progress.value = 0;
    video?.dispose();
    video = null;
    file = null;
    seen = null;
    context.read<Statuses>().markViewed(item);
    unawaited(_loadSeen());
    final attachment = item.body?['attachment'] as Map<String, dynamic>?;
    if (attachment == null) {
      progress.duration = const Duration(seconds: 5);
      progress.forward();
      setState(() {});
      return;
    }
    setState(() => loading = true);
    final shown = index;
    try {
      final f = await Media.open(attachment);
      if (!mounted || shown != index) return;
      if (item.kind == 'video') {
        final c = VideoPlayerController.file(f);
        await c.initialize();
        if (!mounted || shown != index) {
          await c.dispose();
          return;
        }
        video = c;
        progress.duration = c.value.duration.inMilliseconds > 0 ? c.value.duration : const Duration(seconds: 5);
        c.play();
      } else {
        file = f;
        progress.duration = const Duration(seconds: 5);
      }
      progress.forward();
    } catch (_) {
      progress.forward();
    }
    if (mounted) setState(() => loading = false);
  }

  void next() {
    if (index < widget.items.length - 1) {
      setState(() => index++);
      show();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void previous() {
    if (index > 0) {
      setState(() => index--);
      show();
    } else {
      progress.value = 0;
      progress.forward();
    }
  }

  void pause(bool paused) {
    if (paused) {
      progress.stop();
      video?.pause();
    } else {
      progress.forward();
      video?.play();
    }
  }

  Future<void> showViewers() async {
    pause(true);
    final current = item;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => _ViewersSheet(item: current, initial: seen),
    );
    if (mounted) pause(false);
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.read<Prefs>();
    final mine = item.ownerId == chat.me;
    final body = item.body ?? {};
    final text = body['text'] as String? ?? '';
    final bgHex = (body['background'] as String? ?? '#5b5bf7').replaceFirst('#', '');
    final bg = Color(int.tryParse('FF$bgHex', radix: 16) ?? 0xFFD97706);
    final attachment = body['attachment'] as Map<String, dynamic>?;
    final thumb = Media.thumbBytes(attachment?['thumb'] as String?);

    return Scaffold(
      backgroundColor: attachment == null ? bg : Colors.black,
      body: GestureDetector(
        onTapUp: (d) => d.localPosition.dx < MediaQuery.sizeOf(context).width / 3 ? previous() : next(),
        onLongPressStart: (_) => pause(true),
        onLongPressEnd: (_) => pause(false),
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 300) Navigator.of(context).maybePop();
          if ((d.primaryVelocity ?? 0) < -300 && mine) showViewers();
        },
        child: Stack(fit: StackFit.expand, children: [
          if (attachment == null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w700, height: 1.3)),
              ),
            )
          else ...[
            if (thumb != null && file == null && video == null) Image.memory(thumb, fit: BoxFit.contain, filterQuality: FilterQuality.low),
            if (file != null) Image.file(file!, fit: BoxFit.contain),
            if (video != null) Center(child: AspectRatio(aspectRatio: video!.value.aspectRatio, child: VideoPlayer(video!))),
            if (loading) const Center(child: CircularProgressIndicator(color: Colors.white)),
            if (text.isNotEmpty)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: EdgeInsets.fromLTRB(24, 40, 24, 90 + MediaQuery.paddingOf(context).bottom),
                  decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black87])),
                  child: Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
                ),
              ),
          ],
          if (burst != null)
            IgnorePointer(
              child: Center(
                child: Text(burst!, key: ValueKey(_burstTick), style: const TextStyle(fontSize: 96))
                    .animate()
                    .scale(begin: const Offset(0.3, 0.3), end: const Offset(1.15, 1.15), duration: 380.ms, curve: Curves.easeOutBack)
                    .then()
                    .fadeOut(delay: 350.ms, duration: 320.ms)
                    .moveY(end: -60, duration: 320.ms),
              ),
            ),
          SafeArea(
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                child: Row(children: [
                  for (var i = 0; i < widget.items.length; i++)
                    Expanded(
                      child: Container(
                        height: 3,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(color: Colors.white30, borderRadius: BorderRadius.circular(9)),
                        child: i < index
                            ? Container(decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(9)))
                            : i == index
                                ? AnimatedBuilder(
                                    animation: progress,
                                    builder: (_, _) => FractionallySizedBox(
                                      alignment: Alignment.centerLeft,
                                      widthFactor: progress.value,
                                      child: Container(decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(9))),
                                    ),
                                  )
                                : null,
                      ),
                    ),
                ]),
              ),
              ListTile(
                leading: Avatar(name: chat.nameOf(item.ownerId), url: chat.profiles[item.ownerId]?.avatarUrl, size: 40),
                title: Text(chat.nameOf(item.ownerId, you: prefs.t('আপনি', 'You')), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                subtitle: Text(listTime(item.time, prefs), style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (mine)
                    IconButton(
                      icon: const Icon(LucideIcons.trash2, color: Colors.white),
                      onPressed: () async {
                        final navigator = Navigator.of(context);
                        await context.read<Statuses>().delete(item.id);
                        navigator.maybePop();
                      },
                    ),
                  IconButton(icon: const Icon(LucideIcons.x, color: Colors.white), onPressed: () => Navigator.of(context).maybePop()),
                ]),
              ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: mine
                    ? _SeenButton(item: item, seen: seen, onTap: showViewers)
                    : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        for (final e in ['❤️', '😂', '😮', '😢', '👏', '🔥'])
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: Material(
                              color: item.myReaction == e ? Colors.white.withValues(alpha: 0.28) : Colors.black.withValues(alpha: 0.22),
                              shape: const CircleBorder(),
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: () => _react(e),
                                child: SizedBox(
                                  width: 48,
                                  height: 48,
                                  child: Center(child: Text(e, style: TextStyle(fontSize: item.myReaction == e ? 27 : 24))),
                                ),
                              ),
                            ),
                          ),
                      ]),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}


/// Eye and heart counts, as on WhatsApp's "My status".
class _Counts extends StatelessWidget {
  const _Counts({required this.views, required this.reactions, required this.color});
  final int views, reactions;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final prefs = context.read<Prefs>();
    final style = TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 13.5);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(LucideIcons.eye, size: 16, color: color),
      const SizedBox(width: 4),
      Text(digits('$views', prefs), style: style),
      if (reactions > 0) ...[
        const SizedBox(width: 10),
        const Icon(LucideIcons.heart, size: 15, color: Color(0xFFFF5A79)),
        const SizedBox(width: 4),
        Text(digits('$reactions', prefs), style: style),
      ],
    ]);
  }
}

/// At the bottom of my own update: who saw it, at a glance. Tap or swipe up for the list.
class _SeenButton extends StatelessWidget {
  const _SeenButton({required this.item, required this.seen, required this.onTap});
  final StatusItem item;
  final List<Json>? seen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final faces = (seen ?? const <Json>[]).take(3).toList();
    return Column(mainAxisSize: MainAxisSize.min, children: [
      const Icon(LucideIcons.chevronUp, color: Colors.white70, size: 20),
      const SizedBox(height: 4),
      Material(
        color: Colors.black.withValues(alpha: 0.35),
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 16, 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (faces.isNotEmpty) ...[
                SizedBox(
                  width: 26.0 + (faces.length - 1) * 16,
                  height: 26,
                  child: Stack(children: [
                    for (var i = 0; i < faces.length; i++)
                      Positioned(
                        left: i * 16.0,
                        child: Container(
                          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.black54, width: 1.5)),
                          child: Avatar(name: chat.nameOf(faces[i]['userId'] as String), url: chat.profiles[faces[i]['userId']]?.avatarUrl, size: 23),
                        ),
                      ),
                  ]),
                ),
                const SizedBox(width: 10),
              ],
              _Counts(views: item.viewCount, reactions: item.reactionCount, color: Colors.white),
            ]),
          ),
        ),
      ),
    ]);
  }
}

/// "Viewed by" list: newest first, each person's reaction on their photo.
class _ViewersSheet extends StatefulWidget {
  const _ViewersSheet({required this.item, required this.initial});
  final StatusItem item;
  final List<Json>? initial;
  @override
  State<_ViewersSheet> createState() => _ViewersSheetState();
}

class _ViewersSheetState extends State<_ViewersSheet> {
  late List<Json>? viewers = widget.initial;

  @override
  void initState() {
    super.initState();
    context.read<Statuses>().viewers(widget.item).then((list) {
      if (mounted) setState(() => viewers = list);
    }).catchError((Object _) {
      if (mounted) setState(() => viewers ??= const []);
    });
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final list = viewers;
    final reacted = list?.where((v) => v['reaction'] != null).toList() ?? const <Json>[];
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.72),
      child: SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Row(children: [
              Expanded(
                child: Text(
                  '${t('দেখেছেন', 'Viewed by')} ${digits('${list?.length ?? widget.item.viewCount}', prefs)}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (reacted.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: p.surface2, borderRadius: BorderRadius.circular(99)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(reacted.map((v) => v['reaction'] as String).toSet().take(3).join(), style: const TextStyle(fontSize: 15)),
                    const SizedBox(width: 6),
                    Text(digits('${reacted.length}', prefs), style: TextStyle(fontWeight: FontWeight.w800, color: p.muted)),
                  ]),
                ),
            ]),
          ),
          Divider(color: p.border),
          if (list == null)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
          else if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Column(children: [
                EmptyState(kind: EmptyKind.people, compact: true, title: t('এখনো কেউ দেখেনি', 'No views yet')),
              ]),
            )
          else
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 6),
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final v = list[i];
                  final id = v['userId'] as String;
                  final reaction = v['reaction'] as String?;
                  final when = DateTime.parse(v['viewedAt'] as String).toLocal();
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
                    leading: SizedBox(
                      width: 48,
                      height: 48,
                      child: Stack(clipBehavior: Clip.none, children: [
                        Avatar(name: chat.nameOf(id), url: chat.profiles[id]?.avatarUrl, size: 46),
                        if (reaction != null)
                          Positioned(
                            right: -4,
                            bottom: -4,
                            child: Container(
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(color: p.surface, shape: BoxShape.circle),
                              child: Text(reaction, style: const TextStyle(fontSize: 16)),
                            ),
                          ),
                      ]),
                    ),
                    title: Text(chat.nameOf(id), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${listTime(when, prefs)} · ${clock(when, prefs)}', style: TextStyle(color: p.subtle, fontWeight: FontWeight.w600)),
                  );
                },
              ),
            ),
        ]),
      ),
    );
  }
}
