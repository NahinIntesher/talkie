import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mime/mime.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../chat/history.dart';
import '../chat/media.dart';
import '../chat/models.dart';
import '../core/api.dart';
import '../core/chat_bubbles.dart';
import '../core/crypto.dart';
import '../core/prefs.dart';
import '../core/session.dart';
import '../ui/format.dart';
import '../ui/chat_theme.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../call/call_permissions.dart';
import 'backup_pin.dart';
import 'bubble_settings.dart';
import 'app_update.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, this.highlightBubbles = false});

  /// Opened from "Open as bubble" while bubbles are off: the bubble row is shown and marked.
  final bool highlightBubbles;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final prefs = context.watch<Prefs>();
    final p = context.palette;
    final t = prefs.t;
    final user = session.user ?? {};
    final name = user['displayName'] as String? ?? '';
    return Scaffold(
      appBar: AppBar(title: PageTitle(t('সেটিংস', 'Settings')), titleSpacing: 20),
      body: ListView(padding: EdgeInsets.only(top: 8, bottom: 32 + MediaQuery.paddingOf(context).bottom), children: [
        // Profile card, then grouped rows with coloured icons (as WhatsApp and iOS settings do).
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
          child: Material(
            color: p.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: p.border)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfileScreen())),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(children: [
                  Avatar(name: name, url: user['avatarUrl'] as String?, size: 60),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleLarge),
                      const SizedBox(height: 2),
                      Text('@${user['username'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.subtle)),
                    ]),
                  ),
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(color: p.surface2, shape: BoxShape.circle),
                    child: Icon(LucideIcons.pencil, size: 16, color: p.muted),
                  ),
                ]),
              ),
            ),
          ),
        ),
        _Section(children: [
          _Row(
            icon: LucideIcons.palette,
            tone: const Color(0xFF8B5CF6),
            label: t('থিম', 'Theme'),
            value: switch (prefs.theme) { ThemeMode.light => t('লাইট', 'Light'), ThemeMode.dark => t('ডার্ক', 'Dark'), _ => t('সিস্টেম', 'System') },
            onTap: () => _choose<ThemeMode>(context, t('থিম', 'Theme'), prefs.theme, {ThemeMode.system: t('সিস্টেম', 'System'), ThemeMode.light: t('লাইট', 'Light'), ThemeMode.dark: t('ডার্ক', 'Dark')}, prefs.setTheme),
          ),
          _Row(
            icon: LucideIcons.messageCircle,
            tone: const Color(0xFF13866F),
            label: t('ডিফল্ট চ্যাট থিম', 'Default chat theme'),
            onTap: () => showChatThemePicker(context, session.userId),
          ),
          _Row(
            icon: LucideIcons.languages,
            tone: const Color(0xFF3B82F6),
            label: t('ভাষা', 'Language'),
            value: prefs.bn ? 'বাংলা' : 'English',
            onTap: () => _choose<String>(context, t('ভাষা', 'Language'), prefs.locale, {'bn': 'বাংলা', 'en': 'English'}, (v) {
              prefs.setLocale(v);
              api.patch('/users/me', {'locale': v}).catchError((_) => null);
            }),
          ),
          _Row(icon: LucideIcons.type, label: t('অ্যাপের ফন্ট', 'App font'),
            value: prefs.font ?? t('ডিভাইসের ফন্ট', 'Device font'),
            onTap: () => _choose<String>(context, t('অ্যাপের ফন্ট', 'App font'), prefs.font ?? 'system',
              {'system': t('ডিভাইসের ফন্ট', 'Device font'), for (final font in prefs.fonts) font: font},
              (font) => prefs.setFont(font == 'system' ? null : font))),
        ]),
        _Section(children: [
          _Row(tone: const Color(0xFF10B981), icon: LucideIcons.shieldCheck, label: t('প্রাইভেসি', 'Privacy'), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PrivacyScreen()))),
          _Row(tone: const Color(0xFF14B8A6), icon: LucideIcons.monitorSmartphone, label: t('ডিভাইস', 'Devices'), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DevicesScreen()))),
          _Row(tone: const Color(0xFF6366F1), icon: LucideIcons.history, label: t('চ্যাট ব্যাকআপ ও রিকভারি', 'Chat backup and recovery'), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DevicesScreen(historyFirst: true)))),
          _Row(tone: const Color(0xFFF59E0B), icon: LucideIcons.bell, label: t('নোটিফিকেশন', 'Notifications'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const _NotificationSettings()))),
          _Row(tone: const Color(0xFF0EA5E9), icon: LucideIcons.phoneIncoming, label: t('পুরো স্ক্রিনে কল', 'Full-screen calls'), onTap: () async {
            final on = await allowFullScreenCalls();
            if (context.mounted) {
              showMessage(context, on ? t('পুরো স্ক্রিনে কল চালু আছে', 'Full-screen calls are on') : t('অনুমতি দেওয়া হয়নি', 'Permission not given'), error: !on);
            }
          }),
          BubbleSettingsRow(highlight: highlightBubbles),
          const AppUpdateSettingsRow(),
        ]),
        _Section(children: [
          _Row(
            icon: LucideIcons.logOut,
            label: t('সাইন আউট', 'Sign out'),
            danger: true,
            onTap: () async {
              final backup = await api.get('/chat/history/backup').catchError((_) => null);
              if (!context.mounted) return;
              final ok = await showDialog<bool>(
                context: context,
                builder: (d) => AlertDialog(
                  title: Text(t('সাইন আউট করবেন?', 'Sign out?')),
                  content: backup?['complete'] == true ? null : Text(t('পুরোনো চ্যাটের ব্যাকআপ অসম্পূর্ণ হতে পারে। আগে ব্যাকআপ দেখে নিন।', 'Some chats may still need this device. Check your backup before signing out.')),
                  actions: [
                    if (backup?['complete'] != true) TextButton(onPressed: () {
                      Navigator.pop(d, false);
                      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DevicesScreen(historyFirst: true)));
                    }, child: Text(t('ব্যাকআপ দেখুন', 'Check backup'))),
                    TextButton(onPressed: () => Navigator.pop(d), child: Text(t('বাতিল', 'Cancel'))),
                    TextButton(onPressed: () => Navigator.pop(d, true), child: Text(t('সাইন আউট', 'Sign out'), style: TextStyle(color: p.danger))),
                  ],
                ),
              );
              if (ok == true) {
                try {
                  await session.signOut();
                } catch (_) {
                  if (context.mounted) showMessage(context, t('সাইন আউট করতে আবার সংযোগ করুন।', 'Reconnect to finish signing out.'), error: true);
                }
              }
            },
          ),
        ]),
      ]),
    );
  }

  static void _choose<T>(BuildContext context, String title, T current, Map<T, String> options, void Function(T) onPick) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: RadioGroup<T>(
          groupValue: current,
          onChanged: (v) {
            Navigator.pop(sheet);
            if (v != null) onPick(v);
          },
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(title, style: Theme.of(sheet).textTheme.titleLarge)),
            for (final e in options.entries) RadioListTile<T>(value: e.key, title: Text(e.value)),
          ]),
        ),
      ),
    );
  }
}

