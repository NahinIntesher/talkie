import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../chat/link_preview.dart';
import '../core/config.dart';
import '../core/prefs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class SocialVideoScreen extends StatefulWidget {
  const SocialVideoScreen({super.key, required this.preview});
  final LinkPreview preview;

  @override
  State<SocialVideoScreen> createState() => _SocialVideoScreenState();
}

class _SocialVideoScreenState extends State<SocialVideoScreen> {
  late final WebViewController controller;
  late final Uri player;
  bool loading = true;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    final video = widget.preview.socialVideo!;
    player = video.facebookPlayer ?? Uri.parse(Config.asset('/video-player')).replace(queryParameters: {
      'kind': video.kind, 'id': video.id, 'lang': context.read<Prefs>().locale,
    });
    controller = WebViewController();
    unawaited(_configure());
  }

  Future<void> _configure() async {
    try {
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setBackgroundColor(const Color(0xff080a0e));
      await controller.setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          final url = Uri.tryParse(request.url);
          if (url == null) return NavigationDecision.prevent;
          if (request.isMainFrame) {
            return url == player ? NavigationDecision.navigate : NavigationDecision.prevent;
          }
          return url.scheme == 'https' || url == Uri.parse('about:blank') ? NavigationDecision.navigate : NavigationDecision.prevent;
        },
        onPageFinished: (_) { if (mounted) setState(() => loading = false); },
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && mounted) setState(() { loading = false; failed = true; });
        },
        onHttpError: (error) {
          if (error.request?.uri == player && mounted) setState(() { loading = false; failed = true; });
        },
      ));
      if (mounted) await controller.loadRequest(player);
    } catch (_) {
      if (mounted) setState(() { loading = false; failed = true; });
    }
  }

  Future<void> _openSource() async {
    try {
      if (await launchUrl(widget.preview.url, mode: LaunchMode.externalApplication)) return;
    } catch (_) { /* The provider app or browser may be unavailable. */ }
    if (mounted) showMessage(context, context.read<Prefs>().t('লিংকটি খোলা যায়নি', 'Couldn’t open this link'), error: true);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Prefs>().t;
    final provider = widget.preview.socialVideo!.provider;
    final p = context.palette;
    return Scaffold(
      backgroundColor: const Color(0xff080a0e),
      appBar: AppBar(titleSpacing: 0, title: Text(widget.preview.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      bottomNavigationBar: ColoredBox(color: p.surface, child: SafeArea(top: false, child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 5, 12, 5),
        child: Row(children: [
          Icon(LucideIcons.play, size: 17, color: p.muted),
          const SizedBox(width: 8),
          Expanded(child: Text(provider, style: TextStyle(color: p.text, fontWeight: FontWeight.w500))),
          TextButton.icon(onPressed: _openSource, icon: const Icon(LucideIcons.externalLink, size: 17),
            label: Text(t('$provider-এ খুলুন', 'Open on $provider'))),
        ]),
      ))),
      body: SafeArea(top: false, child: Stack(fit: StackFit.expand, children: [
        if (!failed) WebViewWidget(controller: controller),
        if (loading) const IgnorePointer(child: Center(child: CircularProgressIndicator(color: Colors.white70))),
        if (failed) Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(t('ভিডিওটি চালু হয়নি।', 'The video couldn’t be loaded.'), style: const TextStyle(color: Colors.white)),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: () {
            setState(() { loading = true; failed = false; });
            unawaited(controller.loadRequest(player).catchError((Object _) {
              if (mounted) setState(() { loading = false; failed = true; });
            }));
          }, child: Text(t('আবার চেষ্টা করুন', 'Try again'), style: const TextStyle(color: Colors.white))),
        ]))),
      ])),
    );
  }
}
