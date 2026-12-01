import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../ui/format.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'meeting.dart';

/// Google Meet's Activities in the app: polls and Q&A, the same as on the web.
Future<void> showActivities(BuildContext context, Meeting m) async {
  m.refreshPolls().catchError((_) {});
  m.refreshQuestions().catchError((_) {});
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => ChangeNotifierProvider.value(
      value: m,
      child: FractionallySizedBox(heightFactor: 0.85, child: const _Activities()),
    ),
  );
}

class _Activities extends StatefulWidget {
  const _Activities();
  @override
  State<_Activities> createState() => _ActivitiesState();
}

class _ActivitiesState extends State<_Activities> {
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Prefs>().t;
    final p = context.palette;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Row(children: [
          for (final (i, icon, label) in [(0, LucideIcons.chartBar, t('পোল', 'Polls')), (1, LucideIcons.messageCircleQuestion, t('প্রশ্নোত্তর', 'Q&A'))])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                avatar: Icon(icon, size: 16, color: tab == i ? p.brand : p.muted),
                label: Text(label),
                selected: tab == i,
                showCheckmark: false,
                onSelected: (_) => setState(() => tab = i),
                labelStyle: TextStyle(fontWeight: FontWeight.w700, color: tab == i ? p.brand : p.muted),
                selectedColor: p.brandSoft,
                backgroundColor: p.surface2,
                side: BorderSide.none,
                shape: const StadiumBorder(),
              ),
            ),
        ]),
      ),
      Expanded(child: tab == 0 ? const _Polls() : const _Questions()),
    ]);
  }
}

Future<void> _run(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } catch (error) {
    if (context.mounted) showMessage(context, '$error', error: true);
  }
}

class _Polls extends StatefulWidget {
  const _Polls();
  @override
  State<_Polls> createState() => _PollsState();
}

class _PollsState extends State<_Polls> {
  final question = TextEditingController();
  final options = [TextEditingController(), TextEditingController()];
  bool multiple = false;
  bool creating = false;

  @override
  void dispose() {
    question.dispose();
    for (final o in options) {
      o.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = context.watch<Meeting>();
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final polls = m.polls;
    return ListView(padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomClearance(context)), children: [
      if (m.isHost) ...[
        if (!creating)
          OutlinedButton.icon(
            onPressed: () => setState(() => creating = true),
            icon: const Icon(LucideIcons.plus, size: 18),
            label: Text(t('নতুন পোল', 'New poll')),
          )
        else
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: p.surface2, borderRadius: BorderRadius.circular(18)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(controller: question, decoration: InputDecoration(hintText: t('প্রশ্ন', 'Question'), fillColor: p.surface)),
              const SizedBox(height: 8),
              for (var i = 0; i < options.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextField(controller: options[i], decoration: InputDecoration(hintText: '${t('অপশন', 'Option')} ${digits('${i + 1}', prefs)}', fillColor: p.surface)),
                ),
              if (options.length < 10)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(() => options.add(TextEditingController())),
                    icon: const Icon(LucideIcons.plus, size: 16),
                    label: Text(t('অপশন যোগ করুন', 'Add option')),
                  ),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: multiple,
                onChanged: (v) => setState(() => multiple = v),
                title: Text(t('একাধিক উত্তর', 'Multiple answers'), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
              Row(children: [
                Expanded(child: TextButton(onPressed: () => setState(() => creating = false), child: Text(t('বাতিল', 'Cancel')))),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      final list = options.map((o) => o.text.trim()).where((o) => o.isNotEmpty).toList();
                      if (question.text.trim().isEmpty || list.length < 2) {
                        showMessage(context, t('প্রশ্ন আর অন্তত দুটি অপশন দিন', 'Add a question and at least two options'), error: true);
                        return;
                      }
                      _run(context, () => m.createPoll(question.text.trim(), list, multiple)).then((_) {
                        if (!mounted) return;
                        question.clear();
                        for (final o in options) {
                          o.clear();
                        }
                        setState(() => creating = false);
                      });
                    },
                    child: Text(t('চালু করুন', 'Launch')),
                  ),
                ),
              ]),
            ]),
          ),
        const SizedBox(height: 12),
      ],
      if (polls.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 48),
          child: Column(children: [
            Icon(LucideIcons.chartBar, size: 40, color: p.subtle),
            const SizedBox(height: 10),
            Text(t('এখনো কোনো পোল নেই', 'No polls yet'), style: TextStyle(color: p.muted, fontWeight: FontWeight.w700)),
          ]),
        ),
      for (final poll in polls) _PollCard(poll: poll),
    ]);
  }
}

