import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:livekit_client/livekit_client.dart' hide ConnectionState;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../call/audio_output.dart';
import '../call/calls.dart';
import '../chat/models.dart';
import '../core/api.dart';
import '../core/config.dart';
import '../core/prefs.dart';
import '../ui/format.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'meeting.dart';

/// The Meet tab: start a meeting, join with a code, and see upcoming meetings.
class MeetScreen extends StatefulWidget {
  const MeetScreen({super.key});
  @override
  State<MeetScreen> createState() => _MeetScreenState();
}

class _MeetScreenState extends State<MeetScreen> {
  final code = TextEditingController();
  List<Json> meetings = [];
  List<Json> invitations = [];
  bool loadFailed = false;
  bool busy = false;
  late final void Function() stopUpdates;

  @override
  void initState() {
    super.initState();
    stopUpdates = context.read<Chat>().on('meeting:update', (_) => load());
    load();
  }

  @override
  void dispose() {
    code.dispose();
    stopUpdates();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final r = await retryTemporary(() => api.get('/meet/meetings'));
      List<Json> upcoming(String key) => (r[key] as List? ?? []).cast<Json>()
          .where((m) => m['status'] == 'scheduled' || m['status'] == 'live').toList();
      if (mounted) {
        setState(() {
          meetings = upcoming('meetings');
          invitations = upcoming('invitations');
          loadFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => loadFailed = true);
    }
  }

  Future<void> acceptInvitation(String meetingCode) async {
    try {
      await api.post('/meet/meetings/$meetingCode/invitation/accept');
      await load();
    } catch (error) {
      if (mounted) showMessage(context, '$error', error: true);
    }
  }

  Future<void> invite(String meetingCode) => inviteToMeeting(context, meetingCode);

  void open(String meetingCode) {
    if (!mounted) return;
    if (context.read<Calls>().phase != null) {
      context.read<Calls>().showCall(false);
      return;
    }
    context.read<MeetingHub>().open(Navigator.of(context), meetingCode).then((_) => load());
  }

  Future<String?> _create() async {
    setState(() => busy = true);
    try {
      final r = await api.post('/meet/meetings', {'title': '', 'access': 'trusted'});
      return r['meeting']['code'] as String;
    } catch (err) {
      if (mounted) showMessage(context, '$err', error: true);
      return null;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Google Meet's "New meeting" choices: a link to share for later, or start now.
  Future<void> startNow() async {
    final t = context.read<Prefs>().t;
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(LucideIcons.link), title: Text(t('শেয়ার করার জন্য লিংক নিন', 'Get a meeting link to share')), onTap: () => Navigator.pop(sheet, 'link')),
          ListTile(leading: const Icon(LucideIcons.video), title: Text(t('এখনই মিটিং শুরু করুন', 'Start an instant meeting')), onTap: () => Navigator.pop(sheet, 'now')),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    final meetingCode = await _create();
    if (meetingCode == null || !mounted) return;
    if (choice == 'now') {
      open(meetingCode);
      return;
    }
    await load();
    if (!mounted) return;
    final link = '${Config.origin}/meet/$meetingCode';
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t('আপনার মিটিং লিংক', 'Here’s your meeting link')),
        content: SelectableText(link, style: const TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialog);
              invite(meetingCode);
            },
            child: Text(t('আমন্ত্রণ', 'Invite')),
          ),
          FilledButton.icon(
            icon: const Icon(LucideIcons.copy, size: 18),
            label: Text(t('কপি', 'Copy')),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: link));
              Navigator.pop(dialog);
              showMessage(context, t('লিংক কপি হয়েছে', 'Link copied'));
            },
          ),
        ],
      ),
    );
  }

  void joinCode() {
    final raw = code.text.trim();
    if (raw.isEmpty) return;
    final candidate = raw.contains('/') ? Uri.tryParse(raw)?.pathSegments.lastOrNull ?? '' : raw;
    final clean = candidate.toLowerCase().replaceAll('-', '');
    if (!RegExp(r'^[a-z]{10}$').hasMatch(clean)) {
      final t = context.read<Prefs>().t;
      showMessage(context, t('সঠিক মিটিং কোড লিখুন', 'Enter a valid meeting code'), error: true);
      return;
    }
    open('${clean.substring(0, 3)}-${clean.substring(3, 7)}-${clean.substring(7)}');
  }

  Future<void> _joinSheet() async {
    final t = context.read<Prefs>().t;
    code.clear();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + MediaQuery.viewInsetsOf(sheet).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(t('কোড দিয়ে যোগ দিন', 'Join with a code'), style: Theme.of(sheet).textTheme.titleLarge),
          const SizedBox(height: 16),
          TextField(
            controller: code,
            autofocus: true,
            autocorrect: false,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) {
              Navigator.pop(sheet);
              joinCode();
            },
            decoration: InputDecoration(hintText: 'abc-defg-hij', prefixIcon: const Icon(LucideIcons.keyboard, size: 20)),
          ),
          const SizedBox(height: 16),
          GradientButton(
            label: t('যোগ দিন', 'Join'),
            icon: LucideIcons.arrowRight,
            onPressed: () {
              Navigator.pop(sheet);
              joinCode();
            },
          ),
        ]),
      ),
    );
  }

  String _title(Json m) => (m['title'] as String?)?.isNotEmpty == true ? m['title'] as String : m['code'] as String;

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<Prefs>();
    final chat = context.watch<Chat>();
    final t = prefs.t;
    final p = context.palette;
    final live = meetings.where((m) => m['status'] == 'live').toList();
    final upcoming = meetings.where((m) => m['status'] != 'live').toList()
      ..sort((a, b) => (a['scheduledStartAt'] as String? ?? '').compareTo(b['scheduledStartAt'] as String? ?? ''));
    final hosts = invitations.map((m) => m['hostId']).whereType<String>();
    if (hosts.isNotEmpty) chat.loadProfiles(hosts);

    // One spacing scale for the page: 4 · 8 · 12 · 16 · 20 · 28.
    const gutter = 20.0;

    Widget section(String label, {int? count}) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 28, 4, 12),
          child: Row(children: [
            Text(label.toUpperCase(), style: TextStyle(fontSize: 12.5, letterSpacing: 0.8, fontWeight: FontWeight.w800, color: p.subtle)),
            if (count != null) ...[
              const SizedBox(width: 8),
              Container(
                height: 20,
                padding: const EdgeInsets.symmetric(horizontal: 7),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: p.brandSoft, borderRadius: BorderRadius.circular(99)),
                child: Text(digits('$count', prefs), style: TextStyle(color: p.brand, fontWeight: FontWeight.w800, fontSize: 11.5)),
              ),
            ],
          ]),
        );

    Widget card(Json m, {required Widget trailing, bool invitation = false, int index = 0}) {
      final isLive = m['status'] == 'live';
      final host = m['hostId'] as String?;
      final when = m['scheduledStartAt'] != null ? DateTime.parse(m['scheduledStartAt'] as String).toLocal() : null;
      final meta = TextStyle(color: p.subtle, fontWeight: FontWeight.w700, fontSize: 13);
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: isLive ? p.success.withValues(alpha: 0.45) : p.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: invitation ? null : () => open(m['code'] as String),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(children: [
                SizedBox(
                  width: 48,
                  height: 48,
                  child: invitation && host != null
                      ? Avatar(name: chat.nameOf(host), url: chat.profiles[host]?.avatarUrl, size: 48)
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: isLive ? null : p.gradient,
                            color: isLive ? p.success.withValues(alpha: 0.14) : null,
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: Icon(LucideIcons.video, color: isLive ? p.success : Palette.onBrand, size: 22),
                        ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(_title(m), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: p.text)),
                    const SizedBox(height: 4),
                    Row(children: [
                      if (isLive) ...[
                        Container(width: 7, height: 7, decoration: BoxDecoration(color: p.success, shape: BoxShape.circle))
                            .animate(onPlay: (c) => c.repeat(reverse: true))
                            .fade(begin: 1, end: 0.3, duration: 800.ms),
                        const SizedBox(width: 6),
                        Text(t('চলছে', 'Live now'), style: meta.copyWith(color: p.success, fontWeight: FontWeight.w800)),
                      ] else
                        Flexible(
                          child: Text(
                            when != null ? '${listTime(when, prefs)} · ${clock(when, prefs)}' : m['code'] as String,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: meta,
                          ),
                        ),
                      if (invitation && host != null) ...[
                        Text('  ·  ', style: meta),
                        Flexible(child: Text(chat.nameOf(host), maxLines: 1, overflow: TextOverflow.ellipsis, style: meta)),
                      ],
                    ]),
                  ]),
                ),
                const SizedBox(width: 12),
                trailing,
              ]),
            ),
          ),
        ),
      ).animate().fadeIn(delay: (40 * index).ms, duration: 260.ms).slideY(begin: 0.06, end: 0, curve: Curves.easeOutCubic);
    }

    Widget pill(String label, VoidCallback onPressed, {bool primary = true}) => SizedBox(
          height: 38,
          child: primary
              ? FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Palette.fill[1],
                    foregroundColor: Palette.onBrand,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                  onPressed: onPressed,
                  child: Text(label),
                )
              : OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: p.brand,
                    side: BorderSide(color: p.brand.withValues(alpha: 0.45)),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                  onPressed: onPressed,
                  child: Text(label),
                ),
        );

    final empty = !loadFailed && invitations.isEmpty && meetings.isEmpty;
    var i = 0;

    return Scaffold(
      appBar: AppBar(title: Text(t('মিট', 'Meet')), titleSpacing: gutter),
      body: RefreshIndicator(
        color: p.brand,
        onRefresh: load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 32),
          children: [
            _MeetHero(busy: busy, onNew: startNow, onJoin: _joinSheet),
            if (loadFailed)
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: Center(
                  child: TextButton.icon(onPressed: load, icon: const Icon(LucideIcons.refreshCw, size: 16), label: Text(t('আবার লোড করুন', 'Try again'))),
                ),
              ),
            if (invitations.isNotEmpty) ...[
              section(t('আমন্ত্রণ', 'Invitations'), count: invitations.length),
              for (final m in invitations)
                card(
                  m,
                  index: i++,
                  invitation: true,
                  trailing: pill(
                    m['status'] == 'live' ? t('যোগ দিন', 'Join') : t('গ্রহণ', 'Accept'),
                    () async {
                      await acceptInvitation(m['code'] as String);
                      if (m['status'] == 'live') open(m['code'] as String);
                    },
                  ),
                ),
            ],
            if (live.isNotEmpty) ...[
              section(t('এখন চলছে', 'Happening now'), count: live.length),
              for (final m in live) card(m, index: i++, trailing: pill(t('যোগ দিন', 'Join'), () => open(m['code'] as String))),
            ],
            if (upcoming.isNotEmpty) ...[
              section(t('আমার মিটিং', 'My meetings'), count: upcoming.length),
              for (final m in upcoming)
                card(
                  m,
                  index: i++,
                  trailing: m['myRole'] == 'host' || m['myRole'] == 'cohost'
                      ? SizedBox(
                          width: 40,
                          height: 40,
                          child: IconButton.filledTonal(
                            tooltip: t('আমন্ত্রণ', 'Invite'),
                            padding: EdgeInsets.zero,
                            style: IconButton.styleFrom(backgroundColor: p.brandSoft, foregroundColor: p.brand),
                            onPressed: () => invite(m['code'] as String),
                            icon: const Icon(LucideIcons.userPlus, size: 18),
                          ),
                        )
                      : Icon(LucideIcons.chevronRight, color: p.subtle, size: 20),
                ),
            ],
            if (empty)
              Padding(
                padding: const EdgeInsets.only(top: 48),
                child: Column(children: [
                  SizedBox(
                    width: 132,
                    height: 112,
                    child: Stack(alignment: Alignment.center, children: [
                      Container(width: 112, height: 112, decoration: BoxDecoration(color: p.brandSoft.withValues(alpha: 0.6), shape: BoxShape.circle)),
                      Container(width: 78, height: 78, decoration: BoxDecoration(color: p.brandSoft, shape: BoxShape.circle)),
                      Icon(LucideIcons.calendarClock, color: p.brand, size: 34),
                      Positioned(
                        right: 6,
                        top: 10,
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(gradient: p.gradient, shape: BoxShape.circle, border: Border.all(color: p.bg, width: 3)),
                          child: const Icon(LucideIcons.video, size: 14, color: Palette.onBrand),
                        ),
                      ),
                    ]),
                  ).animate().scale(begin: const Offset(0.85, 0.85), duration: 400.ms, curve: Curves.easeOutBack),
                  const SizedBox(height: 16),
                  Text(t('কোনো মিটিং নেই', 'No meetings yet'), style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)),
                ]),
              ),
          ],
        ),
      ),
    );
  }
}

