import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../call/calls.dart';
import '../chat/chat.dart';
import '../chat/emoji.dart';
import '../chat/link_preview.dart';
import '../chat/mentions.dart';
import '../chat/media.dart';
import '../chat/models.dart';
import '../core/config.dart';
import '../core/prefs.dart';
import '../ui/format.dart';
import '../ui/theme.dart';
import '../ui/chat_theme.dart';
import '../ui/widgets.dart';
import 'attachments.dart';
import 'chats.dart';
import 'member_profile.dart';
import 'social_video_screen.dart';

class MessageBubble extends StatefulWidget {
  const MessageBubble({super.key, required this.message, required this.conversation, required this.firstOfRun, required this.lastOfRun, required this.onReply, required this.onLongPress, this.onForward, this.onOpenReply});
  final ChatMessage message;
  final Conversation conversation;
  final bool firstOfRun;
  final bool lastOfRun;
  final VoidCallback onReply;
  final VoidCallback onLongPress;
  final VoidCallback? onForward;
  final ValueChanged<String>? onOpenReply;
  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble> {
  double drag = 0;
  StreamSubscription<String>? cacheWatch;
  bool forwardReady = false;
  int cacheCheck = 0;

  @override
  void initState() {
    super.initState();
    _watchAttachments();
  }

  @override
  void didUpdateWidget(MessageBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.id != widget.message.id || oldWidget.message.body?['attachments'] != widget.message.body?['attachments'] ||
        (oldWidget.onForward == null) != (widget.onForward == null)) {
      _watchAttachments();
    }
  }

  void _watchAttachments() {
    unawaited(cacheWatch?.cancel());
    cacheWatch = null;
    forwardReady = false;
    cacheCheck++;
    if (widget.onForward == null || widget.message.attachments.isEmpty) return;
    final attachments = widget.message.attachments;
    final ids = attachments.map((item) => item['mediaId']).toSet();
    cacheWatch = Media.cacheChanges.where(ids.contains).listen((_) => unawaited(_checkAttachments(attachments)));
    unawaited(_checkAttachments(attachments));
  }

  Future<void> _checkAttachments(List<Json> attachments) async {
    final run = ++cacheCheck;
    final available = (await Future.wait(attachments.map(Media.hasCached))).every((cached) => cached);
    if (mounted && run == cacheCheck && available != forwardReady) {
      setState(() => forwardReady = available);
    }
  }

