import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../core/prefs.dart';
import '../ui/widgets.dart';

/// Positioned text becomes part of the photo, so every status viewer shows the same result.
class StatusPhotoEditor extends StatefulWidget {
  const StatusPhotoEditor({
    super.key,
    required this.photo,
    required this.pixelSize,
  });

  final MemoryImage photo;
  final Size pixelSize;

  @override
  State<StatusPhotoEditor> createState() => _StatusPhotoEditorState();
}

class _StatusPhotoEditorState extends State<StatusPhotoEditor> {
  final _preview = GlobalKey();
  final _text = TextEditingController();
  Offset _position = const Offset(.5, .5);
  Offset _gesturePosition = const Offset(.5, .5);
  Offset _gestureStart = Offset.zero;
  int _pointerCount = 0;
  double _scale = 1;
  double _gestureScale = 1;
  double _gestureScaleOrigin = 1;
  bool _saving = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _zoom(double factor) =>
      setState(() => _scale = (_scale * factor).clamp(.65, 2.2));

  void _update(ScaleUpdateDetails details, Size frame) {
    // Re-anchor when the second finger lands or lifts. This avoids jumps between drag and pinch.
    if (details.pointerCount != _pointerCount) {
      _pointerCount = details.pointerCount;
      _gesturePosition = _position;
      _gestureStart = details.localFocalPoint;
      _gestureScale = _scale;
      _gestureScaleOrigin = details.scale > 0 ? details.scale : 1;
    }
    final delta = details.localFocalPoint - _gestureStart;
    setState(() {
      _position = Offset(
        (_gesturePosition.dx + delta.dx / frame.width).clamp(0.0, 1.0),
        (_gesturePosition.dy + delta.dy / frame.height).clamp(0.0, 1.0),
      );
      _scale = (_gestureScale * details.scale / _gestureScaleOrigin).clamp(
        .65,
        2.2,
      );
    });
  }

  Future<void> _finish() async {
    if (_saving) return;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    if (_text.text.trim().isEmpty) {
      navigator.pop<Uint8List>(widget.photo.bytes);
      return;
    }
    setState(() => _saving = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || route?.isCurrent == false) return;
      final boundary =
          _preview.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final ratio =
          widget.pixelSize.longestSide.clamp(1.0, 2560.0) /
          boundary.size.longestSide;
      final image = await boundary.toImage(pixelRatio: ratio);
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) throw StateError('Could not render status photo');
        if (mounted && route?.isCurrent != false) {
          navigator.pop<Uint8List>(
            png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
          );
        }
      } finally {
        image.dispose();
      }
    } catch (_) {
      if (!mounted) return;
      final t = context.read<Prefs>().t;
      setState(() => _saving = false);
      showMessage(
        context,
        t(
          'ছবিটি তৈরি করা যায়নি। আবার চেষ্টা করুন।',
          'Could not prepare the photo. Try again.',
        ),
        error: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Prefs>().t;
    final text = _text.text.trim();
    return Scaffold(
      appBar: AppBar(title: Text(t('ছবির স্ট্যাটাস', 'Photo status'))),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ColoredBox(
                color: Colors.black,
                child: LayoutBuilder(
                  builder: (context, box) {
                    if (box.maxWidth <= 0 || box.maxHeight <= 0) {
                      return const SizedBox.shrink();
                    }
                    final frame = applyBoxFit(
                      BoxFit.contain,
                      widget.pixelSize,
                      box.biggest,
                    ).destination;
                    return Center(
                      child: SizedBox.fromSize(
                        size: frame,
                        child: GestureDetector(
                          onScaleStart: text.isEmpty || _saving
                              ? null
                              : (details) {
                                  _gesturePosition = _position;
                                  _gestureStart = details.localFocalPoint;
                                  _pointerCount = details.pointerCount;
                                  _gestureScale = _scale;
                                  _gestureScaleOrigin = 1;
                                },
                          onScaleUpdate: text.isEmpty || _saving
                              ? null
                              : (details) => _update(details, frame),
                          child: RepaintBoundary(
                            key: _preview,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image(
                                  image: widget.photo,
                                  fit: BoxFit.fill,
                                  gaplessPlayback: true,
                                ),
                                if (text.isNotEmpty)
                                  Align(
                                    alignment: Alignment(
                                      _position.dx * 2 - 1,
                                      _position.dy * 2 - 1,
                                    ),
                                    child: Padding(
                                      padding: EdgeInsets.all(
                                        frame.shortestSide * .04,
                                      ),
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxWidth: frame.width * .86,
                                          maxHeight: frame.height * .86,
                                        ),
                                        child: Text(
                                          text,
                                          textAlign: TextAlign.center,
                                          maxLines: 5,
                                          overflow: TextOverflow.ellipsis,
                                          textScaler: TextScaler.noScaling,
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize:
                                                frame.shortestSide *
                                                .075 *
                                                _scale,
                                            height: 1.15,
                                            fontWeight: FontWeight.w800,
                                            shadows: const [
                                              Shadow(
                                                color: Colors.black,
                                                blurRadius: 5,
                                                offset: Offset(0, 1),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            if (text.isNotEmpty)
              Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: Text(
                        t(
                          'লেখা টেনে সরান। দুই আঙুলে মাপ বদলান।',
                          'Drag the text. Pinch to resize.',
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: t('ছোট করুন', 'Smaller text'),
                    onPressed: _saving ? null : () => _zoom(1 / 1.2),
                    icon: const Icon(LucideIcons.minus),
                  ),
                  IconButton(
                    tooltip: t('বড় করুন', 'Larger text'),
                    onPressed: _saving ? null : () => _zoom(1.2),
                    icon: const Icon(LucideIcons.plus),
                  ),
                ],
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      enabled: !_saving,
                      maxLength: 160,
                      maxLines: 2,
                      minLines: 1,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: t('ছবিতে লেখা যোগ করুন', 'Add text to photo'),
                        counterText: '',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _saving ? null : _finish,
                    child: Text(t('শেয়ার', 'Share')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
