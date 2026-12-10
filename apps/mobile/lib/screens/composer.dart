import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mime/mime.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';
import 'package:video_player/video_player.dart';

import '../chat/chat.dart';
import '../chat/mentions.dart';
import '../chat/media.dart';
import '../chat/models.dart';
import '../core/api.dart';
import '../core/prefs.dart';
import '../ui/format.dart';
import '../ui/emoji_panel.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class Composer extends StatefulWidget {
  const Composer({super.key, required this.conversationId, this.replyTo, this.editing, this.selecting = false, required this.onCancel});
  final bool selecting;
  final String conversationId;
  final ChatMessage? replyTo;
  final ChatMessage? editing;
  final VoidCallback onCancel;
  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final text = _MentionController();
  final focus = FocusNode();
  bool typing = false;
  final recorder = AudioRecorder();
  bool recording = false;
  bool recordingBusy = false;
  bool recordingPaused = false;
  bool holdingMic = false;
  bool? finishAfterStart;
  bool emoji = false;
  final recordClock = Stopwatch();
  final levels = <double>[];
  final sampleCount = ValueNotifier(0);
  final elapsedSeconds = ValueNotifier(0);
  StreamSubscription<Amplitude>? ampSub;
  Timer? recordTick;

  Chat get chat => context.read<Chat>();
  late final Chat _chat;
  String t(String bn, String en) => context.read<Prefs>().t(bn, en);

  @override
  void initState() {
    super.initState();
    _chat = chat;
    text.text = _chat.drafts[widget.conversationId] ?? '';
    // The keyboard and the emoji panel take turns.
    focus.addListener(() {
      if (focus.hasFocus && emoji) setState(() => emoji = false);
    });
  }

  void toggleEmoji() {
    if (emoji) {
      focus.requestFocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    } else {
      focus.unfocus();
      setState(() => emoji = true);
    }
  }

  void insertEmoji(String value) {
    final sel = text.selection;
    final start = sel.isValid ? sel.start : text.text.length;
    final end = sel.isValid ? sel.end : text.text.length;
    text.value = TextEditingValue(text: text.text.replaceRange(start, end, value), selection: TextSelection.collapsed(offset: start + value.length));
    _onChanged(text.text);
    setState(() {});
  }

  static final _mentionAt = RegExp(r'(?:^|[\s(])@([^\s@]{0,40})$');

  /// Group members matching an @word being typed right before the cursor.
  List<String> _mentionCandidates() {
    if (chat.conversations[widget.conversationId]?.isGroup != true) return const [];
    final members = chat.members[widget.conversationId] ?? const <Member>[];
    final sel = text.selection;
    if (!sel.isValid || !sel.isCollapsed) return const [];
    final match = _mentionAt.firstMatch(text.text.substring(0, sel.start));
    if (match == null) return const [];
    final query = match[1]!.toLowerCase();
    return [
      if ('all'.startsWith(query)) 'all',
      for (final m in members)
        if (m.userId != chat.me)
          if (chat.profiles[m.userId] case final profile?)
            if (mentionLabel(profile, text.aliases).isNotEmpty &&
                [profile.name, profile.displayName, profile.username].any((name) => name.toLowerCase().contains(query))) m.userId,
    ].take(6).toList();
  }

  void _mention(String userId) {
    final sel = text.selection;
    if (!sel.isValid || !sel.isCollapsed) return;
    final before = text.text.substring(0, sel.start);
    if (!_mentionAt.hasMatch(before)) return;
    final at = before.lastIndexOf('@');
    final profile = chat.profiles[userId];
    final name = userId == 'all' ? 'all' : profile == null ? '' : mentionLabel(profile, text.aliases);
    if (name.isEmpty) return;
    final head = '${before.substring(0, at)}@$name ';
    text.value = TextEditingValue(text: head + text.text.substring(sel.start), selection: TextSelection.collapsed(offset: head.length));
    _onChanged(text.text);
  }

  void backspace() {
    final sel = text.selection;
    final end = sel.isValid ? sel.end : text.text.length;
    if (end == 0) return;
    final before = text.text.substring(0, end).characters.skipLast(1).toString();
    text.value = TextEditingValue(text: before + text.text.substring(end), selection: TextSelection.collapsed(offset: before.length));
    _onChanged(text.text);
    setState(() {});
  }

  @override
  void didUpdateWidget(Composer old) {
    super.didUpdateWidget(old);
    if (widget.editing != null && old.editing?.id != widget.editing!.id) {
      text.text = widget.editing!.text ?? '';
      focus.requestFocus();
    }
    if (widget.replyTo != null && old.replyTo?.id != widget.replyTo!.id) focus.requestFocus();
  }

  @override
  void dispose() {
    if (typing) _chat.setTyping(widget.conversationId, false);
    if (widget.editing == null) {
      final owner = _chat, id = widget.conversationId, value = text.text;
      // Not during unmount: the chat list rebuilds on this.
      Future.microtask(() => owner.setDraft(id, value));
    }
    ampSub?.cancel();
    recordTick?.cancel();
    sampleCount.dispose();
    elapsedSeconds.dispose();
    recorder.dispose();
    text.dispose();
    focus.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    final active = value.trim().isNotEmpty;
    if (active != typing || active) {
      if (active != typing) chat.setTyping(widget.conversationId, active);
      typing = active;
    }
    setState(() {});
  }

  void _fail(Object err) {
    if (!mounted) return;
    final message = switch (err) {
      ApiError(status: 0) => t('সংযোগ পাওয়া যাচ্ছে না। আবার চেষ্টা করুন।', 'Connection unavailable. Try again.'),
      ApiError(code: 'unavailable') => t('বার্তা পাঠানোর সেবা এখন ব্যস্ত। আবার চেষ্টা করুন।', 'Messaging is temporarily unavailable. Try again.'),
      ApiError(:final message) => message,
      _ => t('পাঠানো যায়নি', 'Could not send'),
    };
    showMessage(context, message, error: true);
  }

  Future<void> send() async {
    final value = text.text.trim();
    if (value.isEmpty) return;
    HapticFeedback.selectionClick();
    final editing = widget.editing;
    final replyTo = widget.replyTo;
    text.clear();
    chat.drafts.remove(widget.conversationId);
    typing = false;
    chat.setTyping(widget.conversationId, false);
    widget.onCancel();
    setState(() {});
    try {
      if (editing != null) {
        await chat.editText(widget.conversationId, editing.id, value);
      } else {
        await chat.sendText(widget.conversationId, value, replyToId: replyTo?.id);
      }
    } catch (err) {
      _fail(err);
    }
  }

  /// Uploads a file (encrypted) and sends it.
  Future<void> sendFile(Uint8List bytes, {required String kind, required String name, required String mime, Json extra = const {}, String? caption}) async {
    final replyTo = widget.replyTo;
    widget.onCancel();
    final preview = {'mediaId': 'local-${DateTime.now().microsecondsSinceEpoch}', 'key': '', 'header': '', 'mime': mime, 'name': name, 'size': bytes.length, ...extra};
    try {
      await chat.sendWithUpload(
        widget.conversationId,
        kind,
        {'v': 1, if (caption != null && caption.isNotEmpty) 'text': caption, 'attachments': [preview]},
        (localId) async {
          chat.setProgress(localId, 0);
          final uploaded = await Media.uploadEncrypted(bytes, 'message', onProgress: (f) => chat.setProgress(localId, f));
          return (body: {'attachments': [{...preview, 'mediaId': uploaded.mediaId, 'key': uploaded.key, 'header': uploaded.header}]}, mediaIds: [uploaded.mediaId]);
        },
        replyToId: replyTo?.id,
      );
    } catch (err) {
      _fail(err);
    }
  }

  Future<void> pickCamera() async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2560, maxHeight: 2560, imageQuality: 86);
      if (picked != null && mounted) await _sendPicked(picked, false);
    } catch (error) {
      _fail(error);
    }
  }

  Future<void> pickGallery() async {
    bool isVideo(XFile file) => (file.mimeType ?? lookupMimeType(file.path) ?? '').startsWith('video/');
    try {
      final picked = await ImagePicker().pickMultipleMedia(maxWidth: 2560, maxHeight: 2560, imageQuality: 86, limit: 10);
      if (!mounted || picked.isEmpty) return;
      if (picked.length == 1) {
        await _sendPicked(picked.single, isVideo(picked.single));
      } else {
        await _sendAlbum(picked, isVideo);
      }
    } catch (error) {
      _fail(error);
    }
  }

  Future<void> _sendAlbum(List<XFile> photos, bool Function(XFile) isVideo) async {
    final client = chat;
    final conversation = widget.conversationId;
    final replyId = widget.replyTo?.id;
    final previews = <Json>[];
    final batch = DateTime.now().microsecondsSinceEpoch;
    for (var i = 0; i < photos.length; i++) {
      final photo = photos[i];
      final bytes = await photo.readAsBytes();
      final video = isVideo(photo);
      final info = await _visualMetadata(photo, bytes, video);
      previews.add({'mediaId': 'local-$batch-$i', 'key': '', 'header': '',
        'mime': photo.mimeType ?? lookupMimeType(photo.path) ?? (video ? 'video/mp4' : 'image/jpeg'), 'name': photo.name,
        'size': bytes.length, ...info});
    }
    if (mounted) widget.onCancel();
    final attachments = <Json>[];
    final ids = <String>[];
    await client.sendWithUpload(conversation, photos.every(isVideo) ? 'video' : 'image', {'v': 1, 'attachments': previews}, (localId) async {
      client.setProgress(localId, attachments.length / photos.length);
      for (var i = attachments.length; i < photos.length; i++) {
        final uploaded = await Media.uploadEncrypted(await photos[i].readAsBytes(), 'message',
          onProgress: (progress) => client.setProgress(localId, (i + progress) / photos.length));
        attachments.add({...previews[i], 'mediaId': uploaded.mediaId, 'key': uploaded.key, 'header': uploaded.header});
        ids.add(uploaded.mediaId);
      }
      return (body: {'attachments': attachments}, mediaIds: ids);
    }, replyToId: replyId);
  }

  Future<void> _sendPicked(XFile picked, bool video) async {
    final bytes = await picked.readAsBytes();
    final name = picked.name;
    final mime = picked.mimeType ?? lookupMimeType(picked.path) ?? (video ? 'video/mp4' : 'image/jpeg');
    final extra = await _visualMetadata(picked, bytes, video);
    if (!mounted) return;
    await sendFile(bytes, kind: video ? 'video' : 'image', name: name, mime: mime, extra: extra);
  }

  Future<Json> _visualMetadata(XFile picked, Uint8List bytes, bool video) async {
    if (video) {
      final extra = <String, dynamic>{};
      final c = VideoPlayerController.file(File(picked.path));
      try {
        await c.initialize().timeout(const Duration(seconds: 5));
        extra.addAll({'width': c.value.size.width.round(), 'height': c.value.size.height.round(), 'durationMs': c.value.duration.inMilliseconds});
      } catch (_) {
      } finally {
        c.dispose();
      }
      // A small still of the first frame goes with the message, so the other side sees the video before it loads.
      final still = await Media.videoFrame(picked.path, size: 120, quality: 60);
      if (still != null) {
        extra['thumb'] = 'data:image/jpeg;base64,${base64Encode(still.bytes)}';
        extra['width'] = still.width;
        extra['height'] = still.height;
      }
      return extra;
    } else {
      final info = await Media.describeImage(bytes);
      return {'width': info.width, 'height': info.height, 'thumb': info.thumb};
    }
  }

  Future<void> pickDocument() async {
    final result = await FilePicker.pickFiles();
    if (result.isEmpty) return;
    final file = result.first;
    final mime = lookupMimeType(file.name) ?? 'application/octet-stream';
    if (!mounted) return;
    if (mime == 'application/pdf') {
      final t = context.read<Prefs>().t;
      final confirmed = await showModalBottomSheet<bool>(
        context: context,
        showDragHandle: true,
        builder: (sheet) => SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(t('PDF পাঠান', 'Send PDF'), style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: 12),
            ListTile(
              tileColor: sheet.palette.surface2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              leading: const Icon(LucideIcons.fileText, color: Color(0xff993e53)),
              title: Text(file.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: const Text('PDF'),
            ),
            const SizedBox(height: 14),
            GradientButton(label: t('পাঠান', 'Send'), icon: LucideIcons.send, onPressed: () => Navigator.pop(sheet, true)),
          ]),
        )),
      );
      if (confirmed != true || !mounted) return;
    }
    final bytes = await file.xFile.readAsBytes();
    if (!mounted) return;
    await sendFile(bytes, kind: mime.startsWith('audio/') ? 'audio' : 'document', name: file.name, mime: mime);
  }

  Future<void> createPoll() async {
    final question = TextEditingController();
    final options = [TextEditingController(), TextEditingController()];
    var multiple = false;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, bottomClearance(sheet) + 20),
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(t('পোল', 'Poll'), style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: 16),
              TextField(controller: question, autofocus: true, maxLength: 255, decoration: InputDecoration(hintText: t('প্রশ্ন', 'Question'), counterText: '')),
              const SizedBox(height: 10),
              for (var i = 0; i < options.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextField(
                    controller: options[i],
                    maxLength: 100,
                    onChanged: (_) => setSheet(() {
                      if (i == options.length - 1 && options[i].text.isNotEmpty && options.length < 12) options.add(TextEditingController());
                    }),
                    decoration: InputDecoration(hintText: '${t('বিকল্প', 'Option')} ${digits('${i + 1}', context.read<Prefs>())}', counterText: ''),
                  ),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: multiple,
                onChanged: (v) => setSheet(() => multiple = v),
                title: Text(t('একাধিক উত্তর', 'Multiple answers'), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 8),
              GradientButton(label: t('পাঠান', 'Send'), onPressed: () => Navigator.pop(sheet, true)),
            ]),
          ),
        ),
      ),
    );
    final choices = options.map((o) => o.text.trim()).where((o) => o.isNotEmpty).toList();
    if (ok == true && question.text.trim().isNotEmpty && choices.length >= 2) {
      chat.sendPoll(widget.conversationId, question.text.trim(), choices, multiple).catchError(_fail);
    }
  }

  Future<void> attachMenu() async {
    final p = context.palette;
    final items = [
      (LucideIcons.image, t('গ্যালারি', 'Gallery'), const Color(0xFFD97706), pickGallery),
      (LucideIcons.camera, t('ক্যামেরা', 'Camera'), const Color(0xFFEC4899), pickCamera),
      (LucideIcons.chartBar, t('পোল', 'Poll'), const Color(0xFF10B981), createPoll),
      (LucideIcons.fileText, t('ডকুমেন্ট', 'Document'), const Color(0xFF0EA5E9), pickDocument),
    ];
    final action = await showModalBottomSheet<Future<void> Function()>(
      context: context,
      showDragHandle: true,
      backgroundColor: p.surface,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: LayoutBuilder(builder: (_, constraints) {
            final columns = constraints.maxWidth >= 260 ? 4 : 2;
            final width = (constraints.maxWidth / columns).clamp(0.0, 88.0).toDouble();
            return Wrap(
              alignment: WrapAlignment.spaceEvenly,
              runSpacing: 16,
              children: [
                for (final (icon, label, color, select) in items)
                  SizedBox(
                    width: width,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => Navigator.pop(sheet, select),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Column(children: [
                          Container(width: 52, height: 52, decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(16)), child: Icon(icon, color: color)),
                          const SizedBox(height: 6),
                          Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: p.text)),
                        ]),
                      ),
                    ),
                  ),
              ],
            );
          }),
        ),
      ),
    );
    if (mounted && action != null) {
      try {
        await action();
      } catch (error) {
        _fail(error);
      }
    }
  }

  // ───────── Voice notes ─────────

  Future<void> startRecording({bool held = false}) async {
    if (recording || recordingBusy) return;
    focus.unfocus();
    setState(() {
      recordingBusy = true;
      holdingMic = held;
      finishAfterStart = null;
      emoji = false;
    });
    try {
      if (!await recorder.hasPermission()) {
        if (mounted) showMessage(context, t('মাইক্রোফোনের অনুমতি দিন', 'Allow microphone access to record'), error: true);
        return;
      }
      final dir = await getTemporaryDirectory();
      if (!mounted) return;
      final path = '${dir.path}/voice-${DateTime.now().microsecondsSinceEpoch}.m4a';
      await recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100, numChannels: 1), path: path);
      if (!mounted) return;
      chat.stopVoice(widget.conversationId);
      HapticFeedback.mediumImpact();
      levels.clear();
      sampleCount.value = 0;
      elapsedSeconds.value = 0;
      recordClock..reset()..start();
      ampSub = recorder.onAmplitudeChanged(const Duration(milliseconds: 70)).listen((a) {
        if (!mounted || !recordClock.isRunning || !a.current.isFinite) return;
        levels.add(((a.current + 60) / 60).clamp(0, 1) * 100);
        sampleCount.value = levels.length;
      });
      recordTick = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!mounted || !recordClock.isRunning) return;
        final seconds = recordClock.elapsed.inSeconds;
        elapsedSeconds.value = seconds;
        if (seconds >= 15 * 60) unawaited(stopRecording(send: true));
      });
      setState(() => recording = true);
    } catch (_) {
      if (mounted) showMessage(context, t('রেকর্ডিং শুরু হয়নি', 'Couldn’t start recording'), error: true);
    } finally {
      if (mounted) {
        setState(() {
          recordingBusy = false;
          if (!recording) holdingMic = false;
        });
        final finish = finishAfterStart;
        finishAfterStart = null;
        if (recording && finish != null) await stopRecording(send: finish);
      }
    }
  }

  Future<void> pauseRecording() async {
    if (!recording || recordingBusy) return;
    setState(() => recordingBusy = true);
    try {
      if (recordingPaused) {
        await recorder.resume();
        recordClock.start();
      } else {
        await recorder.pause();
        recordClock.stop();
        if (mounted) elapsedSeconds.value = recordClock.elapsed.inSeconds;
      }
      if (mounted) setState(() => recordingPaused = !recordingPaused);
    } catch (_) {
      if (mounted) showMessage(context, t('রেকর্ডিং বদলানো যায়নি', 'Couldn’t change recording state'), error: true);
    } finally {
      if (mounted) setState(() => recordingBusy = false);
    }
  }

  void finishHold(bool send) {
    if (!holdingMic) return;
    setState(() => holdingMic = false);
    if (recording) {
      unawaited(stopRecording(send: send));
    } else if (recordingBusy) {
      finishAfterStart = send;
    }
  }

  Future<void> stopRecording({required bool send}) async {
    if (!recording || recordingBusy) return;
    setState(() => recordingBusy = true);
    recordClock.stop();
    final milliseconds = recordClock.elapsedMilliseconds;
    String? path;
    try {
      if (send && milliseconds >= 700) {
        path = await recorder.stop();
        if (path != null && mounted) {
          final bytes = await File(path).readAsBytes();
          final waveform = List.generate(48, (index) {
            if (levels.isEmpty) return 20;
            final from = index * levels.length ~/ 48;
            final to = max(from + 1, (index + 1) * levels.length ~/ 48);
            return levels.sublist(from, to).reduce(max).round();
          });
          if (mounted) {
            unawaited(sendFile(bytes, kind: 'voice', name: 'voice-note.m4a', mime: 'audio/mp4',
              extra: {'durationMs': milliseconds, 'waveform': waveform}));
          }
        }
      } else {
        await recorder.cancel();
      }
    } catch (error) {
      _fail(error);
    } finally {
      recordTick?.cancel();
      await ampSub?.cancel();
      if (path != null) unawaited(File(path).delete().then<void>((_) {}, onError: (Object _) {}));
      if (mounted) {
        setState(() {
          recording = false;
          recordingPaused = false;
          recordingBusy = false;
          holdingMic = false;
        });
      }
    }
  }

  Widget recordingControls(Palette p) => Row(children: [
    IconButton(
      tooltip: t('রেকর্ডিং মুছুন', 'Delete recording'),
      onPressed: recordingBusy ? null : () => stopRecording(send: false),
      icon: Icon(LucideIcons.trash2, color: p.danger),
    ),
    if (holdingMic) ...[
      const Spacer(),
      Flexible(child: Text(t('মুছতে বামে টানুন', 'Slide left to cancel'), overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 12))),
      const SizedBox(width: 8),
      Tooltip(message: t('লক করতে উপরে টানুন', 'Slide up to lock'), child: Icon(LucideIcons.lockOpen, size: 16, color: p.muted)),
      const SizedBox(width: 9),
    ] else
      Expanded(child: TextButton.icon(
        style: TextButton.styleFrom(foregroundColor: p.text),
        onPressed: recordingBusy ? null : pauseRecording,
        icon: Icon(recordingPaused ? LucideIcons.mic : LucideIcons.pause, size: 19),
        label: Text(recordingPaused ? t('চালিয়ে যান', 'Resume') : t('বিরতি', 'Pause')),
      )),
  ]);

  @override
  Widget build(BuildContext context) {
    text.aliases = context.watch<Chat>().groupMentionAliases(widget.conversationId);
    final p = context.palette;
    final chat = context.read<Chat>();
    final prefs = context.read<Prefs>();
    final hasText = text.text.trim().isNotEmpty;
    final quoted = widget.editing ?? widget.replyTo;
    final shadow = [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 12, offset: const Offset(0, 3))];
    final mentions = emoji || recording ? const <String>[] : _mentionCandidates();
    return PopScope(
      canPop: !emoji || widget.selecting,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && emoji && !widget.selecting) setState(() => emoji = false);
      },
      child: SafeArea(
        top: false,
        bottom: !emoji,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (mentions.isNotEmpty)
            Container(
              margin: const EdgeInsets.fromLTRB(10, 8, 10, 0),
              constraints: const BoxConstraints(maxHeight: 232),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), boxShadow: shadow),
              child: Material(
                color: p.surface,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 6), children: [
                    for (final id in mentions)
                      ListTile(
                        dense: true,
                        leading: id == 'all'
                            ? SizedBox.square(dimension: 34, child: Icon(LucideIcons.users, color: p.brand, size: 20))
                            : Avatar(name: chat.nameOf(id), url: chat.profiles[id]?.avatarUrl, size: 34),
                        title: Text(id == 'all' ? '@all' : chat.nameOf(id), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text)),
                        subtitle: (chat.profiles[id]?.username ?? '').isEmpty ? null : Text('@${chat.profiles[id]!.username}', style: TextStyle(color: p.muted, fontSize: 12)),
                        onTap: () => _mention(id),
                      ),
                ]),
              ),
            ),
          if (quoted != null)
            Container(
              margin: const EdgeInsets.fromLTRB(10, 8, 10, 0),
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border(left: BorderSide(color: p.brand, width: 3)), boxShadow: shadow),
              child: Row(children: [
                Icon(widget.editing != null ? LucideIcons.pencil : LucideIcons.reply, size: 18, color: p.brand),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(widget.editing != null ? t('সম্পাদনা', 'Editing') : chat.nameOf(quoted.senderId, you: t('আপনি', 'You')), style: TextStyle(fontWeight: FontWeight.w500, color: p.brand, fontSize: 13)),
                    Text(preview(quoted, chat, prefs), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 13)),
                  ]),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.x, size: 18),
                  onPressed: () {
                    if (widget.editing != null) text.clear();
                    widget.onCancel();
                  },
                ),
              ]),
            ),
          if (recording)
            Container(
              margin: const EdgeInsets.fromLTRB(10, 6, 10, 0),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16)),
              child: Row(children: [
                Icon(recordingPaused ? LucideIcons.pause : LucideIcons.mic,
                  size: 17, color: recordingPaused ? p.muted : p.danger,
                  semanticLabel: recordingPaused ? t('রেকর্ডিং থামানো আছে', 'Recording paused') : t('রেকর্ড হচ্ছে', 'Recording')),
                const SizedBox(width: 8),
                ValueListenableBuilder<int>(valueListenable: elapsedSeconds, builder: (_, seconds, _) => Text(
                  duration(seconds * 1000), style: TextStyle(color: p.text, fontFeatures: const [FontFeature.tabularFigures()]),
                )),
                const SizedBox(width: 10),
                Expanded(child: SizedBox(height: 25, child: LiveVoiceWaveform(
                  samples: levels, sampleCount: sampleCount, color: recordingPaused ? p.muted : p.brand,
                ))),
              ]),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(24), boxShadow: shadow),
                  child: recording
                      ? recordingControls(p)
                      : Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                          IconButton(
                            tooltip: emoji ? t('কিবোর্ড', 'Keyboard') : t('ইমোজি', 'Emoji'),
                            icon: Icon(emoji ? LucideIcons.keyboard : LucideIcons.smile, color: p.muted),
                            onPressed: toggleEmoji,
                          ),
                          Expanded(
                            child: TextField(
                              controller: text,
                              focusNode: focus,
                              minLines: 1,
                              maxLines: 6,
                              textAlignVertical: TextAlignVertical.center,
                              textCapitalization: TextCapitalization.sentences,
                              onChanged: _onChanged,
                              decoration: InputDecoration(
                                hintText: t('বার্তা', 'Message'),
                                filled: false,
                                border: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(vertical: 13),
                              ),
                            ),
                          ),
                          if (widget.editing == null) IconButton(tooltip: t('ফাইল', 'Attach'), visualDensity: VisualDensity.compact, icon: Transform.rotate(angle: -pi / 4, child: Icon(LucideIcons.paperclip, color: p.muted)), onPressed: attachMenu),
                          if (!hasText && widget.editing == null) IconButton(tooltip: t('ক্যামেরা', 'Camera'), visualDensity: VisualDensity.compact, icon: Icon(LucideIcons.camera, color: p.muted), onPressed: pickCamera),
                          const SizedBox(width: 4),
                        ]),
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: hasText ? t('পাঠান', 'Send') : recording ? t('ভয়েস পাঠান', 'Send voice message') : t('ভয়েস রেকর্ড করুন', 'Record voice message'),
                triggerMode: TooltipTriggerMode.manual,
                child: GestureDetector(
                onTap: recordingBusy ? null : hasText ? send : recording ? () => stopRecording(send: true) : startRecording,
                onLongPressStart: hasText || widget.editing != null ? null : (_) => startRecording(held: true),
                onLongPressMoveUpdate: (details) {
                  if (!holdingMic) return;
                  final delta = details.offsetFromOrigin;
                  if (delta.dx < -70 && delta.dx.abs() > delta.dy.abs()) {
                    finishHold(false);
                  } else if (delta.dy < -66 && delta.dy.abs() > delta.dx.abs()) {
                    setState(() => holdingMic = false);
                    HapticFeedback.selectionClick();
                  }
                },
                onLongPressEnd: (_) => finishHold(true),
                onLongPressCancel: () => finishHold(false),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(gradient: p.gradient, shape: BoxShape.circle, boxShadow: [BoxShadow(color: p.brand.withValues(alpha: 0.35), blurRadius: 14, offset: const Offset(0, 5))]),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 160),
                    transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                    child: Icon(
                      hasText ? (widget.editing != null ? LucideIcons.check : LucideIcons.sendHorizontal) : (recording && !holdingMic ? LucideIcons.sendHorizontal : LucideIcons.mic),
                      key: ValueKey('$hasText$recording$holdingMic'),
                      color: Palette.onBrand,
                      size: 22,
                    ),
                  ),
                )),
              ),
            ]),
          ),
          if (emoji) EmojiPanel(onPick: insertEmoji, onBackspace: backspace),
        ]),
      ),
    );
  }
}

class _MentionController extends TextEditingController {
  Map<String, String?> aliases = const {};

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    if (withComposing && value.isComposingRangeValid && !value.composing.isCollapsed) {
      return super.buildTextSpan(context: context, style: style, withComposing: true);
    }
    final mentions = findMentions(text, aliases);
    if (mentions.isEmpty) return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = TextStyle(color: dark ? const Color(0xffffe08a) : const Color(0xff714200), fontWeight: FontWeight.w700);
    final spans = <TextSpan>[];
    var at = 0;
    for (final mention in mentions) {
      spans.add(TextSpan(text: text.substring(at, mention.start)));
      spans.add(TextSpan(text: text.substring(mention.start, mention.end), style: accent));
      at = mention.end;
    }
    spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: spans);
  }
}