  @override
  void dispose() {
    unawaited(cacheWatch?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.read<Prefs>();
    final p = context.palette;
    final colors = ChatThemeScope.of(context);
    final m = widget.message;
    final t = prefs.t;
    final mine = m.senderId == chat.me;
    final callEntry = !m.deleted && m.kind == 'call';
    final media = m.kind == 'image' || m.kind == 'video';
    final voiceWithMeta = m.kind == 'voice' && !m.deleted && m.unreadable == null && m.attachments.length == 1;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final gold = mine;
    final fg = gold ? colors.ink : p.text;
    final text = m.text ?? '';
    final emojiCount = m.kind == 'text' && !m.deleted && m.unreadable == null && m.attachments.isEmpty ? emojiOnlyCount(text) : 0;
    final pollWithMeta = !m.deleted && m.unreadable == null && m.poll != null && text.isEmpty;
    final fill = emojiCount > 0 ? Colors.transparent : pollWithMeta ? PollView.surface(context, mine) : mine ? colors.bubble : colors.incoming;
    final link = m.kind == 'text' && !m.deleted && m.unreadable == null
        ? LinkPreview.fromBody(m.body?['linkPreview'], text) : null;
    final compactCard = link != null || (!m.deleted && m.kind == 'document' && m.attachments.isNotEmpty);
    final reactionTotal = m.reactions.fold<int>(0, (total, reaction) => total + reaction.userIds.length);
    // With no caption the time sits on the picture itself; with a caption it follows the text, as in WhatsApp.
    final overlayTime = media && !m.deleted && m.unreadable == null && m.attachments.isNotEmpty && (m.text ?? '').isEmpty;
    // A photo or video on its own sits in the chat without a bubble around it, as in WhatsApp;
    // in a group the sender's name sits just above it.
    final named = widget.conversation.isGroup && !mine && widget.firstOfRun;
    final bare = overlayTime &&
        (m.text ?? '').isEmpty &&
        m.replyToId == null &&
        m.forwardedCount == 0 &&
        m.poll == null;
    final mediaTail = bare && widget.firstOfRun && !named;
    final meta = overlayTime ? Colors.white : (pollWithMeta || emojiCount > 0 ? p.muted : gold ? colors.meta : p.muted);
    const radius = BorderRadius.all(Radius.circular(18));

    final time = Wrap(spacing: 3, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.end, children: [
      if (m.starred) Icon(LucideIcons.star, size: 11, color: meta),
      if (m.editedAt != null && !m.deleted) Text('${t('সম্পাদিত', 'edited')} · ', style: TextStyle(fontSize: 11, color: meta, fontWeight: FontWeight.w400)),
      Text(clock(m.time, prefs), style: TextStyle(fontSize: 11, color: meta, fontWeight: overlayTime ? FontWeight.w500 : FontWeight.w400, shadows: overlayTime ? const [Shadow(color: Color(0x99000000), blurRadius: 4)] : null)),
      if (mine) Ticks(message: m, receipts: chat.receipts[m.conversationId], size: 15, onBubble: overlayTime, color: meta,
        background: fill),
    ]);

    Widget content;
    if (m.deleted) {
      content = Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(LucideIcons.ban, size: 15, color: meta),
        const SizedBox(width: 6),
        Flexible(child: Text(t('বার্তাটি মুছে ফেলা হয়েছে', 'This message was deleted'), style: TextStyle(color: meta, fontStyle: FontStyle.italic))),
      ]);
    } else if (m.unreadable != null) {
      content = Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(LucideIcons.lock, size: 15, color: meta),
        const SizedBox(width: 6),
        Flexible(child: Text(
          t('বার্তাটি খোলা যায়নি', 'Message unavailable'),
          style: TextStyle(color: meta, fontStyle: FontStyle.italic),
        )),
      ]);
    } else {
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (overlayTime)
          Stack(children: [
            if (m.attachments.length > 1) PhotoAlbum(message: m, attachments: m.attachments, radius: bare ? 0 : 13)
            else AttachmentView(message: m, attachment: m.attachments.single, mine: mine, radius: bare ? 0 : null),
            Positioned(right: 10 + (mediaTail && mine ? _mediaTailWidth : 0), bottom: 6, left: 10, child: IgnorePointer(child: Align(
              alignment: Alignment.centerRight,
              child: time,
            ))),
          ])
        else if (media && m.attachments.length > 1)
          PhotoAlbum(message: m, attachments: m.attachments)
        else
          for (final (index, a) in m.attachments.indexed)
            Padding(padding: EdgeInsets.only(bottom: text.isNotEmpty || index < m.attachments.length - 1 ? 6 : 0),
              child: AttachmentView(message: m, attachment: a, mine: gold, voiceMeta: voiceWithMeta ? time : null)),
        if (m.poll != null) PollView(message: m, mine: mine, meta: pollWithMeta ? time : null),
        if (link != null)
          _LinkPreviewCard(preview: link, foreground: fg, secondary: meta,
            background: Color.alphaBlend(fg.withValues(alpha: .05), fill)),
        if (text.isNotEmpty && (link == null || text.trim() != previewUrl(text))) Padding(
          padding: EdgeInsets.fromLTRB(media || compactCard ? 6 : 0, overlayTime || compactCard ? 5 : 0, media || compactCard ? 6 : 0, 0),
          child: _LinkText(text: text, color: fg, background: fill, emojiCount: emojiCount,
            groupId: widget.conversation.isGroup ? m.conversationId : null,
            savedMentions: m.body?['mentions']),
        ),
      ]);
    }

    final replyMediaId = m.body?['replyMediaId'];
    final reply = m.replyToId != null && !m.deleted ? _ReplyQuote(conversationId: m.conversationId,
      messageId: m.replyToId!, mediaId: replyMediaId is String ? replyMediaId : null, mine: gold && !pollWithMeta,
      onTap: widget.onOpenReply == null ? null : () => widget.onOpenReply!(m.replyToId!)) : null;
    final progress = chat.uploads[m.id];
    final textReply = reply != null && m.kind == 'text' && link == null &&
        m.attachments.isEmpty && m.poll == null && emojiCount == 0;
    final inset = textReply ? 9.0 : 0.0;

    // Only text replies need shrink-wrapping. Rich cards manage their own constraints.
    Widget sizeReply(Widget child) => textReply ? IntrinsicWidth(child: child) : child;

    final shape = widget.firstOfRun && emojiCount == 0
        ? _LeadingMessageBorder(mine: mine, borderRadius: radius)
        : const RoundedRectangleBorder(borderRadius: radius);
    Widget senderName() => InkWell(
      borderRadius: BorderRadius.circular(5),
      onTap: () => showMemberProfile(context, m.senderId),
      child: Text(chat.nameOf(m.senderId), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: p.brand)),
    );
    final bubble = callEntry ? _CallHistoryCard(message: m, mine: mine, shape: shape) : bare ? ConstrainedBox(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
      child: Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (named) Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 4), child: senderName()),
        mediaTail ? ClipPath(clipper: _MediaOutline(mine: mine, radius: radius), child: content)
            : ClipRRect(borderRadius: radius, child: content),
        if (progress != null) Padding(padding: const EdgeInsets.only(top: 5), child: SizedBox(width: 120, child: LinearProgressIndicator(value: progress, minHeight: 3, borderRadius: BorderRadius.circular(9), color: p.brand, backgroundColor: p.text.withValues(alpha: 0.16)))),
      ]),
    ) : Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
      padding: emojiCount > 0 ? const EdgeInsets.symmetric(horizontal: 7, vertical: 4)
          : textReply ? EdgeInsets.fromLTRB(4, named ? 8 : 4, 4, 7)
          : compactCard ? const EdgeInsets.all(3) : (pollWithMeta || (media && text.isEmpty) ? const EdgeInsets.all(4) : EdgeInsets.fromLTRB(media ? 4 : 13, media ? 4 : 8, media ? 4 : 13, 7)),
      decoration: ShapeDecoration(
        color: fill,
        shape: shape,
        shadows: [if (emojiCount == 0) BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.13 : 0.06), blurRadius: 1.5, offset: const Offset(0, 1))],
      ),
      child: sizeReply(Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
        Align(widthFactor: 1, alignment: Alignment.centerLeft, child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (named)
          Padding(padding: EdgeInsets.fromLTRB(media || compactCard ? 6 : inset, media || compactCard ? 4 : 0, inset, 3), child: senderName()),
        if (m.forwardedCount > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(mainAxisSize: MainAxisSize.min, children: [ForwardMessageIcon(size: 13, color: meta), const SizedBox(width: 4), Text(t('ফরওয়ার্ড করা', 'Forwarded'), style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: meta))]),
          ),
        ?reply,
        if (textReply) Padding(padding: EdgeInsets.symmetric(horizontal: inset), child: content) else content,
        if (progress != null && m.kind != 'document') Padding(padding: const EdgeInsets.only(top: 6), child: LinearProgressIndicator(value: progress, minHeight: 3, borderRadius: BorderRadius.circular(9), color: gold ? colors.ink : p.brand, backgroundColor: (gold ? colors.ink : p.text).withValues(alpha: 0.16))),
        ])),
        if (!overlayTime && !voiceWithMeta && !pollWithMeta) Padding(padding: media || compactCard ? const EdgeInsets.fromLTRB(6, 4, 6, 3) : EdgeInsets.only(top: 2, right: inset), child: time),
      ])),
    );

    final forward = forwardReady && widget.onForward != null ? Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: IconButton(
        tooltip: t('ফরওয়ার্ড', 'Forward'),
        onPressed: widget.onForward,
        style: IconButton.styleFrom(backgroundColor: p.surface.withValues(alpha: .8), minimumSize: const Size.square(36)),
        icon: ForwardMessageIcon(size: 19, color: p.text),
      ),
    ) : null;
    return GestureDetector(
      onLongPress: widget.onLongPress,
      onHorizontalDragUpdate: m.deleted || m.local != null || callEntry ? null : (d) => setState(() => drag = (drag + d.delta.dx).clamp(0, 80)),
      onHorizontalDragEnd: (_) {
        if (drag > 56) widget.onReply();
        setState(() => drag = 0);
      },
      child: Padding(
        padding: EdgeInsets.only(top: widget.firstOfRun ? 6 : 1.5, left: mine ? 0 : 5, right: mine ? 5 : 0),
        child: Stack(clipBehavior: Clip.none, children: [
          if (drag > 0)
            Positioned(left: 4, top: 0, bottom: 0, child: Opacity(opacity: (drag / 56).clamp(0, 1), child: Icon(LucideIcons.reply, color: p.brand))),
          AnimatedContainer(
            duration: Duration(milliseconds: drag == 0 ? 200 : 0),
            transform: Matrix4.translationValues(drag, 0, 0),
            child: Align(
              alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
              child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (!mine && widget.conversation.isGroup) ...[
                  if (widget.firstOfRun)
                    Avatar(name: chat.nameOf(m.senderId), url: chat.profiles[m.senderId]?.avatarUrl, size: 26)
                  else
                    const SizedBox(width: 26),
                  const SizedBox(width: 10),
                ],
                Flexible(child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                  children: [
                  Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
                    if (mine && forward != null) forward,
                    Flexible(child: bubble),
                    if (!mine && forward != null) forward,
                  ]),
                  if (reactionTotal > 0)
                    Transform.translate(
                      offset: const Offset(0, -5),
                      child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: Semantics(
                      label: t('রিঅ্যাকশন দেখুন', 'See reactions'),
                      value: digits('$reactionTotal', prefs),
                      container: true,
                      button: true,
                      excludeSemantics: true,
                      onTap: () => _showReactors(context, m),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => _showReactors(context, m),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 36, minWidth: 44),
                          child: Align(
                            alignment: Alignment.topCenter,
                            widthFactor: 1,
                            heightFactor: 1,
                            child: DecoratedBox(
                              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(20), border: Border.all(color: p.border)),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                child: Text(
                                  '${m.reactions.map((r) => r.emoji).take(3).join(' ')}${reactionTotal > 1 ? ' ${digits('$reactionTotal', prefs)}' : ''}',
                                  style: TextStyle(fontSize: 13, color: p.muted, fontWeight: FontWeight.w500),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    ),
                    ),
                ])),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

class _LinkPreviewCard extends StatefulWidget {
  const _LinkPreviewCard({required this.preview, required this.foreground, required this.secondary, required this.background});
  final LinkPreview preview;
  final Color foreground, secondary, background;

  @override
  State<_LinkPreviewCard> createState() => _LinkPreviewCardState();
}

class _LinkPreviewCardState extends State<_LinkPreviewCard> {
  ImageProvider? thumbnail;

  void _updateImage() {
    final bytes = widget.preview.imageBytes;
    thumbnail = bytes == null ? null : MemoryImage(bytes);
  }

  @override
  void initState() {
    super.initState();
    _updateImage();
  }

  @override
  void didUpdateWidget(covariant _LinkPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.preview.inlineImage != oldWidget.preview.inlineImage) _updateImage();
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.preview;
    final image = thumbnail;
    final domain = link.url.host.replaceFirst(RegExp(r'^www\.'), '');
    return SizedBox(width: 340, child: Material(
        color: widget.background,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            if (link.socialVideo == null) {
              unawaited(_openChatLink(context, link.url.toString()));
            } else {
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SocialVideoScreen(preview: link)));
            }
          },
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            if (image != null || link.socialVideo != null)
              AspectRatio(aspectRatio: image == null ? 2.7 : 1.91, child: Stack(fit: StackFit.expand, children: [
                const DecoratedBox(decoration: BoxDecoration(gradient: RadialGradient(
                  colors: [Color(0xff413327), Color(0xff191c24)], radius: 0.82))),
                if (image != null) Image(image: image, fit: BoxFit.cover, excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => const Center(child: Icon(LucideIcons.link2, color: Colors.white60))),
                if (link.video) Center(child: DecoratedBox(
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xb8000000)),
                  child: Padding(padding: const EdgeInsets.all(8), child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 26,
                    semanticLabel: context.read<Prefs>().t('ভিডিও চালান', 'Play video'))),
                )),
              ])),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(link.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: widget.foreground, fontSize: 14, fontWeight: FontWeight.w600, height: 1.25, letterSpacing: 0)),
                if (link.description.isNotEmpty) Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(link.description, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: widget.secondary, fontSize: 12, height: 1.25, letterSpacing: 0)),
                ),
                const SizedBox(height: 4),
                Row(children: [
                  Icon(link.socialVideo == null ? LucideIcons.link2 : LucideIcons.play, size: 13, color: widget.foreground),
                  const SizedBox(width: 4),
                  Expanded(child: Text(link.socialVideo?.provider ?? domain, textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: widget.foreground, fontSize: 11.5, height: 1.2))),
                ]),
              ]),
            ),
          ]),
        ),
    ));
  }
}

