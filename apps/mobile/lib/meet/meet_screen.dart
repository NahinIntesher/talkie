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
    var access = 'trusted';
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t('আপনার মিটিং লিংক', 'Here’s your meeting link')),
        scrollable: true,
        content: StatefulBuilder(
          builder: (_, setDialog) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SelectableText(link, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            AccessPicker(
              value: access,
              onChanged: (value) async {
                try {
                  await saveAccess(meetingCode, value, live: false);
                  setDialog(() => access = value);
                } catch (error) {
                  if (mounted) showMessage(context, '$error', error: true);
                }
              },
            ),
          ]),
        ),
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
                    padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text(_title(m), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: p.text)),
                          const SizedBox(height: 3),
                          Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: live ? p.success : p.subtle, fontWeight: FontWeight.w700, fontSize: 12.5)),
                        ]),
                      ),
                      const SizedBox(width: 8),
                      if (live)
                        pill(t('যোগ দিন', 'Join'), () => open(m['code'] as String), color: p.success, text: const Color(0xFF04150C))
                      else ...[
                        iconAction(LucideIcons.link, t('লিংক কপি', 'Copy link'), () {
                          Clipboard.setData(ClipboardData(text: '${Config.origin}/meet/${m['code']}'));
                          showMessage(context, t('লিংক কপি হয়েছে', 'Link copied'));
                        }),
                        if (mine) ...[const SizedBox(width: 6), iconAction(LucideIcons.userPlus, t('আমন্ত্রণ', 'Invite'), () => invite(m['code'] as String))],
                      ],
                      const SizedBox(width: 6),
                      iconAction(LucideIcons.ellipsisVertical, t('আরও', 'More'), () => _options(m)),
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
        actions: [
          Container(
            margin: const EdgeInsets.only(right: 16),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: p.success.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(LucideIcons.lock, size: 12, color: p.success),
              const SizedBox(width: 5),
              Text('E2EE', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: p.success)),
            ]),
          ),
        ],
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
              SizedBox(
                width: 54,
                height: 54,
                child: Tooltip(
                  message: t('সময় ঠিক করুন', 'Schedule'),
                  child: Material(
                    color: p.surface,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: p.border)),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: busy ? null : _schedule,
                      child: Icon(LucideIcons.calendarPlus, color: p.text, size: 21),
                    ),
                  ),
                ),
              ),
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
                padding: const EdgeInsets.only(top: 56),
                child: Column(children: [
                  SizedBox(
                    width: 120,
                    height: 112,
                    child: Stack(alignment: Alignment.center, children: [
                      Container(width: 108, height: 108, decoration: BoxDecoration(color: p.brandSoft.withValues(alpha: 0.6), shape: BoxShape.circle)),
                      Container(width: 74, height: 74, decoration: BoxDecoration(color: p.brandSoft, shape: BoxShape.circle)),
                      Icon(LucideIcons.calendarClock, color: p.brand, size: 32),
                    ]),
                  ),
                  const SizedBox(height: 14),
                  Text(t('কোনো মিটিং নেই', 'No meetings yet'), style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)),
                ]),
              ),
          ],
        ),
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
        if (contacts.isEmpty) ListTile(title: Text(t('কোনো চ্যাট নেই', 'No chats available'))),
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
          backgroundColor: const Color(0xFF0B141A),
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
                Container(color: const Color(0xFF1B2830)),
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

  /// Google Meet's options for one person: pin for me, and for hosts mute, camera off, lower hand,
  /// co-host and remove.
  Future<void> _personOptions(Meeting m, Chat chat, Participant person, String Function(String, String) t) async {
    HapticFeedback.selectionClick();
    final p = context.palette;
    final me = person is LocalParticipant;
    final record = m.participants.where((x) => x['userId'] == person.identity && x['admission'] == 'admitted').firstOrNull;
    final role = record?['role'] as String?;
    final host = m.isHost && !me && record != null;
    final owner = m.meeting?['myRole'] == 'host';
    final isPinned = pinned == person.identity;
    Future<void> run(Future<void> Function() action) async {
      try {
        await action();
      } catch (error) {
        if (mounted) showMessage(context, '$error', error: true);
      }
    }

    Widget option(IconData icon, String label, VoidCallback onTap, {bool danger = false}) => ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          leading: Icon(icon, color: danger ? p.danger : p.muted),
          title: Text(label, style: TextStyle(fontWeight: FontWeight.w700, color: danger ? p.danger : p.text)),
          onTap: onTap,
        );

    await showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            leading: Avatar(name: _avatarName(person, chat), url: _avatarUrl(person, chat), size: 44),
            title: Text(_name(person, chat, t), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(sheet).textTheme.titleMedium),
            subtitle: role == 'host' || role == 'cohost' ? Text(role == 'host' ? t('হোস্ট', 'Host') : t('কো-হোস্ট', 'Co-host')) : null,
          ),
          const Divider(),
          option(isPinned ? LucideIcons.pinOff : LucideIcons.pin, isPinned ? t('পিন সরান', 'Unpin') : t('আমার জন্য পিন করুন', 'Pin for me'), () {
            Navigator.pop(sheet);
            setState(() => pinned = isPinned ? null : person.identity);
          }),
          if (host) ...[
            if (person.isMicrophoneEnabled())
              option(LucideIcons.micOff, t('মিউট করুন', 'Mute'), () {
                Navigator.pop(sheet);
                run(() => m.manage(record['id'] as String, 'mute'));
              }),
            if (person.isCameraEnabled())
              option(LucideIcons.videoOff, t('ক্যামেরা বন্ধ করুন', 'Turn off camera'), () {
                Navigator.pop(sheet);
                run(() => m.manage(record['id'] as String, 'stop-video'));
              }),
            if (record['handRaisedAt'] != null)
              option(LucideIcons.hand, t('হাত নামান', 'Lower hand'), () {
                Navigator.pop(sheet);
                run(() => m.manage(record['id'] as String, 'lower-hand'));
              }),
            if (owner && role != 'host')
              option(LucideIcons.shieldCheck, role == 'cohost' ? t('কো-হোস্ট থেকে সরান', 'Remove co-host') : t('কো-হোস্ট বানান', 'Make co-host'), () {
                Navigator.pop(sheet);
                run(() => m.setCohost(person.identity, role != 'cohost'));
              }),
            if (role != 'host')
              option(LucideIcons.userMinus, t('মিটিং থেকে সরান', 'Remove from meeting'), () {
                Navigator.pop(sheet);
                run(() => m.manage(record['id'] as String, 'remove'));
              }, danger: true),
          ],
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  Widget _tile(Meeting m, Chat chat, Participant person, String Function(String, String) t, {bool compact = false}) => GestureDetector(
        onLongPress: () => _personOptions(m, chat, person, t),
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
      // Like Google Meet: the shared screen large, everyone's camera or card in a strip beside it
      // (along the bottom in portrait, down the side in landscape). Long-press a card to pin that person.
      stage = LayoutBuilder(builder: (context, box) {
        final landscape = box.maxWidth > box.maxHeight;
        final strip = ListView.separated(
          scrollDirection: landscape ? Axis.vertical : Axis.horizontal,
          padding: EdgeInsets.zero,
          itemCount: people.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8, height: 8),
          itemBuilder: (context, i) => SizedBox(
            width: landscape ? null : 132,
            height: landscape ? 96 : null,
            child: ClipRRect(borderRadius: BorderRadius.circular(14), child: _tile(m, chat, people[i], t, compact: true)),
          ),
        );
        final shared = ClipRRect(borderRadius: BorderRadius.circular(16), child: ColoredBox(color: Colors.black, child: SharedScreenView(publication: screen)));
        return Padding(
          padding: const EdgeInsets.all(8),
          child: landscape
              ? Row(children: [Expanded(child: shared), const SizedBox(width: 8), SizedBox(width: 168, child: strip)])
              : Column(children: [Expanded(child: shared), const SizedBox(height: 8), SizedBox(height: 96, child: strip)]),
        );
      });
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
                            onSelected: (action) => run(() => action == 'cohost'
                                ? m.setCohost(x['userId'] as String, x['role'] != 'cohost')
                                : m.manage(x['id'] as String, action)),
                            itemBuilder: (_) => [
                              PopupMenuItem(value: 'mute', child: Text(t('মিউট করুন', 'Mute'))),
                              PopupMenuItem(value: 'stop-video', child: Text(t('ক্যামেরা বন্ধ করুন', 'Turn off camera'))),
                              if (x['handRaisedAt'] != null) PopupMenuItem(value: 'lower-hand', child: Text(t('হাত নামান', 'Lower hand'))),
                              if (m.meeting?['myRole'] == 'host' && x['role'] != 'host')
                                PopupMenuItem(value: 'cohost', child: Text(x['role'] == 'cohost' ? t('কো-হোস্ট থেকে সরান', 'Remove co-host') : t('কো-হোস্ট বানান', 'Make co-host'))),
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
        color: const Color(0xFF1B2830),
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