class _PollCard extends StatelessWidget {
  const _PollCard({required this.poll});
  final Json poll;

  @override
  Widget build(BuildContext context) {
    final m = context.read<Meeting>();
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final open = poll['status'] == 'open';
    final mine = ((poll['myVotes'] as List?) ?? const []).cast<String>();
    final options = ((poll['options'] as List?) ?? const []).cast<Json>();
    final total = (poll['totalVoters'] as num?)?.toInt() ?? 0;
    final voted = mine.isNotEmpty;
    final multiple = poll['multipleChoice'] == true;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(poll['question'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
          if (!open) Text(t('শেষ', 'Ended'), style: TextStyle(color: p.subtle, fontWeight: FontWeight.w700, fontSize: 12)),
        ]),
        const SizedBox(height: 10),
        for (final o in options)
          Builder(builder: (context) {
            final votes = (o['votes'] as num?)?.toInt();
            final share = votes == null || total == 0 ? 0.0 : votes / total;
            final picked = mine.contains(o['id']);
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: !open
                    ? null
                    : () {
                        final next = multiple ? (picked ? (mine.toList()..remove(o['id'])) : [...mine, o['id'] as String]) : [o['id'] as String];
                        _run(context, () => m.votePoll(poll['id'] as String, next));
                      },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: picked ? p.brand : p.border, width: picked ? 1.5 : 1),
                    gradient: votes == null
                        ? null
                        : LinearGradient(colors: [p.brandSoft, p.brandSoft, Colors.transparent, Colors.transparent], stops: [0, share, share, 1]),
                  ),
                  child: Row(children: [
                    Icon(picked ? (multiple ? LucideIcons.squareCheck : LucideIcons.circleCheck) : (multiple ? LucideIcons.square : LucideIcons.circle), size: 18, color: picked ? p.brand : p.subtle),
                    const SizedBox(width: 10),
                    Expanded(child: Text(o['label'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w700))),
                    if (votes != null) Text(digits('$votes', prefs), style: TextStyle(fontWeight: FontWeight.w800, color: p.muted)),
                  ]),
                ),
              ),
            );
          }),
        Row(children: [
          Text(t('${digits('$total', prefs)} জন উত্তর দিয়েছেন', '$total ${total == 1 ? 'vote' : 'votes'}'), style: TextStyle(color: p.subtle, fontWeight: FontWeight.w600, fontSize: 12.5)),
          const Spacer(),
          if (open && voted && !m.isHost) Text(t('উত্তর দেওয়া হয়েছে', 'Voted'), style: TextStyle(color: p.success, fontWeight: FontWeight.w700, fontSize: 12.5)),
          if (open && m.isHost) TextButton(onPressed: () => _run(context, () => m.closePoll(poll['id'] as String)), child: Text(t('পোল শেষ করুন', 'End poll'))),
        ]),
      ]),
    );
  }
}

class _Questions extends StatefulWidget {
  const _Questions();
  @override
  State<_Questions> createState() => _QuestionsState();
}

