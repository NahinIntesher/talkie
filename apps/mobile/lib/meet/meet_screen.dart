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
import '../call/screen_view.dart';
import 'access_picker.dart';
import 'activities.dart';
import '../call/calls.dart';
import '../chat/models.dart';
import '../core/api.dart';
import '../core/config.dart';
import '../core/prefs.dart';
import '../ui/format.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../screens/chat_picker.dart';
import 'meeting.dart';
import '../screens/empty_state.dart';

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
          .where((m) => m['status'] != 'cancelled').toList(); // Permanent links stay after a session ends.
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

  Future<bool> _sure(String title, String body, String yes) async {
    final t = context.read<Prefs>().t;
    final p = context.palette;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(t('বাতিল', 'Cancel'))),
          TextButton(onPressed: () => Navigator.pop(dialog, true), child: Text(yes, style: TextStyle(color: p.danger, fontWeight: FontWeight.w800))),
        ],
      ),
    );
    return ok == true;
  }

  /// Takes a meeting off my list only; I stay invited and can still walk in with the link.
  Future<void> _hide(Json m) async {
    final t = context.read<Prefs>().t;
    if (!await _sure(t('তালিকা থেকে সরাবেন?', 'Remove from your list?'), t('আমন্ত্রণ থাকবে, লিংক দিয়ে আগের মতোই ঢুকতে পারবেন।', 'You stay invited and can still join with the link.'), t('সরান', 'Remove'))) return;
    try {
      await api.post('/meet/meetings/${m['code']}/hide');
      if (mounted) setState(() => meetings.removeWhere((x) => x['code'] == m['code']));
    } catch (error) {
      if (mounted) showMessage(context, '$error', error: true);
    }
  }

  /// Turns down an invitation: joining later needs the host's say.
  Future<void> declineInvitation(String meetingCode) async {
    final t = context.read<Prefs>().t;
    if (!await _sure(t('আমন্ত্রণ প্রত্যাখ্যান করবেন?', 'Decline this invitation?'), t('পরে ঢুকতে চাইলে হোস্টের অনুমতি লাগবে।', 'To join later, the host will have to let you in.'), t('প্রত্যাখ্যান', 'Decline'))) return;
    try {
      await api.post('/meet/meetings/$meetingCode/invitation/decline');
      setState(() {
        invitations.removeWhere((m) => m['code'] == meetingCode);
        meetings.removeWhere((m) => m['code'] == meetingCode);
      });
    } catch (error) {
      if (mounted) showMessage(context, '$error', error: true);
    }
  }

  Future<void> _delete(Json m) async {
    final t = context.read<Prefs>().t;
    final p = context.palette;
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t('মিটিংটি মুছবেন?', 'Delete this meeting?')),
        content: Text(t('লিংকটি আর কাজ করবে না। মিটিং চলতে থাকলে সবাই বের হয়ে যাবে।', 'The link stops working. If the meeting is on, everyone in it leaves.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(t('বাতিল', 'Cancel'))),
          TextButton(onPressed: () => Navigator.pop(dialog, true), child: Text(t('মুছুন', 'Delete'), style: TextStyle(color: p.danger, fontWeight: FontWeight.w800))),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await api.delete('/meet/meetings/${m['code']}');
      setState(() => meetings.removeWhere((x) => x['code'] == m['code']));
      if (mounted) showMessage(context, t('মিটিং মুছে ফেলা হয়েছে', 'Meeting deleted'));
    } catch (error) {
      if (mounted) showMessage(context, '$error', error: true);
    }
  }

  /// Options for one meeting: the host edits or deletes it, anyone else can take it off their list.
  Future<void> _options(Json m) async {
    final t = context.read<Prefs>().t;
    final p = context.palette;
    final host = m['hostId'] == context.read<Chat>().me;
    final live = m['status'] == 'live';
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) {
        Widget item(String value, IconData icon, String label, {bool danger = false}) => ListTile(
              leading: Icon(icon, color: danger ? p.danger : p.muted),
              title: Text(label, style: TextStyle(fontWeight: FontWeight.w700, color: danger ? p.danger : p.text)),
              onTap: () => Navigator.pop(sheet, value),
            );
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            item('copy', LucideIcons.link, t('লিংক কপি', 'Copy link')),
            item('share', LucideIcons.messageCirclePlus, t('চ্যাটে শেয়ার করুন', 'Share in chat')),
            if (host) item('invite', LucideIcons.userPlus, t('আমন্ত্রণ', 'Invite')),
            if (host) item('edit', LucideIcons.pencil, t('মিটিং এডিট করুন', 'Edit meeting')),
            if (host) item('access', LucideIcons.userCheck, t('কে ঢুকতে পারবে', 'Who can join')),
            if (host) item('delete', LucideIcons.trash2, t('মিটিং মুছুন', 'Delete meeting'), danger: true),
            if (!host) item('leave', LucideIcons.eyeOff, t('আমার তালিকা থেকে সরান', 'Remove from my list'), danger: true),
            const SizedBox(height: 8),
          ]),
        );
      },
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'copy':
        Clipboard.setData(ClipboardData(text: '${Config.origin}/meet/${m['code']}'));
        showMessage(context, t('লিংক কপি হয়েছে', 'Link copied'));
      case 'share':
        await shareMeetingInChat(context, code: m['code'] as String, title: m['title'] as String?);
      case 'invite':
        await invite(m['code'] as String);
      case 'edit':
        await _schedule(editing: m);
      case 'delete':
        await _delete(m);
      case 'access':
        final access = await showAccessSheet(context, code: m['code'] as String, access: m['access'] as String? ?? 'trusted', live: live);
        if (mounted) setState(() => m['access'] = access);
      case 'leave':
        await _hide(m);
    }
  }

  void open(String meetingCode) {
    if (!mounted) return;
    if (context.read<Calls>().phase != null) {
      context.read<Calls>().showCall(false);
      return;
    }
    context.read<MeetingHub>().open(Navigator.of(context), meetingCode).then((_) => load());
  }

  Future<String?> _create({bool instant = false}) async {
    setState(() => busy = true);
    try {
      final r = await api.post('/meet/meetings', {'title': '', 'access': 'trusted', 'instant': instant});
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
    if (choice == 'now') {
      final meetingCode = await _create(instant: true);
      if (meetingCode != null && mounted) open(meetingCode);
      return;
    }
    setState(() => busy = true);
    Json draft;
    try {
      draft = await api.post('/meet/meetings/draft');
    } catch (error) {
      if (mounted) showMessage(context, '$error', error: true);
      return;
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _MeetingLinkDialog(code: draft['code'] as String, token: draft['token'] as String),
    );
    if (mounted) await load();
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
        padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + bottomClearance(sheet)),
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

  /// A meeting with a title, and a start time or none at all. It has no end time: it runs as long as people stay.
  Future<void> _schedule({Json? editing}) async {
    final t = context.read<Prefs>().t;
    final title = TextEditingController(text: editing?['title'] as String? ?? '');
    final oldStart = editing?['scheduledStartAt'] != null ? DateTime.parse(editing!['scheduledStartAt'] as String).toLocal() : null;
    var day = oldStart ?? DateTime.now();
    var time = TimeOfDay.fromDateTime(oldStart ?? DateTime.now().add(const Duration(minutes: 30)));
    var anytime = editing != null && oldStart == null;
    var access = editing?['access'] as String? ?? 'trusted';
    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) {
          final prefs = context.read<Prefs>();
          final p = sheet.palette;
          Widget pick(IconData icon, String label, VoidCallback onTap) => Expanded(
                child: Material(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: onTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      child: Row(children: [
                        Icon(icon, size: 18, color: p.brand),
                        const SizedBox(width: 10),
                        Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                      ]),
                    ),
                  ),
                ),
              );
          final start = DateTime(day.year, day.month, day.day, time.hour, time.minute);
          return Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + bottomClearance(sheet)),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(editing != null ? t('মিটিং এডিট করুন', 'Edit meeting') : t('মিটিংয়ের সময় ঠিক করুন', 'Schedule a meeting'), style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: 16),
              TextField(
                controller: title,
                maxLength: 160,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(hintText: t('শিরোনাম', 'Title'), counterText: ''),
              ),
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: anytime,
                onChanged: (value) => setSheet(() => anytime = value),
                title: Text(t('নির্দিষ্ট সময় নেই', 'No set time'), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(t('আমন্ত্রিতরা যেকোনো সময় ঢুকতে পারবে', 'Invited people can join any time')),
              ),
              if (!anytime) Row(children: [
                pick(LucideIcons.calendar, listTime(start, prefs), () async {
                  final today = DateTime.now();
                  final first = DateTime(today.year, today.month, today.day);
                  final picked = await showDatePicker(context: sheet, initialDate: day.isBefore(first) ? first : day, firstDate: first, lastDate: today.add(const Duration(days: 365)));
                  if (picked != null) setSheet(() => day = picked);
                }),
                const SizedBox(width: 10),
                pick(LucideIcons.clock, clock(start, prefs), () async {
                  final picked = await showTimePicker(context: sheet, initialTime: time);
                  if (picked != null) setSheet(() => time = picked);
                }),
              ]),
              const SizedBox(height: 16),
              AccessPicker(value: access, onChanged: (value) => setSheet(() => access = value)),
              const SizedBox(height: 10),
              GradientButton(label: editing != null ? t('সেভ করুন', 'Save') : t('তৈরি করুন', 'Create'), onPressed: () => Navigator.pop(sheet, true)),
            ]),
          );
        },
      ),
    );
    if (go != true || !mounted) {
      title.dispose();
      return;
    }
    final start = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    setState(() => busy = true);
    try {
      final body = {
        'title': title.text.trim(),
        'access': access,
        // No end time: a meeting lasts as long as people stay in it.
        'scheduledStartAt': anytime ? null : start.toUtc().toIso8601String(),
        'scheduledEndAt': null,
      };
      if (editing != null) {
        await api.patch('/meet/meetings/${editing['code']}', body);
      } else {
        await api.post('/meet/meetings', body);
      }
      await load();
      if (mounted) showMessage(context, editing != null ? t('মিটিং আপডেট হয়েছে', 'Meeting updated') : t('মিটিং তৈরি হয়েছে', 'Meeting scheduled'));
    } catch (error) {
      if (mounted) showMessage(context, '$error', error: true);
    } finally {
      title.dispose();
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<Prefs>();
    final chat = context.watch<Chat>();
    final t = prefs.t;
    final p = context.palette;
    final now = DateTime.now();
    final hosts = [...invitations, ...meetings].map((m) => m['hostId']).whereType<String>();
    if (hosts.isNotEmpty) chat.loadProfiles(hosts);

    DateTime? startOf(Json m) => m['scheduledStartAt'] != null ? DateTime.parse(m['scheduledStartAt'] as String).toLocal() : null;
    // Live first, then by start time; meetings without a time (links) last.
    final ordered = [...meetings]..sort((a, b) {
        final live = (b['status'] == 'live' ? 1 : 0) - (a['status'] == 'live' ? 1 : 0);
        if (live != 0) return live;
        final sa = startOf(a), sb = startOf(b);
        if (sa == null || sb == null) return sa == null ? (sb == null ? 0 : 1) : -1;
        return sa.compareTo(sb);
      });

    String timeLabel(Json m) {
      if (m['status'] == 'live') return t('এখন', 'Now');
      final when = startOf(m);
      if (when == null) return t('লিংক', 'Link');
      final sameDay = when.year == now.year && when.month == now.month && when.day == now.day;
      return sameDay ? clock(when, prefs) : listTime(when, prefs);
    }

    Widget section(String label, {int? count}) => Padding(
          padding: const EdgeInsets.fromLTRB(2, 28, 2, 12),
          child: Row(children: [
            Text(label.toUpperCase(), style: TextStyle(fontSize: 12, letterSpacing: 0.9, fontWeight: FontWeight.w800, color: p.subtle)),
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

    Widget pill(String label, VoidCallback onTap, {Color? color, Color? text}) => SizedBox(
          height: 36,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: color ?? Palette.fill[1],
              foregroundColor: text ?? Palette.onBrand,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: const StadiumBorder(),
              textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
            ),
            onPressed: onTap,
            child: Text(label),
          ),
        );

    Widget iconAction(IconData icon, String tip, VoidCallback onTap) => IconButton.filledTonal(
          tooltip: tip,
          constraints: const BoxConstraints.tightFor(width: 38, height: 38),
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(backgroundColor: p.surface2, foregroundColor: p.muted),
          onPressed: onTap,
          icon: Icon(icon, size: 17),
        );

    // One of the card's actions: equal width, side by side, the label shrinking to fit narrow phones.
    Widget action(IconData icon, String label, VoidCallback onTap, {Color? fill, Color? ink}) => Material(
          color: fill ?? p.surface2,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: SizedBox(
              height: 42,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, size: 16, color: ink ?? p.text),
                    const SizedBox(width: 6),
                    Text(label, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: ink ?? p.text)),
                  ]),
                ),
              ),
            ),
          ),
        );

    // One row of the day's timeline: a slim time column, the line, then the meeting.
    Widget slot(Json m, int index) {
      final live = m['status'] == 'live';
      final mine = m['myRole'] == 'host' || m['myRole'] == 'cohost';
      final when = startOf(m);
      final host = m['hostId'] as String?;
      final count = (m['participantCount'] as num?)?.toInt() ?? 0;
      final sub = live
          ? t('চলছে · ${digits('$count', prefs)} জন', 'Live · $count ${count == 1 ? 'person' : 'people'}')
          : [
              if (when != null) '${listTime(when, prefs)} · ${clock(when, prefs)}' else t('যেকোনো সময় যোগ দিন', 'Join any time'),
              if (host != null && host != chat.me) chat.nameOf(host),
            ].join(' · ');
      return IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            width: 40,
            child: Padding(
              padding: const EdgeInsets.only(top: 22),
              child: Text(timeLabel(m), maxLines: 1, overflow: TextOverflow.fade, softWrap: false,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: live ? p.success : p.subtle)),
            ),
          ),
          SizedBox(
            width: 18,
            child: Stack(alignment: Alignment.topCenter, children: [
              Positioned.fill(child: Center(child: Container(width: 2, color: p.border))),
              Positioned(
                top: 22,
                child: Container(
                  width: 11,
                  height: 11,
                  decoration: BoxDecoration(
                    color: live ? p.success : p.surface3,
                    shape: BoxShape.circle,
                    border: Border.all(color: p.bg, width: 2),
                    boxShadow: live ? [BoxShadow(color: p.success.withValues(alpha: 0.35), blurRadius: 0, spreadRadius: 3)] : null,
                  ),
                ),
              ),
            ]),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Material(
                color: live ? Color.alphaBlend(p.success.withValues(alpha: 0.07), p.surface) : p.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(color: live ? p.success.withValues(alpha: 0.45) : p.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => open(m['code'] as String),
                  onLongPress: () => _options(m),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
                    // The full name on up to two lines, what and when under it, then the actions side by side.
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: live ? p.success : (when != null ? p.brandSoft : p.surface2),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          live ? LucideIcons.video : (when != null ? LucideIcons.calendarClock : LucideIcons.link),
                          size: 20,
                          color: live ? const Color(0xFF04150C) : (when != null ? p.brand : p.muted),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text(_title(m), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, height: 1.25, color: p.text)),
                          const SizedBox(height: 3),
                          Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: live ? p.success : p.subtle, fontWeight: FontWeight.w700, fontSize: 12.5)),
                          if ((m['title'] as String?)?.isNotEmpty == true) ...[
                            const SizedBox(height: 2),
                            Text(m['code'] as String, maxLines: 1, style: TextStyle(color: p.subtle, fontSize: 11.5, fontWeight: FontWeight.w600, letterSpacing: 0.3)),
                          ],
                        ]),
                      ),
                      iconAction(LucideIcons.ellipsisVertical, t('আরও', 'More'), () => _options(m)),
                    ]),
                    const SizedBox(height: 12),
                    Row(children: [
                      if (live) ...[
                        Expanded(child: action(LucideIcons.video, t('যোগ দিন', 'Join'), () => open(m['code'] as String), fill: p.success, ink: const Color(0xFF04150C))),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: action(LucideIcons.link, t('লিংক কপি', 'Copy link'), () {
                          Clipboard.setData(ClipboardData(text: '${Config.origin}/meet/${m['code']}'));
                          showMessage(context, t('লিংক কপি হয়েছে', 'Link copied'));
                        }),
                      ),
                      if (mine) ...[
                        const SizedBox(width: 8),
                        Expanded(child: action(LucideIcons.userPlus, t('আমন্ত্রণ', 'Invite'), () => invite(m['code'] as String))),
                      ],
                    ]),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ).animate().fadeIn(delay: (35 * index).ms, duration: 240.ms).slideY(begin: 0.05, end: 0, curve: Curves.easeOutCubic);
    }

    Widget invitation(Json m) {
      final host = m['hostId'] as String?;
      final live = m['status'] == 'live';
      final when = startOf(m);
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: live ? p.success.withValues(alpha: 0.45) : p.border),
        ),
        child: Row(children: [
          Avatar(name: host == null ? '?' : chat.nameOf(host), url: host == null ? null : chat.profiles[host]?.avatarUrl, size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(_title(m), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              const SizedBox(height: 3),
              Text(
                [if (host != null) chat.nameOf(host), if (live) t('চলছে', 'Live now') else if (when != null) '${listTime(when, prefs)} · ${clock(when, prefs)}'].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: live ? p.success : p.subtle, fontWeight: FontWeight.w700, fontSize: 12.5),
              ),
            ]),
          ),
          const SizedBox(width: 8),
          iconAction(LucideIcons.x, t('প্রত্যাখ্যান', 'Decline'), () => declineInvitation(m['code'] as String)),
          const SizedBox(width: 6),
          pill(live ? t('যোগ দিন', 'Join') : t('গ্রহণ', 'Accept'), () async {
            await acceptInvitation(m['code'] as String);
            if (live) open(m['code'] as String);
          }),
        ]),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: PageTitle(t('মিট', 'Meet')),
        titleSpacing: 20,
      ),
      body: RefreshIndicator(
        color: p.brand,
        onRefresh: load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            // New meeting (with Schedule beside it), then the code field: the two ways in.
            Row(children: [
              Expanded(child: GradientButton(label: t('নতুন মিটিং', 'New meeting'), icon: LucideIcons.video, loading: busy, onPressed: startNow)),
              const SizedBox(width: 10),
              Expanded(child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 54),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  shape: const RoundedRectangleBorder(borderRadius: GradientButton.radius)),
                onPressed: busy ? null : _schedule,
                icon: const Icon(LucideIcons.calendarPlus, size: 17),
                label: Text(t('সময় ঠিক করুন', 'Schedule'), maxLines: 2, overflow: TextOverflow.ellipsis),
              )),
            ]),
            const SizedBox(height: 10),
            Material(
              color: p.surface,
              shape: StadiumBorder(side: BorderSide(color: p.border)),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: _joinSheet,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 6, 6, 6),
                  child: Row(children: [
                    Icon(LucideIcons.keyboard, size: 19, color: p.subtle),
                    const SizedBox(width: 10),
                    Expanded(child: Text(t('কোড বা লিংক লিখুন', 'Enter a code or link'), style: TextStyle(color: p.subtle, fontWeight: FontWeight.w600, fontSize: 14.5))),
                    Container(
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: p.brandSoft, borderRadius: BorderRadius.circular(99)),
                      child: Text(t('যোগ দিন', 'Join'), style: TextStyle(color: p.brand, fontWeight: FontWeight.w800, fontSize: 13.5)),
                    ),
                  ]),
                ),
              ),
            ),
            if (loadFailed)
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: Center(child: TextButton.icon(onPressed: load, icon: const Icon(LucideIcons.refreshCw, size: 16), label: Text(t('আবার লোড করুন', 'Try again')))),
              ),
            if (invitations.isNotEmpty) ...[
              section(t('আমন্ত্রণ', 'Invitations'), count: invitations.length),
              for (final m in invitations) invitation(m),
            ],
            if (ordered.isNotEmpty) ...[
              section(t('মিটিং', 'Meetings'), count: ordered.length),
              for (var i = 0; i < ordered.length; i++) slot(ordered[i], i),
            ],
            if (!loadFailed && invitations.isEmpty && meetings.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 32),
                child: EmptyState(kind: EmptyKind.meet, title: t('কোনো মিটিং নেই', 'No meetings yet')),
              ),
          ],
        ),
      ),
    );
  }
}

