import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'thread.dart';

Future<void> showMemberProfile(BuildContext context, String userId) {
  final navigator = Navigator.of(context);
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _MemberProfile(userId: userId, onMessage: (id) => navigator.push(
      MaterialPageRoute<void>(builder: (_) => ThreadScreen(conversationId: id)),
    )),
  );
}

class _MemberProfile extends StatefulWidget {
  const _MemberProfile({required this.userId, required this.onMessage});
  final String userId;
  final ValueChanged<String> onMessage;

  @override
  State<_MemberProfile> createState() => _MemberProfileState();
}

class _MemberProfileState extends State<_MemberProfile> {
  late final Future<void> load = Future<void>.microtask(() async {
    if (mounted) await context.read<Chat>().loadProfiles([widget.userId]);
  });
  bool opening = false;

  Future<void> _message() async {
    final chat = context.read<Chat>();
    final t = context.read<Prefs>().t;
    setState(() => opening = true);
    try {
      final id = await chat.startDirect(widget.userId);
      if (!mounted) return;
      final onMessage = widget.onMessage;
      Navigator.pop(context);
      onMessage(id);
    } catch (_) {
      if (!mounted) return;
      setState(() => opening = false);
      showMessage(context, t('চ্যাট খোলা যায়নি', 'Couldn’t open the chat'), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final p = context.palette;
    final t = context.watch<Prefs>().t;
    final self = widget.userId == chat.me;
    final profile = chat.profiles[widget.userId] ?? (self && chat.session.user != null ? Profile(chat.session.user!) : null);
    return SafeArea(top: false, child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      child: FutureBuilder<void>(future: load, builder: (_, snapshot) {
        if (profile == null) {
          return snapshot.connectionState == ConnectionState.done
              ? Center(child: Text(t('প্রোফাইলটি পাওয়া যায়নি', 'Profile unavailable')))
              : const Center(child: CircularProgressIndicator());
        }
        final name = profile.name;
        return Column(mainAxisSize: MainAxisSize.min, children: [
          Avatar(name: name, url: profile.avatarUrl, size: 72),
          const SizedBox(height: 9),
          Text(name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          if (profile.username.isNotEmpty) Text('@${profile.username}', style: TextStyle(color: p.muted)),
          if (profile.about.isNotEmpty) Padding(
            padding: const EdgeInsets.only(top: 9),
            child: Text(profile.about, textAlign: TextAlign.center, style: TextStyle(color: p.text)),
          ),
          if (!self) Padding(
            padding: const EdgeInsets.only(top: 16),
            child: FilledButton.icon(onPressed: opening ? null : _message, icon: const Icon(LucideIcons.messageCircle),
              label: Text(t('বার্তা পাঠান', 'Message'))),
          ),
        ]);
      }),
    ));
  }
}