final _meetLink = RegExp(r'^/meet/([a-z]{3}-[a-z]{4}-[a-z]{3})/?$');

Future<void> _openChatLink(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasAuthority || (uri.scheme != 'http' && uri.scheme != 'https')) return;
  final code = uri.origin == Uri.parse(Config.origin).origin ? _meetLink.firstMatch(uri.path)?.group(1) : null;
  final t = context.read<Prefs>().t;
  final choice = code == null ? 'web' : await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(title: Text(t('টকি মিট', 'Talkie Meet')), subtitle: Text(code)),
      ListTile(leading: const Icon(LucideIcons.smartphone), title: Text(t('অ্যাপে খুলুন', 'Open in app')), onTap: () => Navigator.pop(sheet, 'app')),
      ListTile(leading: const Icon(LucideIcons.globe), title: Text(t('ওয়েবসাইটে খুলুন', 'Open in website')), onTap: () => Navigator.pop(sheet, 'web')),
    ])),
  );
  if (choice == null || !context.mounted) return;
  final destination = choice == 'app'
      ? Uri(scheme: 'talkie', host: 'meet', path: '/$code')
      : code == null ? uri : uri.replace(queryParameters: {...uri.queryParameters, 'open': 'web'});
  try {
    if (await launchUrl(destination, mode: LaunchMode.externalApplication)) return;
  } catch (_) {}
  if (context.mounted) showMessage(context, t('লিংকটি খোলা যায়নি', 'Couldn’t open this link'), error: true);
}