class _MeetingLinkDialog extends StatefulWidget {
  const _MeetingLinkDialog({required this.code, required this.token});

  final String code, token;

  @override
  State<_MeetingLinkDialog> createState() => _MeetingLinkDialogState();
}

class _MeetingLinkDialogState extends State<_MeetingLinkDialog> {
  String access = 'trusted';
  final invitees = <String>{};
  bool inviting = false, saving = false, created = false;
  String? status;
  bool failed = false;

  Future<void> create() async {
    if (saving) return;
    setState(() {
      saving = true;
      status = null;
    });
    try {
      await api.post('/meet/meetings', {
        'draftToken': widget.token,
        'access': access,
        'inviteeIds': invitees.toList(),
      });
      if (mounted) setState(() => created = true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        status = '$error';
        failed = true;
      });
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Prefs>().t;
    final p = context.palette;
    final chat = context.watch<Chat>();
    final link = '${Config.origin}/meet/${widget.code}';
    final contacts = inviting ? {
      for (final contact in chat.ordered())
        if (contact.active && contact.peerId != null && contact.peerId != chat.me) contact.peerId!: contact,
    }.values.toList() : const <Conversation>[];

    return PopScope(
      canPop: !saving,
      child: AlertDialog(
        title: Text(created ? t('মিটিং তৈরি হয়েছে', 'Meeting created') : t('আপনার মিটিং লিংক', 'Here’s your meeting link')),
        scrollable: true,
        content: SizedBox(
          width: 380,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(color: p.surface2, borderRadius: BorderRadius.circular(12)),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: SelectableText(link, style: const TextStyle(fontSize: 13)),
                  ),
                ),
              ),
              IconButton(
                tooltip: t('লিংক কপি', 'Copy link'),
                icon: const Icon(LucideIcons.copy, size: 20),
                onPressed: () async {
                  try {
                    await Clipboard.setData(ClipboardData(text: link));
                    if (!mounted) return;
                    setState(() {
                      status = t('লিংক কপি হয়েছে', 'Link copied');
                      failed = false;
                    });
                  } catch (_) {
                    if (!mounted) return;
                    setState(() {
                      status = t('লিংক কপি করা যায়নি', 'Could not copy the link');
                      failed = true;
                    });
                  }
                },
              ),
              TextButton(
                onPressed: saving ? null : () {
                  if (created) {
                    inviteToMeeting(context, widget.code);
                  } else {
                    setState(() => inviting = !inviting);
                  }
                },
                child: Text(t('আমন্ত্রণ', 'Invite')),
              ),
            ]),
            if (inviting && !created) ...[
              const SizedBox(height: 8),
              if (contacts.isEmpty)
                Text(t('কোনো চ্যাট নেই', 'No chats available'), style: TextStyle(color: p.muted))
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 168),
                  child: ListView.builder(
                    shrinkWrap: true,
                    primary: false,
                    itemCount: contacts.length,
                    itemBuilder: (_, index) {
                      final contact = contacts[index];
                      final userId = contact.peerId!;
                      final selected = invitees.contains(userId);
                      return CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: selected,
                        title: Text(chat.titleOf(contact), maxLines: 1, overflow: TextOverflow.ellipsis),
                        secondary: Avatar(name: chat.titleOf(contact), url: chat.avatarOf(contact), size: 32),
                        onChanged: saving || (!selected && invitees.length >= 500) ? null : (enabled) => setState(() {
                          if (enabled == true) {
                            invitees.add(userId);
                          } else {
                            invitees.remove(userId);
                          }
                        }),
                      );
                    },
                  ),
                ),
            ],
            if (!created) ...[
              const SizedBox(height: 16),
              AccessPicker(value: access, compact: true, onChanged: saving ? null : (value) => setState(() => access = value)),
            ],
            if (status != null)
              Semantics(liveRegion: true, child: Text(status!, style: TextStyle(color: failed ? p.danger : p.muted))),
          ]),
        ),
        actions: [
          if (!created)
            TextButton(onPressed: saving ? null : () => Navigator.pop(context), child: Text(t('বাতিল', 'Cancel'))),
          FilledButton(
            onPressed: saving ? null : created ? () => Navigator.pop(context) : create,
            child: Text(created ? t('ঠিক আছে', 'Done') : t('মিটিং তৈরি করুন', 'Create Meeting')),
          ),
        ],
      ),
    );
  }
}