class _NotificationSettings extends StatefulWidget {
  const _NotificationSettings();

  @override
  State<_NotificationSettings> createState() => _NotificationSettingsState();
}

class _NotificationSettingsState extends State<_NotificationSettings> {
  static const defaults = {'messages': true, 'groups': true, 'calls': true, 'showPreview': true, 'mutedGroupMentions': 'personal'};
  Map<String, Object>? _values;
  bool _loading = false, _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await api.get('/notify/preferences');
      if (mounted) {
        setState(() => _values = {
          for (final key in ['messages', 'groups', 'calls', 'showPreview']) key: data[key] == true,
          'mutedGroupMentions': const ['personal', 'everyone', 'off'].contains(data['mutedGroupMentions'])
            ? data['mutedGroupMentions'] as String : 'personal',
        });
      }
    } catch (_) {
      if (mounted) setState(() => _values = null);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save(Map<String, Object> next) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await api.put('/notify/preferences', next);
      if (mounted) setState(() => _values = next);
    } catch (_) {
      if (mounted) showMessage(context, context.read<Prefs>().t('সেটিংস সেভ হয়নি। আবার চেষ্টা করুন।', 'Could not save settings. Try again.'), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _system() async {
    final status = await Permission.notification.status;
    if (status.isDenied && (await Permission.notification.request()).isGranted) return;
    if (bubblePlatform) {
      await bubbleChannel.invokeMethod<void>('notificationSettings').catchError((Object _) async { await openAppSettings(); });
    } else {
      await openAppSettings();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Prefs>().t;
    final values = _values;
    final mentionOptions = {
      'personal': t('শুধু আমাকে মেনশন করলে', 'Only when I’m mentioned'),
      'everyone': t('আমাকে বা @all মেনশন করলে', 'Mentions of me and @all'),
      'off': t('বন্ধ', 'Off'),
    };
    return Scaffold(
      appBar: AppBar(title: PageTitle(t('নোটিফিকেশন', 'Notifications'))),
      body: SafeArea(top: false, child: ListView(padding: const EdgeInsets.only(top: 8, bottom: 16), children: [
        if (_loading) const Center(child: CircularProgressIndicator())
        else if (values == null) Center(child: TextButton(onPressed: _load, child: Text(t('আবার চেষ্টা করুন', 'Try again'))))
        else ...[
          _Section(children: [
            for (final (key, label, subtitle) in [
              ('messages', t('ব্যক্তিগত মেসেজ', 'Direct messages'), t('ব্যক্তিগত চ্যাটের এলার্ট', 'Alerts for one-to-one chats')),
              ('groups', t('গ্রুপ মেসেজ', 'Group messages'), t('গ্রুপ চ্যাটের এলার্ট', 'Alerts for group chats')),
              ('calls', t('কল', 'Calls'), t('ইনকামিং কলের এলার্ট', 'Incoming call alerts')),
              ('showPreview', t('মেসেজ প্রিভিউ', 'Message previews'), t('নোটিফিকেশনে নাম ও মেসেজ দেখান', 'Show sender and message in notifications')),
            ])
              SwitchListTile(title: Text(label), subtitle: Text(subtitle), value: values[key] == true,
                onChanged: _saving ? null : (value) => _save({...values, key: value})),
            ListTile(
              leading: const Icon(LucideIcons.atSign),
              title: Text(t('মিউট করা গ্রুপে মেনশন', 'Mentions in muted groups')),
              subtitle: Text(mentionOptions[values['mutedGroupMentions']]!),
              trailing: const Icon(LucideIcons.chevronRight),
              enabled: !_saving && values['groups'] == true,
              onTap: () async {
                final selection = await showDialog<String>(context: context, builder: (dialog) => SimpleDialog(
                  title: Text(t('মিউট করা গ্রুপে মেনশন', 'Mentions in muted groups')),
                  children: [
                    for (final choice in mentionOptions.entries)
                      ListTile(
                        title: Text(choice.value),
                        selected: choice.key == values['mutedGroupMentions'],
                        trailing: choice.key == values['mutedGroupMentions'] ? const Icon(LucideIcons.check) : null,
                        onTap: () => Navigator.pop(dialog, choice.key),
                      ),
                  ],
                ));
                if (selection != null && mounted && selection != values['mutedGroupMentions']) {
                  await _save({...values, 'mutedGroupMentions': selection});
                }
              },
            ),
          ]),
          _Section(children: [
            _Row(icon: LucideIcons.volume2, label: t('ডিভাইসের সাউন্ড ও ব্যানার', 'Device sound and banners'),
              value: t('সাউন্ড, ভাইব্রেশন ও ব্যাজ', 'Sound, vibration, and badges'), onTap: _system),
            _Row(icon: LucideIcons.rotateCcw, label: t('ডিফল্ট সেটিংস ফিরিয়ে আনুন', 'Reset notification preferences'),
              onTap: _saving ? null : () => _save(defaults)),
          ]),
        ],
      ])),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Material(
        color: p.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: p.border)),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (var i = 0; i < children.length; i++) ...[if (i > 0) Divider(indent: 62, color: p.border), children[i]],
        ]),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.label, this.value, this.onTap, this.danger = false, this.tone});
  final IconData icon;
  /// The icon tile's colour; the brand colour when not given.
  final Color? tone;
  final String label;
  final String? value;
  final VoidCallback? onTap;
  final bool danger;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = danger ? p.danger : p.text;
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      leading: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(color: danger ? p.danger.withValues(alpha: .1) : (tone?.withValues(alpha: .1) ?? p.surface2), borderRadius: BorderRadius.circular(12)),
        child: Icon(icon, size: 19, color: danger ? p.danger : p.text),
      ),
      title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w500, color: color)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (value != null) Text(value!, style: TextStyle(color: p.subtle)),
        if (!danger) Icon(LucideIcons.chevronRight, size: 18, color: p.subtle),
      ]),
    );
  }
}