const double _mediaTailWidth = 6;

/// The image paints across the whole width, including the space reserved for the corner.
class _MediaOutline extends CustomClipper<Path> {
  const _MediaOutline({required this.mine, required this.radius});
  final bool mine;
  final BorderRadius radius;

  @override
  Path getClip(Size size) => _LeadingMessageBorder(mine: mine, borderRadius: radius).getOuterPath(
    Rect.fromLTRB(mine ? 0 : _mediaTailWidth, 0, size.width - (mine ? _mediaTailWidth : 0), size.height),
  );

  @override
  bool shouldReclip(_MediaOutline oldClipper) => mine != oldClipper.mine || radius != oldClipper.radius;
}

class _LeadingMessageBorder extends RoundedRectangleBorder {
  _LeadingMessageBorder({required this.mine, required BorderRadius borderRadius})
    : super(borderRadius: borderRadius.copyWith(
        topRight: mine ? Radius.zero : null,
        topLeft: mine ? null : Radius.zero,
      ));

  final bool mine;

  @override
  bool get preferPaintInterior => false;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final edge = mine ? rect.right : rect.left;
    final sign = mine ? 1 : -1;
    final top = rect.top;
    final tip = Path()
      ..moveTo(edge - sign * 2, top)
      ..lineTo(edge + sign * 5, top)
      ..quadraticBezierTo(edge + sign * 6, top, edge + sign * 5, top + 1.5)
      ..quadraticBezierTo(edge + sign * 2, top + 5, edge, top + 9)
      ..lineTo(edge - sign * 2, top + 9)
      ..close();
    return Path.combine(PathOperation.union, super.getOuterPath(rect), tip);
  }
}