/// Invites someone you chat with to a meeting (it appears under their Meet → Invitations).
Future<void> inviteToMeeting(BuildContext context, String meetingCode) async {
  final chat = context.read<Chat>();
  final t = context.read<Prefs>().t;
  final p = context.palette;
  final contacts = chat.ordered().where((c) => c.peerId != null && c.active).toList();
  // Who is already invited, so the host can take an invitation back from the same list.
  var invited = <String>{};
  try {
    final r = await api.get('/meet/meetings/$meetingCode');
    invited = ((r['meeting'] as Json)['inviteeIds'] as List? ?? const []).cast<String>().toSet();
  } catch (_) {}
  if (!context.mounted) return;
  final userId = await showModalBottomSheet<String>(context: context, isScrollControlled: true, builder: (sheet) =>
    SafeArea(child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.7),
      child: ListView(shrinkWrap: true, children: [
        ListTile(title: Text(t('মিটিংয়ে আমন্ত্রণ', 'Invite to meeting'), style: Theme.of(sheet).textTheme.titleLarge)),
        if (contacts.isEmpty) EmptyState(kind: EmptyKind.people, compact: true, title: t('কোনো চ্যাট নেই', 'No chats available')),
        for (final contact in contacts)
          ListTile(
            leading: Avatar(name: chat.titleOf(contact), url: chat.avatarOf(contact), size: 40),
            title: Text(chat.titleOf(contact), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
            trailing: invited.contains(contact.peerId)
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: p.success.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(99)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(LucideIcons.check, size: 14, color: p.success),
                      const SizedBox(width: 4),
                      Text(t('আমন্ত্রিত', 'Invited'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.success)),
                    ]),
                  )
                : Icon(LucideIcons.userPlus, size: 18, color: p.subtle),
            onTap: () => Navigator.pop(sheet, contact.peerId),
          ),
      ]),
    )));
  if (userId == null || !context.mounted) return;
  try {
    if (invited.contains(userId)) {
      await api.delete('/meet/meetings/$meetingCode/invitees/$userId');
      if (context.mounted) showMessage(context, t('আমন্ত্রণ ফেরত নেওয়া হয়েছে', 'Invitation withdrawn'));
    } else {
      await api.post('/meet/meetings/$meetingCode/invitees', {'userId': userId});
      if (context.mounted) showMessage(context, t('আমন্ত্রণ পাঠানো হয়েছে', 'Invitation sent'));
    }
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
        body = center(LucideIcons.phoneOff, t('মিটিং শেষ হয়েছে', 'The meeting has ended'), action: FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(t('ফিরে যান', 'Back'))));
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
          backgroundColor: Palette.dark.bg,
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
    if (!mounted) return;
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
                Container(color: Palette.dark.surface2),
                if (preview != null && m.camOn)
                  VideoTrackRenderer(preview!, fit: VideoViewFit.contain, mirrorMode: VideoViewMirrorMode.mirror)
                else
                  Center(child: Avatar(name: me, url: chat.session.user?['avatarUrl'] as String?, size: 96)),
                if (m.camOn && preview == null)
                  const Positioned(top: 16, right: 16, child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70))),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 16,
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    _Toggle(on: m.micOn, onIcon: LucideIcons.mic, offIcon: LucideIcons.micOff, onTap: () => unawaited(m.toggleMic())),
                    const SizedBox(width: 18),
                    _Toggle(on: m.camOn, onIcon: LucideIcons.video, offIcon: LucideIcons.videoOff, onTap: () async {
                      await m.toggleCam();
                      await _sync();
                    }),
                  ]),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 20),
          Text(t('যোগ দিতে প্রস্তুত?', 'Ready to join?'), style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          _LobbyPresence(key: ValueKey(m.code), code: m.code),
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
          if (m.error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(
                switch (m.error) {
                  'network' => t('সংযোগ করা যায়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।', 'Couldn’t connect. Check your internet and try again.'),
                  'failed' => t('মিটিংয়ে ঢোকা যায়নি। আবার চেষ্টা করুন।', 'Couldn’t join the meeting. Please try again.'),
                  _ => m.error!,
                },
                textAlign: TextAlign.center, style: TextStyle(color: context.palette.danger))),
          const SizedBox(height: 16),
          GradientButton(
            label: _direct(m, chat.me) ? t('এখনই যোগ দিন', 'Join now') : t('যোগ দিতে অনুরোধ করুন', 'Ask to join'),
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

class _LobbyPresence extends StatefulWidget {
  const _LobbyPresence({super.key, required this.code});
  final String code;

  @override
  State<_LobbyPresence> createState() => _LobbyPresenceState();
}

class _LobbyPresenceState extends State<_LobbyPresence> with WidgetsBindingObserver {
  late final Timer _poll;
  ({int count, List<String> ids})? _presence;
  bool _loading = false;
  bool _unavailable = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _poll = Timer.periodic(const Duration(seconds: 12), (_) => _refresh());
    _refresh();
  }

  Future<void> _refresh() async {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!mounted || _loading || (state != null && state != AppLifecycleState.resumed)) return;
    _loading = true;
    final chat = context.read<Chat>();
    try {
      final result = await api.get('/meet/meetings/${widget.code}/lobby').timeout(const Duration(seconds: 10));
      if (!mounted) return;
      final ids = (result['participantIds'] as List).cast<String>();
      setState(() {
        _presence = (count: result['participantCount'] as int, ids: ids);
        _unavailable = false;
      });
      unawaited(chat.loadProfiles(ids));
    } catch (_) {
      if (mounted) {
        setState(() {
          _presence = null;
          _unavailable = true;
        });
      }
    } finally {
      _loading = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    _poll.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<Prefs>();
    final chat = context.watch<Chat>();
    final t = prefs.t;
    final presence = _presence;
    String number(int n) => MaterialLocalizations.of(context).formatDecimal(n);
    final names = [
      for (final id in presence?.ids ?? const <String>[])
        if (chat.profiles[id] case final Profile profile) profile,
    ];
    final more = (presence?.count ?? 0) - names.length;
    return Semantics(
      liveRegion: true,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (names.isNotEmpty) ...[
          Wrap(alignment: WrapAlignment.center, spacing: 5, children: [
            for (final profile in names) Avatar(name: profile.name, url: profile.avatarUrl, size: 26),
          ]),
          const SizedBox(height: 4),
        ],
        Text(
          switch (presence?.count) {
            null => _unavailable ? t('কারা আছেন দেখা যাচ্ছে না', 'Couldn’t check who’s here') : t('কারা আছেন দেখা হচ্ছে…', 'Checking who’s here…'),
            0 => t('এখনো কেউ মিটিংয়ে যোগ দেননি', 'No one has joined yet'),
            final int count when names.isEmpty => t('${number(count)} জন মিটিংয়ে আছেন', '${number(count)} in the meeting'),
            _ => '${names.map((profile) => profile.name).join(', ')}${more > 0 ? t(' ও আরও ${number(more)} জন', ' and ${number(more)} more') : ''}',
          },
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white70, fontSize: 14, height: 1.3),
        ),
      ]),
    );
  }
}