/// The top of the Meet tab: the two things Meet is for, side by side and the same size.
class _MeetHero extends StatelessWidget {
  const _MeetHero({required this.busy, required this.onNew, required this.onJoin});
  final bool busy;
  final VoidCallback onNew;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final now = DateTime.now();
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: p.border),
        gradient: LinearGradient(
          colors: [p.brand.withValues(alpha: 0.14), p.surface, p.surface],
          stops: const [0, 0.55, 1],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 24, offset: const Offset(0, 10))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              gradient: p.gradient,
              borderRadius: BorderRadius.circular(16),
              boxShadow: [BoxShadow(color: p.brand.withValues(alpha: 0.3), blurRadius: 16, offset: const Offset(0, 6))],
            ),
            child: const Icon(LucideIcons.video, color: Palette.onBrand, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t('ভিডিও মিটিং', 'Video meetings'), style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: p.text, letterSpacing: -0.3)),
              const SizedBox(height: 2),
              Text('${listTime(now, prefs)} · ${clock(now, prefs)}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.subtle)),
            ]),
          ),
          Container(
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(color: p.success.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(LucideIcons.lock, size: 13, color: p.success),
              const SizedBox(width: 5),
              Text('E2EE', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.success)),
            ]),
          ),
        ]),
        const SizedBox(height: 20),
        Row(children: [
          Expanded(
            child: _HeroButton(
              icon: LucideIcons.plus,
              label: t('নতুন মিটিং', 'New meeting'),
              primary: true,
              busy: busy,
              onTap: onNew,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _HeroButton(icon: LucideIcons.keyboard, label: t('কোড দিয়ে যোগ দিন', 'Join with code'), onTap: onJoin),
          ),
        ]),
      ]),
    ).animate().fadeIn(duration: 300.ms).slideY(begin: 0.04, end: 0, curve: Curves.easeOutCubic);
  }
}