/// A call in the chat, laid out like a message (same side, same avatar column). Tap to call back.
class _CallHistoryCard extends StatelessWidget {
  const _CallHistoryCard({required this.message, required this.mine, required this.shape});

  final ChatMessage message;
  final bool mine;
  final ShapeBorder shape;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final colors = ChatThemeScope.of(context);
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final call = message.systemEvent?['call'] as Json?;
    final video = call?['media'] == 'video';
    final outcome = call?['outcome'];
    final missed = const {'missed', 'busy', 'cancelled', 'declined'}.contains(outcome);
    final seconds = (call?['durationSeconds'] as num?)?.toInt() ?? 0;
    final length = digits(seconds >= 3600
        ? '${seconds ~/ 3600}:${(seconds % 3600 ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}'
        : '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}', prefs);
    final title = missed
        ? (mine
            ? (video ? t('ভিডিও কল · ধরা হয়নি', 'Video call · No answer') : t('ভয়েস কল · ধরা হয়নি', 'Voice call · No answer'))
            : (video ? t('মিসড ভিডিও কল', 'Missed video call') : t('মিসড ভয়েস কল', 'Missed voice call')))
        : (video ? t('ভিডিও কল', 'Video call') : t('ভয়েস কল', 'Voice call'));
    final fg = mine ? colors.ink : p.text;
    final meta = mine ? colors.meta : p.muted;
    final accent = missed ? p.danger : (mine ? colors.ink : p.brand);
    final calls = context.read<Calls?>();
    final fill = mine ? colors.bubble : colors.incoming;
    final tint = mine ? Colors.black : p.text;
    const innerShape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(13)));
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: fill,
        shape: shape,
        shadows: [BoxShadow(color: Colors.black.withValues(alpha: Theme.of(context).brightness == Brightness.dark ? 0.13 : 0.06), blurRadius: 1.5, offset: const Offset(0, 1))],
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Material(
          shape: innerShape,
          color: Color.alphaBlend(tint.withValues(alpha: .05), fill),
          child: InkWell(
            customBorder: innerShape,
            onTap: calls == null ? null : () async {
              final error = await calls.start(message.conversationId, video);
              if (error != null && context.mounted) showMessage(context, error, error: true);
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 9, 14, 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: accent.withValues(alpha: mine ? 0.18 : 0.12)),
                  child: Icon(
                    missed ? (video ? LucideIcons.videoOff : LucideIcons.phoneMissed) : (video ? LucideIcons.video : (mine ? LucideIcons.phoneOutgoing : LucideIcons.phoneIncoming)),
                    size: 18,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: TextStyle(fontWeight: FontWeight.w500, color: fg)),
                  const SizedBox(height: 2),
                  if (seconds > 0) Text(length, style: TextStyle(fontSize: 12, color: meta)),
                ])),
                const SizedBox(width: 12),
                Text(clock(message.time, prefs), style: TextStyle(fontSize: 11, color: meta)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReplyQuote extends StatelessWidget {
  const _ReplyQuote({required this.conversationId, required this.messageId, this.mediaId, required this.mine, this.onTap});
  final String conversationId;
  final String messageId;
  final String? mediaId;
  final bool mine;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.read<Prefs>();
    final p = context.palette;
    final colors = ChatThemeScope.of(context);
    final quoted = chat.findMessage(conversationId, messageId);
    if (quoted == null) chat.requestMessage(messageId);
    final attachment = mediaId == null || quoted == null || quoted.deleted ? null
        : quoted.attachments.where((item) => item['mediaId'] == mediaId).firstOrNull;
    final thumb = Media.thumbBytes(attachment?['thumb'] as String?);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(type: MaterialType.transparency, child: Ink(
        decoration: BoxDecoration(
          color: mine ? colors.inset : p.brandSoft,
          borderRadius: BorderRadius.circular(12),
          border: Border(left: BorderSide(color: mine ? colors.ink : p.brand, width: 3)),
        ),
        child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(12), child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(quoted == null ? '…' : chat.nameOf(quoted.senderId, you: prefs.t('আপনি', 'You')),
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: mine ? colors.ink : p.brand)),
              Text((attachment?['name'] as String?) ?? preview(quoted, chat, prefs), maxLines: 2,
                overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: mine ? colors.ink : p.muted)),
            ])),
            if (thumb != null) ...[
              const SizedBox(width: 8),
              ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.memory(thumb, width: 36, height: 36, fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink())),
            ],
          ]),
        )),
      )),
    );
  }
}