/// Sends the meeting's link to chats you pick, as a normal message (it opens the meeting from the chat).
Future<void> shareMeetingInChat(BuildContext context, {required String code, String? title}) async {
  final t = context.read<Prefs>().t;
  final chat = context.read<Chat>();
  final link = '${Config.origin}/meet/$code';
  final name = (title ?? '').trim();
  final text = [if (name.isEmpty) t('মিটিংয়ে যোগ দিন', 'Join my meeting') else name, link].join('\n');
  final targets = await pickChats(context, title: t('চ্যাটে শেয়ার করুন', 'Share in chat'), preview: text);
  if (targets == null || targets.isEmpty || !context.mounted) return;
  var failed = 0;
  for (final c in targets) {
    try {
      await chat.sendText(c.id, text);
    } catch (_) {
      failed++;
    }
  }
  if (!context.mounted) return;
  showMessage(
    context,
    failed == 0
        ? (targets.length == 1 ? t('${chat.titleOf(targets.single, you: t('আপনি', 'You'))}-কে পাঠানো হয়েছে', 'Sent to ${chat.titleOf(targets.single, you: 'You')}') : t('${targets.length}টি চ্যাটে পাঠানো হয়েছে', 'Sent to ${targets.length} chats'))
        : t('সব চ্যাটে পাঠানো যায়নি', 'Couldn’t send to every chat'),
    error: failed > 0,
  );
}

