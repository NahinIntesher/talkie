import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../chat/models.dart';
import '../core/api.dart';
import '../core/prefs.dart';
import '../ui/format.dart';
import '../ui/widgets.dart';

Future<void> showPollEditor(BuildContext context, String conversationId, {ChatMessage? message}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _PollEditor(conversationId: conversationId, message: message),
    );

class _PollEditor extends StatefulWidget {
  const _PollEditor({required this.conversationId, this.message});
  final String conversationId;
  final ChatMessage? message;

  @override
  State<_PollEditor> createState() => _PollEditorState();
}

class _PollEditorState extends State<_PollEditor> {
  late final question = TextEditingController(text: widget.message?.poll?['question'] as String?);
  late final options = [
    for (final text in (widget.message?.poll?['options'] as List?)?.whereType<String>() ?? const ['', ''])
      TextEditingController(text: text),
  ];
  final removed = <TextEditingController>[];
  late bool multiple = widget.message?.poll?['multiple'] == true;
  bool saving = false;
  String? error;

  @override
  void dispose() {
    question.dispose();
    for (final option in [...options, ...removed]) {
      option.dispose();
    }
    super.dispose();
  }

  Future<void> _save(List<String> choices) async {
    final chat = context.read<Chat>();
    final t = context.read<Prefs>().t;
    final text = question.text.trim();
    setState(() { saving = true; error = null; });
    try {
      if (widget.message case final message?) {
        await chat.editPoll(message, text, choices, multiple);
      } else {
        await chat.sendPoll(widget.conversationId, text, choices, multiple);
      }
      if (mounted) Navigator.pop(context);
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = failure is ApiError && failure.code == 'conflict'
            ? t('পোল বদলেছে বা এতে ভোট পড়েছে। সর্বশেষ পোলটি খুলুন।', 'The poll changed or received votes. Open the latest poll.')
            : t('পোল সেভ হয়নি। আবার চেষ্টা করুন।', 'Couldn’t save the poll. Try again.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final editing = widget.message != null;
    final choices = options.map((option) => option.text.trim()).where((option) => option.isNotEmpty).toList();
    final valid = question.text.trim().isNotEmpty && choices.length >= 2 && choices.toSet().length == choices.length;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(top: false, child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(editing ? t('পোল সম্পাদনা করুন', 'Edit poll') : t('পোল', 'Poll'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          TextField(controller: question, enabled: !saving, autofocus: true, maxLength: 255,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: t('প্রশ্ন', 'Question'), counterText: '')),
          const SizedBox(height: 12),
          for (final (index, option) in options.indexed)
            Padding(key: ObjectKey(option), padding: const EdgeInsets.only(bottom: 8), child: Row(children: [
              Expanded(child: TextField(controller: option, enabled: !saving, maxLength: 100,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: '${t('বিকল্প', 'Option')} ${digits('${index + 1}', prefs)}', counterText: ''))),
              if (options.length > 2)
                IconButton(tooltip: t('বিকল্প সরান', 'Remove option'), icon: const Icon(LucideIcons.x),
                  onPressed: saving ? null : () => setState(() => removed.add(options.removeAt(index)))),
            ])),
          if (options.length < 12)
            Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(
              onPressed: saving ? null : () => setState(() => options.add(TextEditingController())),
              icon: const Icon(LucideIcons.plus), label: Text(t('বিকল্প যোগ করুন', 'Add option')),
            )),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: multiple,
            onChanged: saving ? null : (value) => setState(() => multiple = value),
            title: Text(t('একাধিক উত্তর', 'Multiple answers'))),
          if (error != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error))),
          GradientButton(label: editing ? t('সেভ করুন', 'Save changes') : t('পাঠান', 'Send'),
            loading: saving, onPressed: valid && !saving ? () => _save(choices) : null),
        ]),
      )),
    );
  }
}
