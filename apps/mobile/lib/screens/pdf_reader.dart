import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_filex/open_filex.dart';
import 'package:pdfx/pdfx.dart';
import 'package:provider/provider.dart';

import '../chat/media.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class PdfReader extends StatefulWidget {
  const PdfReader({super.key, required this.attachment});
  final Json attachment;

  @override
  State<PdfReader> createState() => _PdfReaderState();
}

class _PdfReaderState extends State<PdfReader> {
  late PdfControllerPinch controller;
  int readerRevision = 0;
  int page = 1;
  int pages = 0;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    controller = _newController();
  }

  PdfControllerPinch _newController() => PdfControllerPinch(
    document: Media.open(widget.attachment).then((file) => PdfDocument.openFile(file.path)),
  );

  void _retry() {
    final previous = controller;
    setState(() {
      pages = 0;
      page = 1;
      readerRevision++;
      controller = _newController();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _openOutside() async {
    try {
      final copy = await Media.openNamed(widget.attachment);
      if (!mounted) return;
      final result = await OpenFilex.open(copy.path, type: 'application/pdf');
      if (result.type != ResultType.done) throw StateError('External viewer unavailable');
    } catch (_) {
      if (mounted) showMessage(context, context.read<Prefs>().t('PDF খোলা যায়নি', 'Couldn’t open PDF'), error: true);
    }
  }

  Future<void> _save() async {
    setState(() => saving = true);
    final t = context.read<Prefs>().t;
    try {
      await Media.saveAttachment(widget.attachment, AttachmentDestination.downloads);
      if (mounted) showMessage(context, t('ডাউনলোডে সেভ হয়েছে', 'Saved to Downloads'));
    } catch (_) {
      if (mounted) showMessage(context, t('PDF সেভ করা যায়নি', 'Couldn’t save PDF'), error: true);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Prefs>().t;
    final p = context.palette;
    Widget failure() => Center(child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(LucideIcons.fileText, size: 32, color: p.muted),
        const SizedBox(height: 12),
        Text(t('PDF প্রিভিউ খোলা যায়নি।', 'Couldn’t open the PDF preview.'), textAlign: TextAlign.center),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: _retry,
          child: Text(t('আবার চেষ্টা করুন', 'Try again')),
        ),
      ]),
    ));

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Text(widget.attachment['name'] as String? ?? 'PDF', maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (Media.canExport) IconButton(
            tooltip: t('PDF ডাউনলোড করুন', 'Download PDF'),
            onPressed: saving ? null : _save,
            icon: saving ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(LucideIcons.download, size: 20),
          ),
          IconButton(tooltip: t('অন্য অ্যাপে PDF খুলুন', 'Open PDF in another app'),
            onPressed: _openOutside, icon: const Icon(LucideIcons.externalLink, size: 20)),
        ],
      ),
      body: Column(children: [
        Expanded(child: ColoredBox(color: p.surface3, child: PdfViewPinch(
          key: ValueKey(readerRevision),
          controller: controller,
          padding: 12,
          onDocumentLoaded: (doc) { if (mounted) setState(() => pages = doc.pagesCount); },
          onPageChanged: (number) { if (mounted) setState(() => page = number); },
          builders: PdfViewPinchBuilders<DefaultBuilderOptions>(
            options: const DefaultBuilderOptions(),
            documentLoaderBuilder: (_) => const Center(child: CircularProgressIndicator()),
            errorBuilder: (_, _) => failure(),
          ),
        ))),
        if (pages > 0) SafeArea(top: false, child: ColoredBox(
          color: p.surface,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(tooltip: t('আগের পৃষ্ঠা', 'Previous page'),
              onPressed: page <= 1 ? null : () => controller.jumpToPage(page - 1), icon: const Icon(LucideIcons.chevronLeft)),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text('$page / $pages')),
            IconButton(tooltip: t('পরের পৃষ্ঠা', 'Next page'),
              onPressed: page >= pages ? null : () => controller.jumpToPage(page + 1), icon: const Icon(LucideIcons.chevronRight)),
          ]),
        )),
      ]),
    );
  }
}