/// Hosts, invited people and anyone on an open link go straight in; everyone else asks first.
bool _direct(Meeting m, String? me) {
  final meeting = m.meeting;
  if (meeting == null) return true;
  if (meeting['myRole'] != null && meeting['myRole'] != 'participant') return true;
  final locked = (meeting['controls'] as Map?)?['locked'] == true;
  final invited = me != null && ((meeting['inviteeIds'] as List?)?.contains(me) ?? false);
  return !locked && (meeting['access'] == 'open' || invited);
}

class _Toggle extends StatelessWidget {
  const _Toggle({required this.on, required this.onIcon, required this.offIcon, required this.onTap});
  final bool on;
  final IconData onIcon;
  final IconData offIcon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: on ? Colors.black45 : context.palette.danger,
        border: Border.all(color: on ? Colors.white38 : Colors.transparent),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: SizedBox(
            width: 56,
            height: 56,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 140),
              transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
              child: Icon(on ? onIcon : offIcon, key: ValueKey(on), color: Colors.white),
            ),
          ),
        ),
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
  String? pinnedShare;
  bool selfDragging = false;
  Offset? selfOffset;

  String _name(Participant person, Chat chat, String Function(String, String) t) =>
      person is LocalParticipant ? t('আপনি', 'You') : chat.nameOf(person.identity);

  String _avatarName(Participant person, Chat chat) =>
      person is LocalParticipant ? (chat.session.user?['displayName'] as String? ?? '') : chat.nameOf(person.identity);

  String? _avatarUrl(Participant person, Chat chat) =>
      person is LocalParticipant ? (chat.session.user?['avatarUrl'] as String?) : chat.profiles[person.identity]?.avatarUrl;

  bool _handUp(Meeting m, Participant person) =>
      m.participants.any((p) => p['userId'] == person.identity && p['admission'] == 'admitted' && p['handRaisedAt'] != null);

  /// One person's options as a card, like Google Meet: who they are (photo, name, role, mic,
  /// camera, hand) and what you can do, as big tiles. Everyone can pin; hosts also manage.
  Future<void> _personOptions(Meeting m, Chat chat, String identity, String Function(String, String) t) async {
    HapticFeedback.selectionClick();
    final room = m.room;
    final Participant? person = room == null ? null : (room.localParticipant?.identity == identity ? room.localParticipant : room.remoteParticipants.values.where((r) => r.identity == identity).firstOrNull);
    final me = identity == chat.me;
    final record = m.participants.where((x) => x['userId'] == identity && x['admission'] == 'admitted').firstOrNull;
    final role = record?['role'] as String?;
    final host = m.isHost && !me && record != null && role != 'host';
    final owner = m.meeting?['myRole'] == 'host';
    final isPinned = pinned == identity;
    final micOn = person?.isMicrophoneEnabled() ?? false;
    final camOn = person?.isCameraEnabled() ?? false;
    final name = me ? t('আপনি', 'You') : chat.nameOf(identity);
    Future<void> run(Future<void> Function() action) async {
      try {
        await action();
      } catch (error) {
        if (mounted) showMessage(context, '$error', error: true);
      }
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) {
        final p = sheet.palette;
        Widget chip(IconData? icon, String label, Color bg, Color fg) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[Icon(icon, size: 13, color: fg), const SizedBox(width: 4)],
                Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: 12)),
              ]),
            );
        Widget tile(IconData icon, String label, Color tone, VoidCallback onTap) => Material(
              color: p.surface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: p.border)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  Navigator.pop(sheet);
                  onTap();
                },
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: tone.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
                      child: Icon(icon, size: 20, color: tone),
                    ),
                    Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, height: 1.2, color: p.text)),
                  ]),
                ),
              ),
            );
        final tiles = [
          tile(isPinned ? LucideIcons.pinOff : LucideIcons.pin, isPinned ? t('পিন সরান', 'Unpin') : t('আমার জন্য পিন করুন', 'Pin for me'), const Color(0xFF0EA5E9),
              () => setState(() => pinned = isPinned ? null : identity)),
          if (host && micOn) tile(LucideIcons.micOff, t('মিউট করুন', 'Mute'), const Color(0xFFF59E0B), () => run(() => m.manage(record['id'] as String, 'mute'))),
          if (host && camOn) tile(LucideIcons.videoOff, t('ক্যামেরা বন্ধ করুন', 'Turn off camera'), const Color(0xFF8B5CF6), () => run(() => m.manage(record['id'] as String, 'stop-video'))),
          if (host && record['handRaisedAt'] != null) tile(LucideIcons.hand, t('হাত নামান', 'Lower hand'), const Color(0xFFF97316), () => run(() => m.manage(record['id'] as String, 'lower-hand'))),
          if (host && owner)
            tile(LucideIcons.shieldCheck, role == 'cohost' ? t('কো-হোস্ট থেকে সরান', 'Remove co-host') : t('কো-হোস্ট বানান', 'Make co-host'), const Color(0xFF10B981),
                () => run(() => m.setCohost(identity, role != 'cohost'))),
        ];
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: p.surface2, borderRadius: BorderRadius.circular(22)),
                child: Row(children: [
                  Avatar(
                    name: me ? (chat.session.user?['displayName'] as String? ?? '') : chat.nameOf(identity),
                    url: me ? (chat.session.user?['avatarUrl'] as String?) : chat.profiles[identity]?.avatarUrl,
                    size: 58,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: p.text)),
                      const SizedBox(height: 6),
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        if (role == 'host' || role == 'cohost') chip(null, role == 'host' ? t('হোস্ট', 'Host') : t('কো-হোস্ট', 'Co-host'), p.brandSoft, p.brand),
                        chip(micOn ? LucideIcons.mic : LucideIcons.micOff, t('মাইক', 'Mic'), micOn ? p.success.withValues(alpha: 0.14) : p.surface3, micOn ? p.success : p.muted),
                        chip(camOn ? LucideIcons.video : LucideIcons.videoOff, t('ক্যামেরা', 'Camera'), camOn ? p.success.withValues(alpha: 0.14) : p.surface3, camOn ? p.success : p.muted),
                        if (record?['handRaisedAt'] != null) chip(null, '✋', const Color(0x26F59E0B), const Color(0xFFD97706)),
                      ]),
                    ]),
                  ),
                ]),
              ),
              const SizedBox(height: 12),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.55,
                children: tiles,
              ),
              if (host) ...[
                const SizedBox(height: 10),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: p.danger.withValues(alpha: 0.12),
                    foregroundColor: p.danger,
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  icon: const Icon(LucideIcons.userMinus, size: 19),
                  label: Text(t('মিটিং থেকে সরান', 'Remove from meeting')),
                  onPressed: () {
                    Navigator.pop(sheet);
                    run(() => m.manage(record['id'] as String, 'remove'));
                  },
                ),
              ],
            ]),
          ),
        );
      },
    );
  }

  /// Everyone in equal tiles, as big as the screen allows. Tiles may be anywhere from 16:9 to 3:4,
  /// so on a phone held upright cameras fill the space instead of thin, cropped strips.
  Widget _grid(Meeting m, Chat chat, List<Participant> people, String Function(String, String) t, {EdgeInsets padding = const EdgeInsets.all(8)}) =>
      LayoutBuilder(builder: (context, box) {
        const gap = 8.0;
        final width = (box.maxWidth - padding.horizontal).clamp(0.0, double.infinity);
        final height = (box.maxHeight - padding.vertical).clamp(0.0, double.infinity);
        final count = people.isEmpty ? 1 : people.length;
        final cameraRatios = people.map((person) {
          final camera = person.videoTrackPublications.where((pub) => pub.source == TrackSource.camera && !pub.muted).firstOrNull;
          final dims = camera?.dimensions;
          return dims != null && dims.width > 0 && dims.height > 0 ? dims.width / dims.height : null;
        }).toList();
        final minRatio = width < height || cameraRatios.any((ratio) => ratio != null && ratio < 1) ? 9 / 16 : 3 / 4;
        var best = (w: 0.0, h: 0.0);
        var bestArea = 0.0;
        for (var columns = 1; columns <= count; columns++) {
          final rows = (count / columns).ceil();
          final cellW = (width - gap * (columns - 1)) / columns;
          final cellH = (height - gap * (rows - 1)) / rows;
          if (cellW <= 0 || cellH <= 0) continue;
          final ratio = (cellW / cellH).clamp(minRatio, 16 / 9);
          final w = cellW < cellH * ratio ? cellW : cellH * ratio;
          final h = w / ratio;
          final area = cameraRatios.fold(0.0, (sum, cameraRatio) {
            if (cameraRatio == null) return sum + w * h;
            final visibleWidth = w < h * cameraRatio ? w : h * cameraRatio;
            return sum + visibleWidth * visibleWidth / cameraRatio;
          });
          if (area > bestArea) {
            bestArea = area;
            best = (w: w, h: h);
          }
        }
        // Very many people: keep tiles usable and let the grid scroll.
        final minimum = width < 400 ? 132.0 : 160.0;
        final needsScroll = best.w < minimum || best.h < 92;
        final columns = ((width + gap) / (minimum + gap)).floor().clamp(1, count);
        final w = needsScroll ? (width - gap * (columns - 1)) / columns : best.w;
        final h = needsScroll ? w / (minRatio < 3 / 4 ? 0.9 : 1.35) : best.h;
        if (needsScroll && w > 0 && h > 0) {
          return GridView.builder(
            padding: padding,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: gap,
              mainAxisSpacing: gap,
              mainAxisExtent: h,
            ),
            itemCount: people.length,
            itemBuilder: (_, index) {
              final person = people[index];
              return KeyedSubtree(key: ValueKey(person.identity), child: _tile(m, chat, person, t, compact: w < 220));
            },
          );
        }
        return SingleChildScrollView(
          padding: padding,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height),
            child: Center(
              child: Wrap(
                spacing: gap,
                runSpacing: gap,
                alignment: WrapAlignment.center,
                children: [for (final p in people) SizedBox(key: ValueKey(p.identity), width: w, height: h, child: _tile(m, chat, p, t, compact: w < 220))],
              ),
            ),
          ),
        );
      });

  /// Your own picture in a corner you can drag, like Meet and WhatsApp.
  Widget _selfCorner(Meeting m, Chat chat, Participant local, String Function(String, String) t, BoxConstraints box) {
    const w = 104.0, h = 148.0;
    final maxX = box.maxWidth - w - 14;
    final maxY = box.maxHeight - h - 14;
    final pos = selfOffset ?? Offset(maxX, maxY);
    final visible = Offset(pos.dx.clamp(14.0, maxX < 14 ? 14.0 : maxX), pos.dy.clamp(14.0, maxY < 14 ? 14.0 : maxY));
    return AnimatedPositioned(
      duration: selfDragging ? Duration.zero : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      left: visible.dx,
      top: visible.dy,
      width: w,
      height: h,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => setState(() => selfDragging = true),
        onPanUpdate: (event) => setState(() => selfOffset = visible + event.delta),
        // Let go and it settles at the nearer side.
        onPanEnd: (_) => setState(() {
          selfDragging = false;
          selfOffset = Offset(visible.dx + w / 2 < box.maxWidth / 2 ? 14 : maxX, visible.dy);
        }),
        child: Material(elevation: 8, borderRadius: BorderRadius.circular(16), clipBehavior: Clip.antiAlias, child: _tile(m, chat, local, t, compact: true)),
      ),
    );
  }

  /// Screen shares open sideways. A camera keeps the phone's current orientation.
  Future<void> _fullScreen(BuildContext context, Meeting meeting, TrackPublication screen) async {
    final navigator = Navigator.of(context);
    final camera = screen.source == TrackSource.camera;
    try {
      if (!camera) await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      if (!context.mounted) return;
      await navigator.push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (page) => ListenableBuilder(listenable: meeting, builder: (_, _) {
        if (meeting.phase != MeetPhase.inRoom || screen.track == null || screen.muted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (page.mounted && ModalRoute.of(page)?.isCurrent == true) Navigator.pop(page);
          });
        }
        final track = screen.track;
        return Scaffold(
        backgroundColor: Colors.black,
        body: Stack(children: [
          Positioned.fill(child: camera && track is VideoTrack
              ? VideoTrackRenderer(track, fit: VideoViewFit.contain,
                  mirrorMode: track is LocalVideoTrack && meeting.frontCamera ? VideoViewMirrorMode.mirror : VideoViewMirrorMode.off)
              : SharedScreenView(publication: screen)),
          Positioned(
            top: 12,
            right: 12,
            child: SafeArea(
              child: Material(
                color: Colors.black54,
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: page.read<Prefs>().t('পুরো স্ক্রিন থেকে বের হন', 'Exit full screen'),
                  icon: const Icon(LucideIcons.minimize2, color: Colors.white),
                  onPressed: () => Navigator.pop(page),
                ),
              ),
            ),
          ),
        ]),
        );
      }),
      ));
    } finally {
      if (!camera) await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
  }

  Widget _shareTile(BuildContext context, Meeting meeting, TrackPublication screen, String name, String Function(String, String) t) {
    final pinned = pinnedShare == screen.sid;
    final pinLabel = pinned ? t('পিন সরান', 'Unpin') : t('শুধু আমার জন্য পিন করুন', 'Pin for me');
    final fullLabel = t('পুরো স্ক্রিন', 'Full screen');
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: ColoredBox(
        color: Colors.black,
        child: Stack(fit: StackFit.expand, children: [
          SharedScreenView(publication: screen, onDoubleTap: () => _fullScreen(context, meeting, screen)),
          Positioned(
            top: 6,
            right: 6,
            child: Material(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(24),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(tooltip: pinLabel, isSelected: pinned, icon: const Icon(LucideIcons.pin, size: 17, color: Colors.white),
                  onPressed: () => setState(() => pinnedShare = pinned ? null : screen.sid)),
                IconButton(tooltip: fullLabel, icon: const Icon(LucideIcons.maximize2, size: 17, color: Colors.white),
                  onPressed: () => _fullScreen(context, meeting, screen)),
              ]),
            ),
          ),
          Positioned(
            left: 8, right: 8, bottom: 6,
            child: Align(alignment: Alignment.centerLeft, child: DecoratedBox(
              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700))),
            )),
          ),
        ]),
      ),
    );
  }

  Widget _tile(Meeting m, Chat chat, Participant person, String Function(String, String) t, {bool compact = false}) => GestureDetector(
        onLongPress: () => _personOptions(m, chat, person.identity, t),
        onDoubleTap: () {
          final camera = person.videoTrackPublications.where((pub) => pub.source == TrackSource.camera && !pub.muted && pub.track != null).firstOrNull;
          if (camera == null) {
            setState(() => pinned = pinned == person.identity ? null : person.identity);
          } else {
            _fullScreen(context, m, camera);
          }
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
    final shares = [
      for (final person in people)
        for (final pub in person.videoTrackPublications)
          if (pub.source == TrackSource.screenShareVideo && !pub.muted && pub.track != null) (person, pub),
    ];
    if (!shares.any((share) => share.$2.sid == pinnedShare)) pinnedShare = null;
    final primaryShare = shares.where((share) => share.$2.sid == pinnedShare).firstOrNull ?? shares.firstOrNull;
    if (pinned != null && !people.any((p) => p.identity == pinned)) pinned = null;
    // The pinned person may have left already: then nobody is in focus.
    final focus = pinned == null ? null : people.where((p) => p.identity == pinned).firstOrNull;
    final waiting = m.waiting;
    final title = (m.meeting?['title'] as String?)?.isNotEmpty == true ? m.meeting!['title'] as String : m.code;

    // Speaker for spotlight and sidebar: whoever is talking, else the first other person.
    final speaker = room.activeSpeakers.where((p) => p is! LocalParticipant).firstOrNull ?? remotes.firstOrNull ?? local;
    // "Hide tiles without video" keeps your own tile and anyone pinned.
    final eligible = [
      for (final p in people)
        if (!m.hideNoVideo || p is LocalParticipant || p.identity == pinned || p.isCameraEnabled()) p,
    ];
    final shown = eligible.take(m.tiles).toList();
    final overflow = eligible.length - shown.length;

    Widget stage;
    if (primaryShare != null) {
      final (presenter, screen) = primaryShare;
      final dims = screen.dimensions;
      final ratio = dims != null && dims.width > 0 && dims.height > 0 ? dims.width / dims.height : 16 / 9;
      stage = LayoutBuilder(builder: (context, box) {
        final landscape = box.maxWidth > box.maxHeight;
        final shared = _shareTile(context, m, screen, _name(presenter, chat, t), t);
        final otherShares = shares.where((share) => share.$2.sid != screen.sid);
        final secondary = [
          for (final (person, publication) in otherShares)
            _shareTile(context, m, publication, _name(person, chat, t), t),
        ];
        if (landscape) {
          final strip = ListView.separated(
            padding: EdgeInsets.zero,
            itemCount: secondary.length + shown.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) => SizedBox(height: 110, child: i < secondary.length ? secondary[i] : _tile(m, chat, shown[i - secondary.length], t, compact: true)),
          );
          return Padding(
            padding: const EdgeInsets.all(8),
            child: Row(children: [Expanded(child: shared), const SizedBox(width: 8), SizedBox(width: 180, child: strip)]),
          );
        }
        final screenHeight = (box.maxWidth - 16) / ratio;
        return Padding(
          padding: const EdgeInsets.all(8),
          child: Column(children: [
            SizedBox(height: screenHeight.clamp(0.0, box.maxHeight * (secondary.isEmpty ? 0.6 : 0.48)), width: double.infinity, child: shared),
            if (secondary.isNotEmpty)
              SizedBox(height: (box.maxHeight * 0.24).clamp(0.0, 112.0), child: ListView.separated(
                padding: const EdgeInsets.only(top: 8),
                scrollDirection: Axis.horizontal,
                itemCount: secondary.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) => SizedBox(width: 160, child: secondary[i]),
              )),
            const SizedBox(height: 8),
            Expanded(child: _grid(m, chat, shown, t, padding: EdgeInsets.zero)),
          ]),
        );
      });
    } else if (focus != null || m.layout == 'spotlight' || (m.layout == 'sidebar' && people.length > 1)) {
      final main = focus ?? speaker!;
      final others = shown.where((p) => p != main).toList();
      stage = LayoutBuilder(builder: (context, box) {
        final landscape = box.maxWidth > box.maxHeight;
        final big = Padding(padding: const EdgeInsets.all(8), child: _tile(m, chat, main, t));
        if (m.layout != 'sidebar' || others.isEmpty) {
          // Spotlight or a pinned person: them large, yourself in a corner you can drag.
          return Stack(children: [
            Positioned.fill(child: big),
            if (main is! LocalParticipant && local != null) _selfCorner(m, chat, local, t, box),
          ]);
        }
        final strip = ListView.separated(
          scrollDirection: landscape ? Axis.vertical : Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          itemCount: others.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8, height: 8),
          itemBuilder: (context, i) => SizedBox(
            width: landscape ? null : 112,
            height: landscape ? 100 : null,
            child: _tile(m, chat, others[i], t, compact: true),
          ),
        );
        return landscape
            ? Row(children: [Expanded(child: big), SizedBox(width: 170, child: Padding(padding: const EdgeInsets.only(top: 8), child: strip))])
            : Column(children: [Expanded(child: big), SizedBox(height: 150, child: strip)]);
      });
    } else if (m.layout == 'auto' && remotes.length == 1 && local != null && !m.hideNoVideo) {
      // Two people, like Meet and WhatsApp on a phone: the other person fills the screen, you float in a corner.
      stage = LayoutBuilder(builder: (context, box) => Stack(children: [
            Positioned.fill(child: Padding(padding: const EdgeInsets.all(8), child: _tile(m, chat, remotes.first, t))),
            _selfCorner(m, chat, local, t, box),
          ]));
    } else {
      stage = _grid(m, chat, shown, t);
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
          if (overflow > 0 && (m.layout == 'auto' || m.layout == 'tiled') && focus == null)
            TextButton.icon(
              onPressed: () => _people(context, m),
              icon: const Icon(LucideIcons.users, size: 16, color: Colors.white70),
              label: Text(t('আরও ${digits('$overflow', prefs)} জন', '$overflow more people'), style: const TextStyle(color: Colors.white)),
            ),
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
        // Like Google Meet: the host sees who is asking to join right away, and can let them in from here.
        if (m.isHost && waiting.isNotEmpty)
          Positioned(
            top: m.notice != null && m.notice != 'knock' ? 124 : 64,
            left: 16,
            right: 16,
            child: Material(
              color: Colors.white,
              elevation: 10,
              borderRadius: BorderRadius.circular(18),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                child: Row(children: [
                  Avatar(name: chat.nameOf(waiting.first['userId'] as String), url: chat.profiles[waiting.first['userId']]?.avatarUrl, size: 38),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      waiting.length == 1
                          ? t('${chat.nameOf(waiting.first['userId'] as String)} যোগ দিতে চান', '${chat.nameOf(waiting.first['userId'] as String)} wants to join')
                          : t('${digits('${waiting.length}', context.read<Prefs>())} জন যোগ দিতে চান', '${waiting.length} people want to join'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700),
                    ),
                  ),
                  TextButton(onPressed: () => _people(context, m), child: Text(t('দেখুন', 'View'))),
                  FilledButton(
                    onPressed: () async {
                      try {
                        if (waiting.length == 1) {
                          await m.admit(waiting.first['id'] as String, true);
                        } else {
                          await m.admitAll();
                        }
                      } catch (_) {}
                    },
                    child: Text(waiting.length == 1 ? t('ঢুকতে দিন', 'Admit') : t('সবাই', 'Admit all')),
                  ),
                ]),
              ),
            ).animate().fadeIn().slideY(begin: -0.3, end: 0),
          ),
        if (m.notice != null && m.notice != 'knock')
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
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (m.isHost) {
      var confirmingEnd = false;
      final choice = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (sheet) => StatefulBuilder(
          builder: (_, setSheet) => SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Expanded(child: Text(
                    confirmingEnd ? t('সবার জন্য মিটিং শেষ করবেন?', 'End meeting for everyone?') : t('মিটিং ছেড়ে যাবেন?', 'Leave meeting?'),
                    style: Theme.of(sheet).textTheme.titleLarge,
                  )),
                  IconButton(
                    tooltip: t('বন্ধ করুন', 'Close'),
                    onPressed: () => Navigator.pop(sheet),
                    icon: const Icon(LucideIcons.x),
                  ),
                ]),
                if (!confirmingEnd)
                  Text(t(
                    'সবার জন্য মিটিং শেষ করতে না চাইলে শুধু কল ছেড়ে যেতে পারেন।',
                    "You can just leave the call if you don't want to end it for everyone else",
                  ), style: TextStyle(color: p.muted)),
                const SizedBox(height: 14),
                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  tileColor: p.surface2,
                  leading: Icon(confirmingEnd ? LucideIcons.arrowLeft : LucideIcons.logOut),
                  title: Text(confirmingEnd ? t('ফিরে যান', 'Go back') : t('শুধু মিটিং ছেড়ে যান', 'Just leave the meeting')),
                  onTap: confirmingEnd ? () => setSheet(() => confirmingEnd = false) : () => Navigator.pop(sheet, 'leave'),
                ),
                const SizedBox(height: 8),
                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  tileColor: p.danger.withValues(alpha: .12),
                  leading: Icon(LucideIcons.phoneOff, color: p.danger),
                  title: Text(t('সবার জন্য মিটিং শেষ করুন', 'End meeting for everyone'), style: TextStyle(color: p.danger)),
                  onTap: confirmingEnd ? () => Navigator.pop(sheet, 'end') : () => setSheet(() => confirmingEnd = true),
                ),
              ]),
            ),
          ),
        ),
      );
      if (choice == null || !context.mounted) return;
      // Close the room screen first: no one should be left looking at a disconnected (black) call while it ends.
      navigator.pop();
      if (choice == 'end') {
        try {
          await m.endForAll();
          messenger?.showSnackBar(SnackBar(content: Text(t('সবার জন্য মিটিং শেষ করা হয়েছে', 'Meeting ended for everyone'))));
        } catch (error) {
          await m.leave();
          messenger?.showSnackBar(SnackBar(content: Text('$error')));
        }
      } else {
        await m.leave();
      }
    } else {
      navigator.pop();
      await m.leave();
    }
  }

  /// Google Meet's "Adjust view": four layouts with a small picture of each, how many tiles, and
  /// whether to hide people without video. Remembered on this phone.
  void _layoutSheet(BuildContext context, Meeting m) {
    final t = context.read<Prefs>().t;
    final prefs = context.read<Prefs>();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => ChangeNotifierProvider.value(
        value: m,
        child: Consumer<Meeting>(builder: (sheet, m, _) {
          final p = sheet.palette;
          final options = [
            ('auto', t('অটো', 'Auto'), t('আপনার জন্য সবচেয়ে ভালো ভিউ', 'Picks the best view for you')),
            ('tiled', t('টাইল', 'Tiled'), t('সবাই সমান টাইলে', 'Everyone in equal tiles')),
            ('spotlight', t('স্পটলাইট', 'Spotlight'), t('শুধু যিনি কথা বলছেন বা পিন করা', 'Only the speaker or pinned person')),
            ('sidebar', t('সাইডবার', 'Sidebar'), t('বক্তা বড়, বাকিরা পাশে', 'Speaker large, others beside')),
          ];
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                Text(t('ভিউ বদলান', 'Adjust view'), style: Theme.of(sheet).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 14),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.98,
                  children: [
                    for (final (id, name, note) in options)
                      InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          m.setView(layout: id);
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            color: m.layout == id ? p.brandSoft : null,
                            border: Border.all(color: m.layout == id ? p.brand : p.border, width: 2),
                          ),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            AspectRatio(aspectRatio: 16 / 9, child: _LayoutPicture(layout: id)),
                            const SizedBox(height: 8),
                            Row(children: [
                              Expanded(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w800))),
                              if (m.layout == id) Icon(LucideIcons.check, size: 18, color: p.brand),
                            ]),
                            const SizedBox(height: 2),
                            Text(note, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.subtle, fontWeight: FontWeight.w600)),
                          ]),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(children: [
                  Expanded(child: Text(t('টাইল', 'Tiles'), style: const TextStyle(fontWeight: FontWeight.w800))),
                  Text(digits('${m.tiles}', prefs), style: TextStyle(fontWeight: FontWeight.w800, color: p.brand)),
                ]),
                Text(t('একসাথে সর্বোচ্চ কতজন দেখাবে', 'Most people shown at once'), style: TextStyle(fontSize: 12, color: p.subtle, fontWeight: FontWeight.w600)),
                Slider(value: m.tiles.toDouble(), min: 2, max: 49, divisions: 47, onChanged: (v) => m.setView(tiles: v.round())),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(t('ভিডিও ছাড়া টাইল লুকান', 'Hide tiles without video'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  value: m.hideNoVideo,
                  onChanged: (v) => m.setView(hideNoVideo: v),
                ),
                const SizedBox(height: 6),
                FilledButton(onPressed: () => Navigator.pop(sheet), child: Text(t('হয়ে গেছে', 'Done'))),
              ]),
            ),
          );
        }),
      ),
    );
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
            leading: const Icon(LucideIcons.monitorUp),
            title: Text(m.screenOn ? t('অন্য কিছু শেয়ার করুন', 'Present something else') : t('স্ক্রিন শেয়ার করুন', 'Share screen')),
            enabled: !m.screenChanging,
            onTap: m.screenChanging ? null : () {
              Navigator.pop(sheet);
              _changePresentation(context, m, enable: true, replace: m.screenOn);
            },
          ),
          if (m.screenOn)
            ListTile(
              leading: Icon(LucideIcons.monitorX, color: context.palette.danger),
              title: Text(t('স্ক্রিন শেয়ার বন্ধ করুন', 'Stop sharing')),
              enabled: !m.screenChanging,
              onTap: m.screenChanging ? null : () {
                Navigator.pop(sheet);
                _changePresentation(context, m, enable: false);
              },
            ),
          ListTile(
            leading: const Icon(LucideIcons.layoutGrid),
            title: Text(t('লেআউট বদলান', 'Change layout')),
            onTap: () {
              Navigator.pop(sheet);
              _layoutSheet(context, m);
            },
          ),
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
            leading: const Icon(LucideIcons.shapes),
            title: Text(t('অ্যাক্টিভিটি: পোল আর প্রশ্নোত্তর', 'Activities: polls and Q&A')),
            onTap: () {
              Navigator.pop(sheet);
              showActivities(context, m);
            },
          ),
          if (m.isHost)
            ListTile(
              leading: const Icon(LucideIcons.shieldCheck),
              title: Text(t('হোস্ট কন্ট্রোল', 'Host controls')),
              onTap: () {
                Navigator.pop(sheet);
                showHostControls(context, m);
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
              leading: const Icon(LucideIcons.userCheck),
              title: Text(t('কে ঢুকতে পারবে', 'Who can join')),
              onTap: () async {
                Navigator.pop(sheet);
                final access = await showAccessSheet(context, code: m.code, access: m.meeting?['access'] as String? ?? 'trusted', live: true);
                m.meeting?['access'] = access;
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
              OutlinedButton.icon(
                icon: const Icon(LucideIcons.messageCirclePlus, size: 18),
                label: Text(t('চ্যাটে শেয়ার', 'Share in chat')),
                onPressed: () {
                  Navigator.pop(sheet);
                  shareMeetingInChat(context, code: m.code, title: m.meeting?['title'] as String?);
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

  Future<void> _changePresentation(BuildContext context, Meeting m, {required bool enable, bool replace = false}) async {
    final t = context.read<Prefs>().t;
    if (m.screenOn && (!enable || replace)) {
      final confirmed = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
        title: Text(replace ? t('অন্য কিছু শেয়ার করুন', 'Present something else') : t('স্ক্রিন শেয়ার বন্ধ করবেন?', 'Stop sharing your screen?')),
        content: replace ? Text(t('Android-এ নতুন স্ক্রিন বেছে নেওয়ার আগে বর্তমান শেয়ার বন্ধ হবে।', 'Android ends the current share before opening the picker.')) : null,
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(t('বাতিল', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(replace ? t('বেছে নিন', 'Choose what to share') : t('শেয়ার বন্ধ করুন', 'Stop sharing'))),
        ],
      ));
      if (confirmed != true || !context.mounted) return;
    }
    final error = await m.changeScreenShare(enable: enable, replace: replace);
    if (error != null && context.mounted) {
      showMessage(context, enable ? t('স্ক্রিন শেয়ার শুরু করা যায়নি', 'Couldn’t start screen sharing')
          : t('স্ক্রিন শেয়ার বন্ধ করা যায়নি', 'Couldn’t stop screen sharing'), error: true);
    }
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
                        IconButton(
                          tooltip: t('আরও', 'More'),
                          icon: const Icon(LucideIcons.ellipsisVertical),
                          onPressed: () {
                            Navigator.pop(context);
                            _personOptions(m, chat, x['userId'] as String, t);
                          },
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
              padding: EdgeInsets.only(bottom: bottomClearance(sheet)),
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
        color: Palette.dark.surface2,
        borderRadius: BorderRadius.circular(compact ? 16 : 20),
        border: Border.all(color: speaking ? context.palette.brand2 : Colors.transparent, width: 3),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(fit: StackFit.expand, children: [
        // The renderer's own pinch-to-zoom (on your camera) would swallow drags and taps, so the tile handles touches.
        if (track != null)
          IgnorePointer(child: VideoTrackRenderer(track, fit: VideoViewFit.contain, mirrorMode: mirror ? VideoViewMirrorMode.mirror : VideoViewMirrorMode.off))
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


/// A small drawing of a layout, like the pictures in Google Meet's "Adjust view".
class _LayoutPicture extends StatelessWidget {
  const _LayoutPicture({required this.layout});
  final String layout;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget cell([double opacity = 1]) => Expanded(
          child: Container(margin: const EdgeInsets.all(1.5), decoration: BoxDecoration(color: p.subtle.withValues(alpha: 0.75 * opacity), borderRadius: BorderRadius.circular(3))),
        );
    final body = switch (layout) {
      'tiled' => Column(children: [
          Expanded(child: Row(children: [cell(), cell(), cell()])),
          Expanded(child: Row(children: [cell(), cell(), cell()])),
        ]),
      'spotlight' => Row(children: [cell()]),
      'sidebar' => Row(children: [
          Expanded(flex: 3, child: Column(children: [cell()])),
          Expanded(child: Column(children: [cell(), cell(), cell()])),
        ]),
      _ => Row(children: [
          Expanded(flex: 2, child: Column(children: [cell()])),
          Expanded(child: Column(children: [cell(), cell(0.5)])),
        ]),
    };
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(color: p.surface2, borderRadius: BorderRadius.circular(10)),
      child: body,
    );
  }
}