class _HeroButton extends StatelessWidget {
  const _HeroButton({required this.icon, required this.label, required this.onTap, this.primary = false, this.busy = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final foreground = primary ? Palette.onBrand : p.brand;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: primary ? p.gradient : null,
        color: primary ? null : p.brandSoft.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(18),
        boxShadow: primary ? [BoxShadow(color: p.brand.withValues(alpha: 0.3), blurRadius: 18, offset: const Offset(0, 8))] : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: busy
              ? null
              : () {
                  HapticFeedback.lightImpact();
                  onTap();
                },
          child: SizedBox(
            height: 52,
            child: Center(
              child: busy
                  ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: foreground))
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(icon, size: 19, color: foreground),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: foreground, fontWeight: FontWeight.w800, fontSize: 14.5)),
                        ),
                      ]),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Invites someone you chat with to a meeting (it appears under their Meet → Invitations).
Future<void> inviteToMeeting(BuildContext context, String meetingCode) async {
  final chat = context.read<Chat>();
  final t = context.read<Prefs>().t;
  final contacts = chat.ordered().where((c) => c.peerId != null && c.active).toList();
  final userId = await showModalBottomSheet<String>(context: context, isScrollControlled: true, builder: (sheet) =>
    SafeArea(child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.7),
      child: ListView(shrinkWrap: true, children: [
        ListTile(title: Text(t('মিটিংয়ে আমন্ত্রণ', 'Invite to meeting'), style: Theme.of(sheet).textTheme.titleLarge)),
        if (contacts.isEmpty) ListTile(title: Text(t('কোনো চ্যাট নেই', 'No chats available'))),
        for (final contact in contacts)
          ListTile(
            leading: Avatar(name: chat.titleOf(contact), url: chat.avatarOf(contact), size: 40),
            title: Text(chat.titleOf(contact), style: const TextStyle(fontWeight: FontWeight.w700)),
            onTap: () => Navigator.pop(sheet, contact.peerId),
          ),
      ]),
    )));
  if (userId == null || !context.mounted) return;
  try {
    await api.post('/meet/meetings/$meetingCode/invitees', {'userId': userId});
    if (context.mounted) showMessage(context, t('আমন্ত্রণ পাঠানো হয়েছে', 'Invitation sent'));
  } catch (error) {
    if (context.mounted) showMessage(context, '$error', error: true);
  }
}

