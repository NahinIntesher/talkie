import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart';

/// Someone's shared screen: received in full HD and zoomable like a photo.
/// Pinch to zoom (up to 5×), drag to move around, double-tap to zoom in on a spot or back out.
class SharedScreenView extends StatefulWidget {
  const SharedScreenView({super.key, required this.publication, this.onDoubleTap});
  final TrackPublication publication;
  final VoidCallback? onDoubleTap;

  @override
  State<SharedScreenView> createState() => _SharedScreenViewState();
}

class _SharedScreenViewState extends State<SharedScreenView> with SingleTickerProviderStateMixin {
  final zoom = TransformationController();
  late final AnimationController animation = AnimationController(vsync: this, duration: const Duration(milliseconds: 220))
    ..addListener(() => zoom.value = _tween?.evaluate(animation) ?? zoom.value);
  Matrix4Tween? _tween;
  TapDownDetails? _doubleTap;

  @override
  void initState() {
    super.initState();
    _askForHd();
  }

  @override
  void didUpdateWidget(SharedScreenView old) {
    super.didUpdateWidget(old);
    if (old.publication.sid != widget.publication.sid) {
      zoom.value = Matrix4.identity();
      _askForHd();
    }
  }

  /// Text on a shared screen must stay readable: ask for the top layer, not the one sized to this view.
  void _askForHd() {
    final publication = widget.publication;
    if (publication is RemoteTrackPublication) publication.setVideoQuality(VideoQuality.HIGH);
  }

  void _animateTo(Matrix4 target) {
    _tween = Matrix4Tween(begin: zoom.value, end: target);
    animation.forward(from: 0);
  }

  void _toggleZoom() {
    if (zoom.value.getMaxScaleOnAxis() > 1.01) {
      _animateTo(Matrix4.identity());
      return;
    }
    final at = _doubleTap?.localPosition ?? Offset.zero;
    const scale = 2.5;
    _animateTo(Matrix4.identity()
      ..translateByDouble(-at.dx * (scale - 1), -at.dy * (scale - 1), 0, 1)
      ..scaleByDouble(scale, scale, 1, 1));
  }

  @override
  void dispose() {
    animation.dispose();
    zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.publication.track;
    if (track is! VideoTrack) return const SizedBox.shrink();
    return ClipRect(
      child: GestureDetector(
        onDoubleTapDown: (details) => _doubleTap = details,
        onDoubleTap: widget.onDoubleTap ?? _toggleZoom,
        child: InteractiveViewer(
          transformationController: zoom,
          minScale: 1,
          maxScale: 5,
          child: SizedBox.expand(
            child: VideoTrackRenderer(
              track,
              fit: VideoViewFit.contain,
              // Ask for enough pixels for zooming in, not just for this view's size.
              adaptiveStreamPixelDensity: const AdaptiveStreamPixelDensity.fixed(AdaptiveStreamPixelDensity.maxDensity),
            ),
          ),
        ),
      ),
    );
  }
}