class _SettingsIntro extends StatelessWidget {
  const _SettingsIntro({required this.icon, required this.title, required this.description});
  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: p.brandSoft, borderRadius: BorderRadius.circular(24)),
      child: Row(children: [
        CircleAvatar(radius: 24, backgroundColor: p.surface, child: Icon(icon, color: p.brand)),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(description, style: TextStyle(color: p.muted)),
        ])),
      ]),
    );
  }
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final session = context.read<Session>();
  late final name = TextEditingController(text: session.user?['displayName'] as String? ?? '');
  late final about = TextEditingController(text: session.user?['about'] as String? ?? '');
  bool saving = false;
  bool uploading = false;

  @override
  void dispose() {
    name.dispose();
    about.dispose();
    super.dispose();
  }

  String t(String bn, String en) => context.read<Prefs>().t(bn, en);

  Future<void> save() async {
    if (name.text.trim().isEmpty) return;
    setState(() => saving = true);
    try {
      final result = await api.patch('/users/me', {'displayName': name.text.trim(), 'about': about.text.trim()});
      session.updateUser(result['profile'] as Json);
      if (mounted) {
        showMessage(context, t('সংরক্ষিত', 'Saved'));
        Navigator.pop(context);
      }
    } catch (err) {
      if (mounted) showMessage(context, '$err', error: true);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> changePhoto() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1024, maxHeight: 1024, imageQuality: 90);
    if (picked == null) return;
    setState(() => uploading = true);
    try {
      final bytes = await picked.readAsBytes();
      final mediaId = await Media.uploadPhoto(bytes, 'avatar', lookupMimeType(picked.path) ?? 'image/jpeg');
      final result = await api.put('/users/me/avatar', {'mediaId': mediaId});
      session.updateUser({'avatarUrl': result['avatarUrl']});
    } catch (err) {
      if (mounted) showMessage(context, '$err', error: true);
    } finally {
      if (mounted) setState(() => uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<Session>().user ?? {};
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: PageTitle(t('প্রোফাইল', 'Profile'))),
      body: ListView(padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + MediaQuery.paddingOf(context).bottom), children: [
        Center(
          child: GestureDetector(
            onTap: uploading ? null : changePhoto,
            child: Stack(children: [
              Avatar(name: user['displayName'] as String? ?? '', url: user['avatarUrl'] as String?, size: 120),
              Positioned(
                right: 2,
                bottom: 2,
                child: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(gradient: p.gradient, shape: BoxShape.circle, border: Border.all(color: p.bg, width: 3)),
                  child: uploading ? const Padding(padding: EdgeInsets.all(9), child: CircularProgressIndicator(strokeWidth: 2, color: Palette.onBrand)) : const Icon(LucideIcons.camera, size: 17, color: Palette.onBrand),
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 28),
        TextField(controller: name, maxLength: 64, decoration: InputDecoration(hintText: t('নাম', 'Name'), counterText: '', prefixIcon: const Icon(LucideIcons.user, size: 20))),
        const SizedBox(height: 12),
        TextField(controller: about, maxLength: 140, maxLines: 3, minLines: 1, decoration: InputDecoration(hintText: t('সম্পর্কে', 'About'), counterText: '', prefixIcon: const Icon(LucideIcons.info, size: 20))),
        const SizedBox(height: 12),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: Icon(LucideIcons.atSign, color: p.muted),
          title: Text('${user['username'] ?? ''}'),
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: Icon(LucideIcons.mail, color: p.muted),
          title: Text('${user['email'] ?? ''}'),
        ),
        const SizedBox(height: 20),
        GradientButton(label: t('সংরক্ষণ', 'Save'), loading: saving, onPressed: save),
      ]),
    );
  }
}

class PrivacyScreen extends StatefulWidget {
  const PrivacyScreen({super.key});
  @override
  State<PrivacyScreen> createState() => _PrivacyScreenState();
}

class _PrivacyScreenState extends State<PrivacyScreen> {
  Map<String, String>? privacy;
  bool readReceipts = true;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (failed) setState(() => failed = false);
    try {
      final r = await api.get('/users/me');
      if (!mounted) return;
      setState(() {
        privacy = Map<String, String>.from(r['privacy'] as Map);
        readReceipts = r['readReceipts'] != false;
      });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> update(Json body) async {
    try {
      await api.put('/users/me/privacy', body);
    } catch (err) {
      if (mounted) showMessage(context, '$err', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Prefs>().t;
    final p = context.palette;
    final labels = {
      'last_seen': t('শেষ দেখা', 'Last seen'),
      'online': t('অনলাইন', 'Online'),
      'profile_photo': t('প্রোফাইল ছবি', 'Profile photo'),
      'about': t('সম্পর্কে', 'About'),
      'status': t('স্ট্যাটাস', 'Status'),
      'groups_add': t('গ্রুপে যোগ করা', 'Groups'),
    };
    final audiences = {'everyone': t('সবাই', 'Everyone'), 'contacts': t('কন্টাক্ট', 'Contacts'), 'nobody': t('কেউ না', 'Nobody')};
    const icons = {
      'last_seen': LucideIcons.clock, 'online': LucideIcons.wifi, 'profile_photo': LucideIcons.image,
      'about': LucideIcons.info, 'status': LucideIcons.circleDashed, 'groups_add': LucideIcons.users,
    };
    return Scaffold(
      appBar: AppBar(title: PageTitle(t('প্রাইভেসি', 'Privacy'))),
      body: failed ? Center(child: OutlinedButton(onPressed: load, child: Text(t('আবার চেষ্টা করুন', 'Try again')))) : privacy == null
          ? const Center(child: CircularProgressIndicator())
          : Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: ListView(padding: EdgeInsets.only(top: 8, bottom: 16 + MediaQuery.paddingOf(context).bottom), children: [
              _SettingsIntro(icon: LucideIcons.shieldCheck, title: t('আপনার তথ্যের নিয়ন্ত্রণ', 'Control what others see'),
                description: t('আপনার প্রোফাইল, উপস্থিতি ও স্ট্যাটাস কারা দেখতে পাবেন তা বেছে নিন।', 'Choose who can see your profile, activity, and status.')),
              _Section(children: [
              for (final e in labels.entries)
                _Row(
                  icon: icons[e.key]!,
                  label: e.value,
                  value: audiences[privacy![e.key]],
                  onTap: () => SettingsScreen._choose<String>(context, e.value, privacy![e.key] ?? 'everyone', audiences, (v) {
                    setState(() => privacy![e.key] = v);
                    update({'settings': [{'key': e.key, 'audience': v}]});
                  }),
                ),
              ]),
              _Section(children: [
              SwitchListTile(
                value: readReceipts,
                activeThumbColor: p.brand,
                title: Text(t('পড়ার রসিদ', 'Read receipts')),
                secondary: Icon(LucideIcons.checkCheck, color: p.brand),
                onChanged: (v) {
                  setState(() => readReceipts = v);
                  update({'readReceipts': v});
                },
              ),
              ]),
            ]))),
    );
  }
}

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, this.historyFirst = false});
  final bool historyFirst;
  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  bool devicesFailed = false;
  List<Json>? devices;
  List<Json> historyRequests = [];
  bool historyPending = false;
  bool transferring = false;
  bool? backupComplete;
  bool backupStatusFailed = false;
  Future<void> _backup() async {
    final t = context.read<Prefs>().t;
    final chat = context.read<Chat>();
    setState(() => transferring = true);
    try {
      final setup = (await retryTemporary(() => api.get('/chat/history/backup')))['backup'] == null;
      if (!mounted) return;
      var code = setup ? Crypto.instance.newRecoveryCode() : '';
      final confirmed = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
        title: Text(setup ? t('রিকভারি কী সংরক্ষণ করুন', 'Save your recovery key') : t('চ্যাট ফিরিয়ে আনুন', 'Restore chats')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(setup ? t('এই কী পাসওয়ার্ড ম্যানেজারে রাখুন। নতুন ফোনে পুরোনো ফোন ছাড়াই এটি দিয়ে চ্যাট খুলবেন।', 'Save this key in your password manager. It opens your backed-up chats on a new phone.')
              : t('আপনার সংরক্ষিত রিকভারি কী পেস্ট করুন।', 'Paste your saved recovery key.')),
          const SizedBox(height: 12),
          if (setup) ...[SelectableText(code), TextButton.icon(icon: const Icon(Icons.copy), label: Text(t('কপি', 'Copy')), onPressed: () async {
            await Clipboard.setData(ClipboardData(text: code));
            if (dialog.mounted) showMessage(dialog, t('কী কপি হয়েছে', 'Key copied'));
          })] else _RecoveryKeyField(onChanged: (value) => code = value),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(t('বাতিল', 'Cancel'))),
          FilledButton(onPressed: () {
            if (!setup && !RegExp(r'^TK1\.[A-Za-z0-9_-]{43}$').hasMatch(code.trim())) {
              showMessage(dialog, t('সম্পূর্ণ রিকভারি কী পেস্ট করুন।', 'Paste the full recovery key.'), error: true);
              return;
            }
            Navigator.pop(dialog, true);
          }, child: Text(setup ? t('সংরক্ষণ করেছি', 'I saved my key') : t('ফিরিয়ে আনুন', 'Restore'))),
        ],
      ));
      if (confirmed != true || !mounted) return;
      final result = await recoverHistory(chat, code.trim(), setup);
      await _loadBackup();
      if (mounted) { showMessage(context, result.unreadable > 0
          ? t('কিছু বার্তা খোলা যায়নি। যে ডিভাইসে সেগুলো দেখা যায় সেখানে একই কী ব্যবহার করুন।', 'Some messages still need the device that can read them. Use the same recovery key there.')
          : setup ? t('এই ডিভাইসের পাঠযোগ্য চ্যাট ব্যাকআপ হয়েছে। নতুন বার্তাও সংরক্ষিত হবে।', 'Readable chats are backed up. New messages are protected automatically.')
          : t('${result.added}টি বার্তা ফিরেছে।', '${result.added} messages restored.')); }
    } catch (error) {
      if (mounted) {
        showMessage(context, error is FormatException
            ? t('কী মিলছে না। সংরক্ষিত কীটি আবার পেস্ট করুন।', 'Key does not match. Paste the saved key again.')
            : error is ApiError && error.code == 'hosting_verification'
                ? error.message
                : t('সম্পূর্ণ হয়নি। আবার চেষ্টা করুন।', 'Could not finish. Try again.'), error: true);
      }
    } finally { if (mounted) setState(() => transferring = false); }
  }

  Future<void> _requestHistory() async {
    try {
      await api.post('/chat/history/requests');
      if (mounted) setState(() => historyPending = true);
    } catch (error) {
      if (mounted) showMessage(context, '$error', error: true);
    }
  }

  Future<void> _transfer() async {
    final t = context.read<Prefs>().t;
    final chat = context.read<Chat>();
    var code = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t('চ্যাট ইতিহাস পাঠান', 'Send chat history')),
        content: TextField(
          onChanged: (value) => code = value,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(labelText: t('অন্য ডিভাইসের কোড', 'Other device’s code')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(t('বাতিল', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(t('পাঠান', 'Send'))),
        ],
      ),
    );
    if (!mounted || confirmed != true || code.trim().isEmpty) return;
    await _sendHistory(chat, code);
  }

  Future<void> _sendHistory(Chat chat, String code) async {
    final t = context.read<Prefs>().t;
    setState(() => transferring = true);
    try {
      final result = await transferHistory(chat, code);
      if (!mounted) return;
      final prefs = context.read<Prefs>();
      final added = digits('${result.added}', prefs);
      final unreadable = digits('${result.unreadable}', prefs);
      showMessage(context, t('$addedটি বার্তার চাবি পাঠানো হয়েছে। $unreadableটি খোলা যায়নি।', 'Transferred $added message keys. $unreadable could not be opened.'));
      await _loadHistoryRequests();
    } catch (_) {
      if (mounted) showMessage(context, t('পাঠানো যায়নি। অন্য ডিভাইসের কোড যাচাই করে আবার চেষ্টা করুন।', 'Transfer failed. Check the code from your other device and try again.'), error: true);
    } finally {
      if (mounted) setState(() => transferring = false);
    }
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (devicesFailed) setState(() => devicesFailed = false);
    try {
      final r = await api.get('/auth/devices');
      if (mounted) setState(() => devices = (r['devices'] as List).cast<Json>());
    } catch (_) {
      if (mounted) setState(() => devicesFailed = true);
    }
    await Future.wait([_loadHistoryRequests(), _loadBackup()]);
  }

  Future<void> _loadBackup() async {
    try {
      final result = await retryTemporary(() => api.get('/chat/history/backup'));
      if (mounted) {
        setState(() {
          backupComplete = result['backup'] == null ? null : result['complete'] == true;
          backupStatusFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => backupStatusFailed = true);
    }
  }

  Future<void> _loadHistoryRequests() async {
    try {
      final result = await api.get('/chat/history/requests');
      if (mounted) {
        setState(() {
          historyRequests = (result['incoming'] as List).cast<Json>();
          historyPending = result['pending'] == true;
        });
      }
    } catch (_) {}
  }

  Future<void> _approveHistory(Json request, String deviceName) async {
    final t = context.read<Prefs>().t;
    final chat = context.read<Chat>();
    var code = '';
    final approved = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
      title: Text(t('চ্যাট ইতিহাস পাঠাবেন?', 'Share encrypted history?')),
      content: TextField(
        onChanged: (value) => code = value,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: t('নতুন ডিভাইসের কোড', 'New device’s code'), helperText: deviceName),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(t('বাতিল', 'Cancel'))),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(t('অনুমোদন দিন', 'Approve'))),
      ],
    ));
    if (!mounted || approved != true) return;
    if (code.replaceAll(RegExp(r'\s'), '') != historyApprovalCode(request['identityKey'] as String)) {
      showMessage(context, t('যাচাই কোড মিলছে না।', 'The verification code does not match.'), error: true);
      return;
    }
    await _sendHistory(chat, '${request['deviceId']}.${request['identityKey']}');
  }

  Future<void> _signOutDevice(Json device) async {
    final t = context.read<Prefs>().t;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t('ডিভাইস থেকে সাইন আউট করবেন?', 'Sign out this device?')),
        content: Text("${device['name']}\n\n${t('এই ডিভাইসে পড়া যায় এমন বার্তা আগে চ্যাট ব্যাকআপে সংরক্ষণ করুন।', 'Back up any chats that you can only open on this device before signing it out.') }"),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(t('বাতিল', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(t('সাইন আউট', 'Sign out'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await api.delete('/auth/devices/${device['id']}');
      await load();
    } catch (error) {
      if (mounted) showMessage(context, '$error', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final ownKey = context.watch<Session>().keys?.publicKey;
    return Scaffold(
      appBar: AppBar(title: PageTitle(widget.historyFirst ? t('চ্যাট রিকভারি', 'Chat recovery') : t('ডিভাইস', 'Devices')), actions: [
        IconButton(tooltip: t('রিফ্রেশ করুন', 'Refresh'), onPressed: load, icon: const Icon(LucideIcons.refreshCw)),
      ]),
      body: Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child:
        ListView(padding: EdgeInsets.only(top: 8, bottom: 16 + MediaQuery.paddingOf(context).bottom), children: [
              if (!widget.historyFirst) ...[
              _SettingsIntro(icon: LucideIcons.monitorSmartphone, title: t('সংযুক্ত ডিভাইস', 'Signed-in devices'),
                description: t('একসঙ্গে সর্বোচ্চ তিনটি ডিভাইস সক্রিয় থাকবে।', 'Up to three devices can stay signed in.')),
              if (devicesFailed)
                Center(child: OutlinedButton.icon(onPressed: load, icon: const Icon(LucideIcons.refreshCw),
                  label: Text(t('ডিভাইস আবার লোড করুন', 'Retry loading devices'))))
              else if (devices == null)
                const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()),
              if (devices?.isNotEmpty == true) _Section(children: [
              for (final d in devices ?? const <Json>[])
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: p.brandSoft,
                    child: Icon(d['platform'] == 'web' ? LucideIcons.monitor : LucideIcons.smartphone, color: p.brand, size: 20),
                  ),
                  title: Text(d['name'] as String? ?? ''),
                  subtitle: Text([
                    if (d['current'] == true) t('এই ডিভাইস', 'This device'),
                    switch (d['platform']) { 'android' => 'Android', 'ios' => 'iOS', 'web' => 'Web', _ => 'Desktop' },
                    '${t('সংযুক্ত', 'Linked')} ${listTime(DateTime.parse(d['createdAt'] as String).toLocal(), prefs)}',
                    '${t('সর্বশেষ সক্রিয়', 'Last active')} ${listTime(DateTime.parse(d['lastActiveAt'] as String).toLocal(), prefs)}',
                  ].join(' · '), style: TextStyle(color: d['current'] == true ? p.success : p.subtle)),
                  trailing: d['current'] == true
                      ? null
                      : IconButton(
                          icon: Icon(LucideIcons.logOut, color: p.danger),
                          tooltip: t('এই ডিভাইস থেকে সাইন আউট', 'Sign out this device'),
                          onPressed: () => _signOutDevice(d),
                        ),
                ),
              ]),
              ],
              if (widget.historyFirst)
                _SettingsIntro(icon: LucideIcons.history, title: t('পুরোনো বার্তা ফিরিয়ে আনুন', 'Restore older messages'),
                  description: t('ব্যাকআপ PIN থাকলে নিচে দিন। PIN না থাকলে অন্য উপায় থেকে পুরোনো ডিভাইসে অনুরোধ পাঠাতে পারবেন।', 'Use your backup PIN below. If you don’t have one, open Other ways to restore to request access from an older device.')),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: BackupPinSection(onChanged: _loadBackup)),
              if (transferring) const LinearProgressIndicator(),
              for (final request in historyRequests)
                if ((devices ?? const <Json>[]).where((d) => d['id'] == request['deviceId']).firstOrNull case final device?)
                  ListTile(
                    leading: const Icon(LucideIcons.shieldCheck),
                    title: Text(t('চ্যাট ইতিহাসের অনুরোধ', 'History restore request')),
                    subtitle: Text(device['name'] as String),
                    onTap: transferring ? null : () => _approveHistory(request, device['name'] as String),
                  ),
              ExpansionTile(
                leading: const Icon(LucideIcons.ellipsis),
                title: Text(t('অন্য উপায়ে ফিরিয়ে আনুন', 'Other ways to restore')),
                children: [
              ListTile(leading: const Icon(LucideIcons.keyRound), title: Text(t('রিকভারি কী ব্যবহার করুন', 'Use a recovery key')),
                onTap: transferring || backupComplete == null ? null : _backup),
              ListTile(
                leading: const Icon(LucideIcons.smartphone),
                title: Text(t('পুরোনো ডিভাইসে অনুরোধ পাঠান', 'Request from an older device')),
                onTap: transferring || historyPending ? null : _requestHistory,
              ),
              if (historyPending && ownKey != null)
                Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: SelectableText('${t('এই ডিভাইসের যাচাই কোড', 'This device’s verification code')} ${historyApprovalCode(ownKey)}')),
              ExpansionTile(title: Text(t('ম্যানুয়াল ট্রান্সফার', 'Manual transfer')), children: [ListTile(
                leading: const Icon(LucideIcons.copy),
                title: Text(t('এই ডিভাইসের কোড কপি করুন', 'Copy this device’s code')),
                onTap: () async {
                  final code = historyTransferCode(context.read<Session>());
                  if (code == null) return;
                  await Clipboard.setData(ClipboardData(text: code));
                  if (context.mounted) showMessage(context, t('এই ডিভাইসের কোড কপি হয়েছে', 'Device code copied'));
                },
              ),
              ListTile(
                leading: const Icon(LucideIcons.send),
                title: Text(t('চ্যাট ইতিহাস পাঠান', 'Send chat history')),
                enabled: !transferring,
                onTap: transferring ? null : _transfer,
              )]),
                ],
              ),
            ]))),
    );
  }
}

class _RecoveryKeyField extends StatefulWidget {
  const _RecoveryKeyField({required this.onChanged});
  final ValueChanged<String> onChanged;

  @override
  State<_RecoveryKeyField> createState() => _RecoveryKeyFieldState();
}

class _RecoveryKeyFieldState extends State<_RecoveryKeyField> {
  final controller = TextEditingController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.read<Prefs>().t;
    return TextField(
      controller: controller,
      autocorrect: false,
      enableSuggestions: false,
      onChanged: widget.onChanged,
      decoration: InputDecoration(
        labelText: t('রিকভারি কী', 'Recovery key'),
        hintText: 'TK1.…',
        suffixIcon: IconButton(
          tooltip: t('কী পেস্ট করুন', 'Paste key'),
          icon: const Icon(Icons.content_paste),
          onPressed: () async {
            final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
            if (!mounted || text == null) return;
            controller.text = text;
            widget.onChanged(text);
          },
        ),
      ),
    );
  }
}