class MeetingHub extends ChangeNotifier {
  MeetingHub(this.chat);
  final Chat chat;
  Meeting? current;
  bool visible = false;
  bool _disposed = false;

  Future<void> open(NavigatorState navigator, String code) async {
    if (visible || _disposed) return;
    final m = current ??= Meeting(chat, code)..addListener(_changed);
    visible = true;
    _changed();
    await navigator.push(MaterialPageRoute<void>(builder: (_) => ChangeNotifierProvider.value(value: m, child: const _Room())));
    if (_disposed) return;
    visible = false;
    if (m.phase != MeetPhase.inRoom) {
      final waiting = m.phase == MeetPhase.waiting;
      if (current == m) {
        current = null;
        m.removeListener(_changed);
      }
      if (waiting) await m.leave();
      m.dispose();
    }
    _changed();
  }

  void _clear() {
    current?.removeListener(_changed);
    current?.dispose();
    current = null;
  }
  void _changed() {
    if (_disposed) return;
    if (!visible && current != null && current!.phase != MeetPhase.inRoom) {
      final old = current!;
      old.removeListener(_changed);
      current = null;
      Future.microtask(old.dispose);
    }
    notifyListeners();
  }
  @override
  void dispose() {
    _disposed = true;
    _clear();
    super.dispose();
  }
}

class _Room extends StatelessWidget {
  const _Room();

  @override
  Widget build(BuildContext context) {
    final m = context.watch<Meeting>();
    final t = context.watch<Prefs>().t;
    final dark = Theme.of(context).copyWith(brightness: Brightness.dark);
    final title = (m.meeting?['title'] as String?)?.isNotEmpty == true ? m.meeting!['title'] as String : m.code;
    Widget center(IconData icon, String text, {Widget? action}) => Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: Colors.white70, size: 48),
            const SizedBox(height: 16),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
            if (action != null) ...[const SizedBox(height: 24), action],
          ]),
        );
    Widget body;
    switch (m.phase) {
      case MeetPhase.loading:
      case MeetPhase.joining:
        body = const Center(child: CircularProgressIndicator(color: Colors.white));
      case MeetPhase.missing:
        body = center(LucideIcons.searchX, t('মিটিং পাওয়া যায়নি', 'Meeting not found'));
      case MeetPhase.waiting:
        body = center(LucideIcons.hourglass, t('হোস্ট আপনাকে ঢুকতে দেবেন', 'Waiting for the host to let you in'));
      case MeetPhase.denied:
        body = center(LucideIcons.ban, t('যোগ দেওয়ার অনুমতি পাননি', 'You were not let in'));
      case MeetPhase.removed:
        body = center(LucideIcons.userX, t('আপনাকে সরিয়ে দেওয়া হয়েছে', 'You were removed'));
      case MeetPhase.ended:
        body = center(LucideIcons.phoneOff, t('মিটিং শেষ', 'Meeting ended'), action: FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(t('ফিরে যান', 'Back'))));
      case MeetPhase.lobby:
        body = _Lobby(title: title);
      case MeetPhase.inRoom:
        body = const _InRoom();
    }
    return Theme(
      data: dark,
      child: PopScope(
        canPop: m.phase != MeetPhase.joining,
        child: Scaffold(
          backgroundColor: const Color(0xFF111315),
          appBar: m.phase == MeetPhase.inRoom
              ? null
              : AppBar(backgroundColor: Colors.transparent, foregroundColor: Colors.white, title: Text(title, style: const TextStyle(color: Colors.white))),
          body: body,
        ),
      ),
    );
  }
}

class _Lobby extends StatefulWidget {
  const _Lobby({required this.title});
  final String title;
  @override
  State<_Lobby> createState() => _LobbyState();
}

/// Google Meet's "Ready to join?": your own camera preview, mic and camera switches, the meeting link.
class _LobbyState extends State<_Lobby> {
  LocalVideoTrack? preview;
  bool starting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  Future<void> _sync() async {
    final m = context.read<Meeting>();
    if (m.camOn && preview == null && !starting) {
      starting = true;
      try {
        if (!(await Permission.camera.request()).isGranted) {
          m.camOn = false;
        } else {
          final track = await LocalVideoTrack.createCameraTrack(const CameraCaptureOptions(cameraPosition: CameraPosition.front));
          if (!mounted || !m.camOn) {
            await track.stop();
          } else {
            setState(() => preview = track);
          }
        }
      } catch (_) {
      } finally {
        starting = false;
        if (mounted) setState(() {});
      }
    } else if (!m.camOn && preview != null) {
      await _stopPreview();
    }
  }

  Future<void> _stopPreview() async {
    final track = preview;
    if (mounted) setState(() => preview = null);
    preview = null;
    await track?.stop();
  }