/// Message text with tappable links.
class _LinkText extends StatefulWidget {
  const _LinkText({required this.text, required this.color, required this.background, required this.emojiCount, this.groupId, this.savedMentions});
  final String text;
  final Color color;
  final Color background;
  final int emojiCount;
  final String? groupId;
  final Object? savedMentions;

  @override
  State<_LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<_LinkText> {
  static final _link = RegExp(r'(https?://[^\s]+)');
  final recognizers = <String, TapGestureRecognizer>{};

  @override
  void dispose() {
    for (final recognizer in recognizers.values) {
      recognizer.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    final color = widget.color;
    final background = widget.background;
    final group = widget.groupId;
    // Material's default letter spacing can separate Bengali headline strokes.
    final style = TextStyle(color: color, fontSize: widget.emojiCount == 0 ? 15.5 : widget.emojiCount <= 3 ? 38 : 28,
      height: widget.emojiCount == 0 ? 1.4 : 1.2,
      fontWeight: FontWeight.w400, letterSpacing: 0);
    if (!text.contains('@') && !_link.hasMatch(text)) return Text(text, style: style);
    final luminance = background.computeLuminance();
    final darkBubble = luminance < 0.18;
    final accent = TextStyle(
      color: luminance < 0.12 ? const Color(0xffffe08a) : darkBubble ? const Color(0xfffffbea) : const Color(0xff4a2900),
      fontWeight: FontWeight.w700,
    );
    final dark = Theme.of(context).brightness == Brightness.dark;
    final chat = context.read<Chat>();
    final mentions = group == null ? const <ChatMention>[] : readMentions(text, widget.savedMentions) ?? findMentions(text, chat.groupMentionAliases(group));
    final spans = <InlineSpan>[];
    void appendPlain(String part) {
      var at = 0;
      for (final match in _link.allMatches(part)) {
        if (match.start > at) spans.add(TextSpan(text: part.substring(at, match.start)));
        final url = match[0]!;
        final recognizer = recognizers.putIfAbsent('url:$url', () => TapGestureRecognizer()
          ..onTap = () => _openChatLink(this.context, url));
        final visible = url.replaceAllMapped(RegExp(r'[/=?&#_-]|[^/=?&#_-]{18}'), (part) => '${part[0]}\u200b');
        spans.add(TextSpan(text: visible, semanticsLabel: url,
          style: const TextStyle(decoration: TextDecoration.underline), recognizer: recognizer));
        at = match.end;
      }
      if (at < part.length) spans.add(TextSpan(text: part.substring(at)));
    }

    var at = 0;
    for (final mention in mentions) {
      appendPlain(text.substring(at, mention.start));
      final label = text.substring(mention.start, mention.end);
      if (mention.userId == 'all' || mention.userId == chat.me) {
        final badge = DecoratedBox(
          decoration: BoxDecoration(
            color: dark ? const Color(0xff493612) : const Color(0xffffefbd),
            borderRadius: BorderRadius.circular(99),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Text(label, style: style.merge(accent).copyWith(
              color: dark ? const Color(0xffffe091) : const Color(0xff573400))),
          ),
        );
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: mention.userId == 'all' ? badge : GestureDetector(
            onTap: () => showMemberProfile(context, mention.userId), child: badge),
        ));
      } else {
        final recognizer = recognizers.putIfAbsent(mention.userId, () => TapGestureRecognizer()
          ..onTap = () => showMemberProfile(this.context, mention.userId));
        spans.add(TextSpan(text: label, style: accent, recognizer: recognizer));
      }
      at = mention.end;
    }
    appendPlain(text.substring(at));
    return Text.rich(TextSpan(children: spans), style: style);
  }
}