class _QuestionsState extends State<_Questions> {
  final input = TextEditingController();
  bool anonymous = false;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = context.watch<Meeting>();
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final list = m.questions.where((q) => q['status'] != 'hidden' || m.isHost).toList()
      ..sort((a, b) => ((b['votes'] as num?) ?? 0).compareTo((a['votes'] as num?) ?? 0));
    return Column(children: [
      Expanded(
        child: list.isEmpty
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(LucideIcons.messageCircleQuestion, size: 40, color: p.subtle),
                  const SizedBox(height: 10),
                  Text(t('এখনো কোনো প্রশ্ন নেই', 'No questions yet'), style: TextStyle(color: p.muted, fontWeight: FontWeight.w700)),
                ]),
              )
            : ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [
                for (final q in list)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                    decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(
                            q['userId'] == null ? t('নাম ছাড়া', 'Anonymous') : chat.nameOf(q['userId'] as String, you: t('আপনি', 'You')),
                            style: TextStyle(color: p.subtle, fontWeight: FontWeight.w700, fontSize: 12.5),
                          ),
                          const SizedBox(height: 3),
                          Text(q['body'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w600)),
                          if (q['status'] == 'answered')
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(t('উত্তর দেওয়া হয়েছে', 'Answered'), style: TextStyle(color: p.success, fontWeight: FontWeight.w700, fontSize: 12)),
                            ),
                        ]),
                      ),
                      Column(children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _run(context, () => m.upvote(q['id'] as String, q['votedByMe'] != true)),
                          icon: Icon(LucideIcons.thumbsUp, size: 18, color: q['votedByMe'] == true ? p.brand : p.subtle),
                        ),
                        Text(digits('${q['votes'] ?? 0}', prefs), style: TextStyle(fontWeight: FontWeight.w800, color: p.muted, fontSize: 12)),
                      ]),
                      if (m.isHost)
                        PopupMenuButton<String>(
                          icon: Icon(LucideIcons.ellipsisVertical, size: 18, color: p.subtle),
                          onSelected: (status) => _run(context, () => m.markQuestion(q['id'] as String, status)),
                          itemBuilder: (_) => [
                            if (q['status'] != 'answered') PopupMenuItem(value: 'answered', child: Text(t('উত্তর দেওয়া হয়েছে', 'Mark as answered'))),
                            if (q['status'] != 'open') PopupMenuItem(value: 'open', child: Text(t('আবার খুলুন', 'Reopen'))),
                            if (q['status'] != 'hidden') PopupMenuItem(value: 'hidden', child: Text(t('লুকান', 'Hide'))),
                          ],
                        ),
                    ]),
                  ),
              ]),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + bottomClearance(context)),
        child: Column(children: [
          Row(children: [
            Expanded(child: TextField(controller: input, maxLength: 500, decoration: InputDecoration(hintText: t('প্রশ্ন করুন', 'Ask a question'), counterText: ''))),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: () {
                final text = input.text.trim();
                if (text.isEmpty) return;
                input.clear();
                _run(context, () => m.ask(text, anonymous));
              },
              icon: const Icon(LucideIcons.send, size: 18),
            ),
          ]),
          Row(children: [
            Checkbox(value: anonymous, onChanged: (v) => setState(() => anonymous = v ?? false)),
            Text(t('নাম ছাড়া জিজ্ঞেস করুন', 'Ask anonymously'), style: TextStyle(color: p.muted, fontWeight: FontWeight.w600)),
          ]),
        ]),
      ),
    ]);
  }
}

/// The host's switches, as in Google Meet's Host controls.
Future<void> showHostControls(BuildContext context, Meeting m) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => ChangeNotifierProvider.value(value: m, child: const _HostControls()),
  );
}

class _HostControls extends StatelessWidget {
  const _HostControls();

  @override
  Widget build(BuildContext context) {
    final m = context.watch<Meeting>();
    final t = context.watch<Prefs>().t;
    final controls = (m.meeting?['controls'] as Map?)?.cast<String, dynamic>() ?? const {};
    bool on(String key) => controls[key] != false;
    Widget row(String key, String label) => SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          title: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
          value: on(key),
          onChanged: key == 'hostManagement' || on('hostManagement') ? (v) => _run(context, () => m.updateControls({key: v})) : null,
        );
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 8), child: Text(t('হোস্ট কন্ট্রোল', 'Host controls'), style: Theme.of(context).textTheme.titleLarge)),
          row('hostManagement', t('হোস্ট নিয়ন্ত্রণ চালু', 'Host management')),
          const Divider(),
          row('allowScreenShare', t('স্ক্রিন শেয়ার করতে দিন', 'Let everyone share their screen')),
          row('allowChat', t('চ্যাট করতে দিন', 'Let everyone send chat messages')),
          row('allowReactions', t('রিঅ্যাকশন পাঠাতে দিন', 'Let everyone send reactions')),
          row('allowUnmute', t('মাইক চালু করতে দিন', 'Let everyone turn on their mic')),
          row('allowVideo', t('ক্যামেরা চালু করতে দিন', 'Let everyone turn on their video')),
          const Divider(),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            title: Text(t('মিটিং লক করুন', 'Lock the meeting'), style: const TextStyle(fontWeight: FontWeight.w700)),
            value: controls['locked'] == true,
            onChanged: (v) => _run(context, () => m.updateControls({'locked': v})),
          ),
          const SizedBox(height: 12),
        ]),
      ),
    );
  }
}