  @override
  void dispose() {
    final track = preview;
    preview = null;
    if (track != null) unawaited(track.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = context.watch<Meeting>();
    final chat = context.watch<Chat>();
    final t = context.read<Prefs>().t;
    final link = '${Config.origin}/meet/${m.code}';
    final me = chat.session.user?['displayName'] as String? ?? '';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Stack(fit: StackFit.expand, children: [
                Container(color: const Color(0xFF26292E)),
                if (preview != null && m.camOn)
                  VideoTrackRenderer(preview!, fit: VideoViewFit.cover, mirrorMode: VideoViewMirrorMode.mirror)
                else
                  Center(child: Avatar(name: me, url: chat.session.user?['avatarUrl'] as String?, size: 96)),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 16,
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    _Toggle(on: m.micOn, onIcon: LucideIcons.mic, offIcon: LucideIcons.micOff, onTap: () => m.micOn = !m.micOn),
                    const SizedBox(width: 18),
                    _Toggle(on: m.camOn, onIcon: LucideIcons.video, offIcon: LucideIcons.videoOff, onTap: () {
                      m.camOn = !m.camOn;
                      unawaited(_sync());
                    }),
                  ]),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 20),
          Text(t('যোগ দিতে প্রস্তুত?', 'Ready to join?'), style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              Clipboard.setData(ClipboardData(text: link));
              showMessage(context, t('লিংক কপি হয়েছে', 'Link copied'));
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(m.code, style: const TextStyle(color: Colors.white70, fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: 1)),
                const SizedBox(width: 8),
                const Icon(LucideIcons.copy, color: Colors.white54, size: 16),
              ]),
            ),
          ),
          if (m.error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(m.error!, textAlign: TextAlign.center, style: TextStyle(color: context.palette.danger))),
          const SizedBox(height: 16),
          GradientButton(
            label: t('এখনই যোগ দিন', 'Join now'),
            icon: LucideIcons.arrowRight,
            onPressed: () async {
              // The camera is handed over to the meeting itself.
              await _stopPreview();
              await m.join();
            },
          ),
        ]),
      ),
    );
  }
}

class _Toggle extends StatefulWidget {
  const _Toggle({required this.on, required this.onIcon, required this.offIcon, required this.onTap});
  final bool on;
  final IconData onIcon;
  final IconData offIcon;
  final VoidCallback onTap;
  @override
  State<_Toggle> createState() => _ToggleState();
}

class _ToggleState extends State<_Toggle> {
  @override
  Widget build(BuildContext context) {
    return Material(
      color: widget.on ? Colors.black45 : context.palette.danger,
      shape: CircleBorder(side: BorderSide(color: widget.on ? Colors.white38 : Colors.transparent)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => setState(widget.onTap),
        child: SizedBox(width: 56, height: 56, child: Icon(widget.on ? widget.onIcon : widget.offIcon, color: Colors.white)),
      ),
    );
  }
}

class _InRoom extends StatefulWidget {
  const _InRoom();
  @override
  State<_InRoom> createState() => _InRoomState();
}

class _InRoomState extends State<_InRoom> {
  /// A tile the person pinned (long press), shown large like Meet's "Pin".
  String? pinned;
  Offset? selfOffset;

  String _name(Participant person, Chat chat, String Function(String, String) t) =>
      person is LocalParticipant ? t('আপনি', 'You') : chat.nameOf(person.identity);

  String _avatarName(Participant person, Chat chat) =>
      person is LocalParticipant ? (chat.session.user?['displayName'] as String? ?? '') : chat.nameOf(person.identity);

  String? _avatarUrl(Participant person, Chat chat) =>
      person is LocalParticipant ? (chat.session.user?['avatarUrl'] as String?) : chat.profiles[person.identity]?.avatarUrl;

  bool _handUp(Meeting m, Participant person) =>
      m.participants.any((p) => p['userId'] == person.identity && p['admission'] == 'admitted' && p['handRaisedAt'] != null);

