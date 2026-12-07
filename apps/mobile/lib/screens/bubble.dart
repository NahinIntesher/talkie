import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../call/calls.dart';
import '../chat/chat.dart';
import '../chat/models.dart';
import '../core/config.dart';
import '../core/prefs.dart';
import '../ui/format.dart';
import '../ui/theme.dart';
import '../ui/chat_theme.dart';
import '../ui/widgets.dart';
import 'attachments.dart';
import 'chats.dart';

class MessageBubble extends StatefulWidget {
  const MessageBubble({super.key, required this.message, required this.conversation, required this.firstOfRun, required this.lastOfRun, required this.onReply, required this.onLongPress});
  final ChatMessage message;
  final Conversation conversation;
  final bool firstOfRun;
  final bool lastOfRun;
  final VoidCallback onReply;
  final VoidCallback onLongPress;
  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble> {
  double drag = 0;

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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fill = mine ? colors.bubble : colors.incoming;
    final gold = mine;
    final fg = gold ? colors.ink : p.text;
    // With no caption the time sits on the picture itself; with a caption it follows the text, as in WhatsApp.
    final overlayTime = media && !m.deleted && m.unreadable == null && m.attachments.isNotEmpty && (m.text ?? '').isEmpty;
    // A photo or video on its own sits in the chat without a bubble around it, as in WhatsApp.
    final bare = overlayTime &&
        (m.text ?? '').isEmpty &&
        m.replyToId == null &&
        m.forwardedCount == 0 &&
        m.poll == null &&
        !(widget.conversation.isGroup && !mine && widget.firstOfRun);
    final meta = overlayTime ? Colors.white : (gold ? colors.meta : p.muted);
    const radius = BorderRadius.all(Radius.circular(18));

    final time = Wrap(spacing: 3, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.end, children: [
      if (m.starred) Icon(LucideIcons.star, size: 11, color: meta),
      if (m.editedAt != null && !m.deleted) Text('${t('সম্পাদিত', 'edited')} · ', style: TextStyle(fontSize: 11, color: meta, fontWeight: FontWeight.w600)),
      Text(clock(m.time, prefs), style: TextStyle(fontSize: 11, color: meta, fontWeight: FontWeight.w600, shadows: overlayTime ? const [Shadow(color: Color(0x99000000), blurRadius: 4)] : null)),
      if (mine) Ticks(message: m, receipts: chat.receipts[m.conversationId], size: 15, onBubble: overlayTime, color: meta, readColor: overlayTime ? const Color(0xffc7f0ff) : colors.receipt),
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
            if (m.attachments.length > 1) PhotoAlbum(attachments: m.attachments)
            else AttachmentView(message: m, attachment: m.attachments.single, mine: mine),
            Positioned(right: 10, bottom: 6, left: 10, child: IgnorePointer(child: Align(
              alignment: Alignment.centerRight,
              child: time,
            ))),
          ])
        else
          for (final a in m.attachments) Padding(padding: EdgeInsets.only(bottom: (m.text ?? '').isNotEmpty ? 6 : 0), child: AttachmentView(message: m, attachment: a, mine: gold)),
        if (m.poll != null) PollView(message: m, mine: mine),
        if ((m.text ?? '').isNotEmpty) Padding(padding: EdgeInsets.fromLTRB(media ? 6 : 0, overlayTime ? 5 : 0, media ? 6 : 0, 0), child: _LinkText(text: m.text!, color: fg)),
      ]);
    }

    final reply = m.replyToId != null && !m.deleted ? _ReplyQuote(conversationId: m.conversationId, messageId: m.replyToId!, mine: gold) : null;
    final progress = chat.uploads[m.id];

    final shape = widget.firstOfRun
        ? _LeadingMessageBorder(mine: mine, borderRadius: radius)
        : const RoundedRectangleBorder(borderRadius: radius);
    final bubble = callEntry ? _CallHistoryCard(message: m, mine: mine, shape: shape) : bare ? ConstrainedBox(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
        ClipRRect(borderRadius: radius, child: content),
        if (progress != null) Padding(padding: const EdgeInsets.only(top: 5), child: SizedBox(width: 120, child: LinearProgressIndicator(value: progress, minHeight: 3, borderRadius: BorderRadius.circular(9), color: p.brand, backgroundColor: p.text.withValues(alpha: 0.16)))),
      ]),
    ) : Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
      padding: media && (m.text ?? '').isEmpty ? const EdgeInsets.all(4) : EdgeInsets.fromLTRB(media ? 4 : 13, media ? 4 : 8, media ? 4 : 13, 7),
      decoration: ShapeDecoration(
        color: fill,
        shape: shape,
        shadows: [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.13 : 0.06), blurRadius: 1.5, offset: const Offset(0, 1))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
        Align(widthFactor: 1, alignment: Alignment.centerLeft, child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (widget.conversation.isGroup && !mine && widget.firstOfRun)
          Padding(padding: EdgeInsets.fromLTRB(media ? 6 : 0, media ? 4 : 0, 0, 3), child: Text(chat.nameOf(m.senderId), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.brand))),
        if (m.forwardedCount > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(LucideIcons.forward, size: 13, color: meta), const SizedBox(width: 4), Text(t('ফরওয়ার্ড করা', 'Forwarded'), style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: meta))]),
          ),
        ?reply,
        content,
        if (progress != null && m.kind != 'document') Padding(padding: const EdgeInsets.only(top: 6), child: LinearProgressIndicator(value: progress, minHeight: 3, borderRadius: BorderRadius.circular(9), color: gold ? colors.ink : p.brand, backgroundColor: (gold ? colors.ink : p.text).withValues(alpha: 0.16))),
        ])),
        if (!overlayTime) Padding(padding: media ? const EdgeInsets.fromLTRB(6, 4, 6, 3) : const EdgeInsets.only(top: 2), child: time),
      ]),
    );

    return GestureDetector(
      onLongPress: widget.onLongPress,
      onHorizontalDragUpdate: m.deleted || m.local != null || callEntry ? null : (d) => setState(() => drag = (drag + d.delta.dx).clamp(0, 80)),
      onHorizontalDragEnd: (_) {
        if (drag > 56) widget.onReply();
        setState(() => drag = 0);
      },
      child: Padding(
        padding: EdgeInsets.only(top: widget.firstOfRun ? 6 : 1.5, bottom: m.reactions.isNotEmpty ? 14 : 0, left: mine ? 0 : 5, right: mine ? 5 : 0),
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
                Flexible(child: Stack(clipBehavior: Clip.none, children: [
                  bubble,
                  if (m.reactions.isNotEmpty)
                    Positioned(
                      bottom: -14,
                      right: mine ? 10 : null,
                      left: mine ? null : 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(99), border: Border.all(color: colors.wallpaper, width: 1.5)),
                        child: Text(
                          '${m.reactions.map((r) => r.emoji).take(3).join()}${m.reactions.fold<int>(0, (a, r) => a + r.userIds.length) > 1 ? ' ${m.reactions.fold<int>(0, (a, r) => a + r.userIds.length)}' : ''}',
                          style: TextStyle(fontSize: 13, color: p.muted, fontWeight: FontWeight.w700),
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
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: ShapeDecoration(
          color: mine ? colors.bubble : colors.incoming,
          shape: shape,
        ),
        child: InkWell(
          customBorder: shape,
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
                Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: fg)),
                const SizedBox(height: 2),
                if (seconds > 0) Text(length, style: TextStyle(fontSize: 12, color: meta, fontWeight: FontWeight.w600)),
              ])),
              const SizedBox(width: 12),
              Text(clock(message.time, prefs), style: TextStyle(fontSize: 11, color: meta, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _ReplyQuote extends StatelessWidget {
  const _ReplyQuote({required this.conversationId, required this.messageId, required this.mine});
  final String conversationId;
  final String messageId;
  final bool mine;
  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.read<Prefs>();
    final p = context.palette;
    final colors = ChatThemeScope.of(context);
    final quoted = chat.findMessage(conversationId, messageId);
    if (quoted == null) chat.requestMessage(messageId);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      decoration: BoxDecoration(
        color: mine ? colors.ink.withValues(alpha: 0.06) : p.brandSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border(left: BorderSide(color: mine ? colors.ink : p.brand, width: 3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(quoted == null ? '…' : chat.nameOf(quoted.senderId, you: prefs.t('আপনি', 'You')), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: mine ? colors.ink : p.brand)),
        Text(preview(quoted, chat, prefs), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: mine ? colors.ink : p.muted)),
      ]),
    );
  }
}

/// Message text with tappable links.
class _LinkText extends StatelessWidget {
  const _LinkText({required this.text, required this.color});
  final String text;
  final Color color;
  static final _link = RegExp(r'(https?://[^\s]+)');
  static final _meet = RegExp(r'^/meet/([a-z]{3}-[a-z]{4}-[a-z]{3})/?$');

  Future<void> _open(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final code = uri.origin == Uri.parse(Config.origin).origin ? _meet.firstMatch(uri.path)?.group(1) : null;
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

  @override
  Widget build(BuildContext context) {
    final emojiOnly = text.runes.length <= 3 && !RegExp(r'[A-Za-z0-9ঀ-৿]').hasMatch(text);
    final style = TextStyle(color: color, fontSize: emojiOnly ? 38 : 15.5, height: 1.35, fontWeight: FontWeight.w500);
    final spans = <InlineSpan>[];
    var last = 0;
    for (final match in _link.allMatches(text)) {
      if (match.start > last) spans.add(TextSpan(text: text.substring(last, match.start)));
      final url = match[0]!;
      spans.add(WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: GestureDetector(
          onTap: () => _open(context, url),
          child: Text(url, style: style.copyWith(decoration: TextDecoration.underline, decorationColor: color)),
        ),
      ));
      last = match.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    return Text.rich(TextSpan(style: style, children: spans));
  }
}