Future<void> _showReactors(BuildContext context, ChatMessage message) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.palette.surface,
    builder: (_) => _Reactors(message: message),
  );
}

class _Reactors extends StatefulWidget {
  const _Reactors({required this.message});
  final ChatMessage message;
  @override
  State<_Reactors> createState() => _ReactorsState();
}

class _ReactorsState extends State<_Reactors> {
  String? only;
  final requestedProfiles = <String>{};

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.read<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final live = chat.threads[widget.message.conversationId]?.items.where((x) => x.id == widget.message.id).firstOrNull ?? widget.message;
    final reactions = live.reactions;
    final missing = reactions.expand((r) => r.userIds)
        .where((id) => id != chat.me && !chat.profiles.containsKey(id) && requestedProfiles.add(id))
        .toList();
    if (missing.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) chat.loadProfiles(missing);
      });
    }
    final filter = reactions.any((r) => r.emoji == only) ? only : null;
    final total = reactions.fold<int>(0, (a, r) => a + r.userIds.length);
    final rows = [
      for (final r in reactions)
        if (filter == null || filter == r.emoji)
          for (final id in r.userIds) (emoji: r.emoji, userId: id),
    ];
    final mine = rows.indexWhere((row) => row.userId == chat.me);
    if (mine > 0) rows.insert(0, rows.removeAt(mine));

    Widget chip(String? emoji, String label) {
      final on = filter == emoji;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          selected: on,
          showCheckmark: false,
          label: Text(label, style: TextStyle(fontWeight: FontWeight.w800, color: on ? p.brand : p.text)),
          selectedColor: p.brandSoft,
          backgroundColor: p.surface2,
          side: BorderSide(color: on ? p.brand.withValues(alpha: 0.5) : Colors.transparent),
          shape: const StadiumBorder(),
          onSelected: (_) => setState(() => only = emoji),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 6),
            child: Row(children: [
              Expanded(child: Text(t('${digits('$total', prefs)}টি রিঅ্যাকশন', total == 1 ? '1 reaction' : '$total reactions'),
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: p.text))),
              IconButton(
                tooltip: t('বন্ধ করুন', 'Close'),
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(LucideIcons.x, color: p.text),
              ),
            ]),
          ),
          if (total > 0) SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              chip(null, '${t('সব', 'All')} ${digits('$total', prefs)}'),
              for (final r in reactions) chip(r.emoji, '${r.emoji} ${digits('${r.userIds.length}', prefs)}'),
            ]),
          ),
          if (total == 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: Text(t('এখনো কোনো রিঅ্যাকশন নেই', 'No reactions yet'), style: TextStyle(color: p.muted)),
            )
          else Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.only(top: 6, bottom: 12),
              itemCount: rows.length,
              itemBuilder: (_, i) {
                final row = rows[i];
                final me = row.userId == chat.me;
                final profile = chat.profiles[row.userId];
                final name = me ? t('আপনি', 'You') : profile?.name ?? t('অজানা ব্যবহারকারী', 'Unknown user');
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                  leading: Avatar(name: name, url: profile?.avatarUrl, size: 42),
                  title: Text(name, style: TextStyle(fontWeight: FontWeight.w400, color: p.text)),
                  subtitle: me ? Text(t('সরাতে ট্যাপ করুন', 'Tap to remove'), style: TextStyle(color: p.subtle, fontSize: 12.5)) : null,
                  trailing: Text(row.emoji, style: const TextStyle(fontSize: 24)),
                  onTap: me ? () async {
                    try {
                      await chat.react(live.conversationId, live.id, null);
                    } catch (_) {
                      if (context.mounted) showMessage(context, t('রিঅ্যাকশন সরানো যায়নি। আবার চেষ্টা করুন।', 'Couldn’t remove reaction. Try again.'), error: true);
                    }
                  } : null,
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}