  Widget _tile(Meeting m, Chat chat, Participant person, String Function(String, String) t, {bool compact = false}) => GestureDetector(
        onLongPress: () {
          HapticFeedback.selectionClick();
          setState(() => pinned = pinned == person.identity ? null : person.identity);
        },
        child: _Tile(
          participant: person,
          name: _name(person, chat, t),
          avatarName: _avatarName(person, chat),
          avatarUrl: _avatarUrl(person, chat),
          mirror: person is LocalParticipant && m.frontCamera,
          handRaised: _handUp(m, person),
          pinned: pinned == person.identity,
          compact: compact,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final m = context.watch<Meeting>();
    final chat = context.watch<Chat>();
    final prefs = context.read<Prefs>();
    final t = prefs.t;
    final room = m.room!;
    final local = room.localParticipant;
    final remotes = room.remoteParticipants.values.toList();
    final people = <Participant>[?local, ...remotes];
    final screen = room.remoteParticipants.values
        .expand((r) => r.videoTrackPublications)
        .where((pub) => pub.source == TrackSource.screenShareVideo && pub.subscribed && pub.track != null)
        .firstOrNull;
    if (pinned != null && !people.any((p) => p.identity == pinned)) pinned = null;
    final focus = pinned == null ? null : people.firstWhere((p) => p.identity == pinned);
    final waiting = m.waiting;
    final title = (m.meeting?['title'] as String?)?.isNotEmpty == true ? m.meeting!['title'] as String : m.code;

    Widget stage;
    if (screen != null) {
      stage = Padding(padding: const EdgeInsets.all(8), child: VideoTrackRenderer(screen.track as VideoTrack, fit: VideoViewFit.contain));
    } else if (focus != null) {
      stage = Padding(padding: const EdgeInsets.all(8), child: _tile(m, chat, focus, t));
    } else if (remotes.length == 1 && local != null) {
      // Two people, like Meet and WhatsApp on a phone: the other person fills the screen, you float in a corner.
      stage = LayoutBuilder(builder: (context, box) {
        const w = 110.0, h = 160.0;
        final maxX = box.maxWidth - w - 12;
        final maxY = box.maxHeight - h - 12;
        final pos = selfOffset ?? Offset(maxX, maxY);
        final visible = Offset(pos.dx.clamp(12.0, maxX), pos.dy.clamp(12.0, maxY));
        return Stack(children: [
          Positioned.fill(child: Padding(padding: const EdgeInsets.all(8), child: _tile(m, chat, remotes.first, t))),
          Positioned(
            left: visible.dx,
            top: visible.dy,
            width: w,
            height: h,
            child: GestureDetector(
              onPanUpdate: (event) => setState(() => selfOffset = visible + event.delta),
              child: Material(elevation: 8, borderRadius: BorderRadius.circular(16), clipBehavior: Clip.antiAlias, child: _tile(m, chat, local, t, compact: true)),
            ),
          ),
        ]);
      });
    } else {
      final columns = people.length <= 2 ? 1 : (people.length <= 6 ? 2 : 3);
      final rows = (people.length / columns).ceil().clamp(1, 4);
      stage = LayoutBuilder(
        builder: (context, box) => GridView.count(
          crossAxisCount: columns,
          padding: const EdgeInsets.all(8),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: ((box.maxWidth - 16 - 8 * (columns - 1)) / columns) / ((box.maxHeight - 16 - 8 * (rows - 1)) / rows),
          children: [for (final person in people) _tile(m, chat, person, t, compact: people.length > 4)],
        ),
      );
    }

    return SafeArea(
      child: Stack(children: [
        Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Row(children: [
              IconButton(tooltip: t('ছোট করুন', 'Minimise meeting'), icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white), onPressed: () => Navigator.pop(context)),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _info(context, m),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 17))),
                      const SizedBox(width: 4),
                      const Icon(Icons.chevron_right, color: Colors.white54, size: 20),
                    ]),
                  ),
                ),
              ),
              IconButton(
                tooltip: t('অডিও', 'Audio'),
                icon: Icon(outputIcon(m.outputId, speakerOn: m.speakerOn), color: Colors.white),
                onPressed: () => chooseAudioOutput(
                  context,
                  current: m.outputId,
                  speakerOn: m.speakerOn,
                  toggleSpeaker: m.toggleSpeaker,
                  select: m.selectOutput,
                ),
              ),
              IconButton(tooltip: t('ক্যামেরা ঘোরান', 'Switch camera'), icon: const Icon(LucideIcons.switchCamera, color: Colors.white), onPressed: m.camOn ? m.flipCamera : null),
            ]),
          ),
          Expanded(child: stage),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 14),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              _Control(icon: m.micOn ? LucideIcons.mic : LucideIcons.micOff, active: m.micOn, onTap: m.toggleMic, tooltip: m.micOn ? t('মিউট', 'Mute') : t('আনমিউট', 'Unmute')),
              _Control(icon: m.camOn ? LucideIcons.video : LucideIcons.videoOff, active: m.camOn, onTap: m.toggleCam, tooltip: m.camOn ? t('ক্যামেরা বন্ধ', 'Turn off camera') : t('ক্যামেরা চালু', 'Turn on camera')),
              _Control(icon: LucideIcons.hand, active: !m.handRaised, highlight: m.handRaised, onTap: m.raiseHand, tooltip: m.handRaised ? t('হাত নামান', 'Lower hand') : t('হাত তুলুন', 'Raise hand')),
              _Control(
                icon: LucideIcons.messageSquareText,
                active: true,
                badge: m.unreadChat,
                onTap: () => _chat(context, m),
                tooltip: t('চ্যাট', 'Chat'),
              ),
              _Control(
                icon: LucideIcons.ellipsisVertical,
                active: true,
                badge: m.isHost ? waiting.length : 0,
                onTap: () => _more(context, m),
                tooltip: t('আরও', 'More'),
              ),
              _Control(
                icon: LucideIcons.phoneOff,
                active: false,
                danger: true,
                wide: true,
                tooltip: t('বেরিয়ে যান', 'Leave'),
                onTap: () => _hangUp(context, m),
              ),
            ]),
          ),
        ]),
        for (final (i, f) in m.floating.indexed)
          Positioned(
            key: ValueKey(f.at),
            left: 40.0 + (i * 53 % 220),
            bottom: 110,
            child: Text(f.emoji, style: const TextStyle(fontSize: 40)).animate().moveY(begin: 0, end: -320, duration: 2600.ms).fadeOut(delay: 1800.ms, duration: 800.ms),
          ),
        if (m.notice != null)
          Positioned(
            top: 64,
            left: 24,
            right: 24,
            child: GestureDetector(
              onTap: m.notice == 'knock' ? () => _people(context, m) : null,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                child: Text(
                  switch (m.notice) {
                    'muted' => t('হোস্ট আপনাকে মিউট করেছেন', 'The host muted you'),
                    'camera-off' => t('হোস্ট আপনার ক্যামেরা বন্ধ করেছেন', 'The host turned off your camera'),
                    'knock' => t('কেউ যোগ দিতে চাইছেন', 'Someone wants to join'),
                    _ => m.notice!,
                  },
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700),
                ),
              ),
            ).animate().fadeIn().slideY(begin: -0.3, end: 0),
          ),
      ]),
    );
  }

  Future<void> _hangUp(BuildContext context, Meeting m) async {
    final t = context.read<Prefs>().t;
    final p = context.palette;
    final navigator = Navigator.of(context);
    if (m.isHost) {
      final choice = await showModalBottomSheet<String>(
        context: context,
        builder: (sheet) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(leading: const Icon(LucideIcons.logOut), title: Text(t('বেরিয়ে যান', 'Leave')), onTap: () => Navigator.pop(sheet, 'leave')),
            ListTile(leading: Icon(LucideIcons.phoneOff, color: p.danger), title: Text(t('সবার জন্য শেষ করুন', 'End for everyone'), style: TextStyle(color: p.danger)), onTap: () => Navigator.pop(sheet, 'end')),
          ]),
        ),
      );
      if (choice == null) return;
      if (choice == 'end') await m.endForAll();
      if (choice == 'leave') await m.leave();
    } else {
      await m.leave();
    }
    navigator.pop();
  }

  void _more(BuildContext context, Meeting m) {
    final t = context.read<Prefs>().t;
    final prefs = context.read<Prefs>();
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              for (final e in ['💖', '👍', '🎉', '👏', '😂', '😮', '🤔'])
                IconButton(
                  onPressed: () {
                    Navigator.pop(sheet);
                    m.react(e);
                  },
                  icon: Text(e, style: const TextStyle(fontSize: 28)),
                ),
            ]),
          ),
          const Divider(height: 1),
          ListTile(
            leading: Badge(
              isLabelVisible: m.isHost && m.waiting.isNotEmpty,
              label: Text(digits('${m.waiting.length}', prefs)),
              child: const Icon(LucideIcons.users),
            ),
            title: Text(t('লোকজন', 'People')),
            onTap: () {
              Navigator.pop(sheet);
              _people(context, m);
            },
          ),
          ListTile(
            leading: const Icon(LucideIcons.info),
            title: Text(t('মিটিংয়ের তথ্য', 'Meeting details')),
            onTap: () {
              Navigator.pop(sheet);
              _info(context, m);
            },
          ),
          if (m.isHost)
            ListTile(
              leading: const Icon(LucideIcons.micOff),
              title: Text(t('সবাইকে মিউট করুন', 'Mute everyone')),
              onTap: () {
                Navigator.pop(sheet);
                m.muteAll().catchError((Object error) {
                  if (context.mounted) showMessage(context, '$error', error: true);
                });
              },
            ),
        ]),
      ),
    );
  }

  void _info(BuildContext context, Meeting m) {
    final t = context.read<Prefs>().t;
    final link = '${Config.origin}/meet/${m.code}';
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((m.meeting?['title'] as String?)?.isNotEmpty == true ? m.meeting!['title'] as String : m.code, style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: 12),
            SelectableText(link, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, children: [
              FilledButton.icon(
                icon: const Icon(LucideIcons.copy, size: 18),
                label: Text(t('লিংক কপি', 'Copy link')),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: link));
                  Navigator.pop(sheet);
                  showMessage(context, t('লিংক কপি হয়েছে', 'Link copied'));
                },
              ),
              if (m.isHost)
                OutlinedButton.icon(
                  icon: const Icon(LucideIcons.userPlus, size: 18),
                  label: Text(t('আমন্ত্রণ', 'Add people')),
                  onPressed: () {
                    Navigator.pop(sheet);
                    inviteToMeeting(context, m.code);
                  },
                ),
            ]),
          ]),
        ),
      ),
    );
  }

  void _people(BuildContext context, Meeting m) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => ChangeNotifierProvider.value(
        value: m,
        child: Consumer<Meeting>(
          builder: (sheet, m, _) {
            final chat = sheet.watch<Chat>();
            final t = sheet.read<Prefs>().t;
            final p = sheet.palette;
            final admitted = m.participants.where((x) => x['admission'] == 'admitted').toList();
            Future<void> run(Future<void> Function() action) async {
              try {
                await action();
              } catch (error) {
                if (sheet.mounted) showMessage(sheet, '$error', error: true);
              }
            }
            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.75),
                child: ListView(shrinkWrap: true, children: [
                  ListTile(title: Text(t('লোকজন', 'People'), style: Theme.of(sheet).textTheme.titleLarge)),
                  if (m.isHost && m.waiting.isNotEmpty) ...[
                    ListTile(
                      dense: true,
                      title: Text(t('অপেক্ষায়', 'Waiting to join'), style: TextStyle(fontWeight: FontWeight.w800, color: p.subtle)),
                      trailing: m.waiting.length > 1 ? TextButton(onPressed: () => run(m.admitAll), child: Text(t('সবাইকে ঢুকতে দিন', 'Admit all'))) : null,
                    ),
                    for (final w in m.waiting)
                      ListTile(
                        leading: Avatar(name: chat.nameOf(w['userId'] as String), url: chat.profiles[w['userId']]?.avatarUrl, size: 40),
                        title: Text(chat.nameOf(w['userId'] as String), style: const TextStyle(fontWeight: FontWeight.w700)),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(tooltip: t('না', 'Deny'), icon: Icon(LucideIcons.x, color: p.danger), onPressed: () => run(() => m.admit(w['id'] as String, false))),
                          IconButton(tooltip: t('ঢুকতে দিন', 'Admit'), icon: Icon(LucideIcons.check, color: p.success), onPressed: () => run(() => m.admit(w['id'] as String, true))),
                        ]),
                      ),
                    const Divider(),
                  ],
                  ListTile(dense: true, title: Text(t('মিটিংয়ে', 'In the meeting'), style: TextStyle(fontWeight: FontWeight.w800, color: p.subtle))),
                  for (final x in admitted)
                    ListTile(
                      leading: Avatar(
                        name: x['userId'] == chat.me ? (chat.session.user?['displayName'] as String? ?? '') : chat.nameOf(x['userId'] as String),
                        url: x['userId'] == chat.me ? (chat.session.user?['avatarUrl'] as String?) : chat.profiles[x['userId']]?.avatarUrl,
                        size: 40,
                      ),
                      title: Text(chat.nameOf(x['userId'] as String, you: t('আপনি', 'You')), style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: x['role'] == 'host' || x['role'] == 'cohost' ? Text(x['role'] == 'host' ? t('হোস্ট', 'Host') : t('কো-হোস্ট', 'Co-host')) : null,
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (x['handRaisedAt'] != null) const Text('✋', style: TextStyle(fontSize: 20)),
                        if (m.isHost && x['userId'] != chat.me)
                          PopupMenuButton<String>(
                            icon: const Icon(LucideIcons.ellipsisVertical),
                            onSelected: (action) => run(() => m.manage(x['id'] as String, action)),
                            itemBuilder: (_) => [
                              PopupMenuItem(value: 'mute', child: Text(t('মিউট করুন', 'Mute'))),
                              PopupMenuItem(value: 'stop-video', child: Text(t('ক্যামেরা বন্ধ করুন', 'Turn off camera'))),
                              if (x['handRaisedAt'] != null) PopupMenuItem(value: 'lower-hand', child: Text(t('হাত নামান', 'Lower hand'))),
                              if (x['role'] != 'host') PopupMenuItem(value: 'remove', child: Text(t('মিটিং থেকে সরান', 'Remove from meeting'), style: TextStyle(color: p.danger))),
                            ],
                          ),
                      ]),
                    ),
                ]),
              ),
            );
          },
        ),
      ),
    );
  }

  void _chat(BuildContext context, Meeting m) {
    final input = TextEditingController();
    m.openChat(true);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => ChangeNotifierProvider.value(
        value: m,
        child: Consumer<Meeting>(
          builder: (sheet, m, _) {
            final chat = sheet.watch<Chat>();
            final prefs = sheet.read<Prefs>();
            final p = sheet.palette;
            void send() {
              final v = input.text.trim();
              if (v.isEmpty) return;
              m.sendChat(v).catchError((Object error) {
                if (sheet.mounted) showMessage(sheet, '$error', error: true);
              });
              input.clear();
            }
            return Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
              child: SizedBox(
                height: MediaQuery.sizeOf(sheet).height * 0.6,
                child: Column(children: [
                  ListTile(title: Text(prefs.t('মিটিং চ্যাট', 'In-call messages'), style: Theme.of(sheet).textTheme.titleLarge)),
                  Expanded(
                    child: ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: m.messages.length,
                      itemBuilder: (_, i) {
                        final line = m.messages[m.messages.length - 1 - i];
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Text(chat.nameOf(line['userId'] as String, you: prefs.t('আপনি', 'You')), style: TextStyle(fontWeight: FontWeight.w800, color: p.brand)),
                              const SizedBox(width: 8),
                              Text(clock(DateTime.parse(line['createdAt'] as String).toLocal(), prefs), style: TextStyle(fontSize: 12, color: p.subtle)),
                            ]),
                            Text(line['body'] as String),
                          ]),
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextField(
                      controller: input,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => send(),
                      decoration: InputDecoration(
                        hintText: prefs.t('বার্তা', 'Message'),
                        suffixIcon: IconButton(icon: const Icon(LucideIcons.sendHorizontal), onPressed: send),
                      ),
                    ),
                  ),
                ]),
              ),
            );
          },
        ),
      ),
    ).whenComplete(() {
      m.openChat(false);
      input.dispose();
    });
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.participant,
    required this.name,
    required this.avatarName,
    required this.mirror,
    this.avatarUrl,
    this.handRaised = false,
    this.pinned = false,
    this.compact = false,
  });
  final Participant participant;
  final String name;
  final String avatarName;
  final String? avatarUrl;
  final bool mirror;
  final bool handRaised;
  final bool pinned;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final pub = participant.videoTrackPublications.where((pub) => pub.source == TrackSource.camera).firstOrNull;
    final track = pub != null && !pub.muted && pub.track != null && (participant is LocalParticipant || pub.subscribed) ? pub.track as VideoTrack : null;
    final speaking = participant.isSpeaking;
    final muted = !participant.isMicrophoneEnabled();
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: const Color(0xFF26292E),
        borderRadius: BorderRadius.circular(compact ? 16 : 20),
        border: Border.all(color: speaking ? context.palette.brand2 : Colors.transparent, width: 3),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(fit: StackFit.expand, children: [
        if (track != null)
          VideoTrackRenderer(track, fit: VideoViewFit.cover, mirrorMode: mirror ? VideoViewMirrorMode.mirror : VideoViewMirrorMode.off)
        else
          Center(child: Avatar(name: avatarName, url: avatarUrl, size: compact ? 48 : 76)),
        if (handRaised || pinned)
          Positioned(
            top: 8,
            left: 8,
            child: Row(children: [
              if (handRaised)
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: const Text('✋', style: TextStyle(fontSize: 14)),
                ),
              if (pinned) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                  child: const Icon(LucideIcons.pin, size: 14, color: Colors.white),
                ),
              ],
            ]),
          ),
        Positioned(
          left: 8,
          bottom: 8,
          right: 8,
          child: Row(children: [
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(9)),
                child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontSize: compact ? 11.5 : 12.5, fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        ),
        if (muted)
          Positioned(
            top: 8,
            right: 8,
            child: Container(
              padding: const EdgeInsets.all(5),
              decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
              child: const Icon(LucideIcons.micOff, size: 14, color: Colors.white),
            ),
          ),
      ]),
    );
  }
}

class _Control extends StatelessWidget {
  const _Control({
    required this.icon,
    required this.active,
    required this.onTap,
    this.danger = false,
    this.highlight = false,
    this.wide = false,
    this.badge = 0,
    this.tooltip,
  });
  final IconData icon;
  final bool active;
  final bool danger;
  final bool highlight;
  final bool wide;
  final int badge;
  final String? tooltip;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = danger ? p.danger : (highlight ? Palette.fill[1] : (active ? Colors.white12 : Colors.white));
    final button = Material(
      color: color,
      shape: wide ? const StadiumBorder() : const CircleBorder(),
      child: InkWell(
        customBorder: wide ? const StadiumBorder() : const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: wide ? 68 : 50,
          height: 50,
          child: Icon(icon, color: highlight ? Palette.onBrand : (!active && !danger ? Colors.black : Colors.white), size: 22),
        ),
      ),
    );
    final badged = Badge(isLabelVisible: badge > 0, label: Text('$badge'), child: button);
    return tooltip == null ? badged : Tooltip(message: tooltip!, child: badged);
  }
}
