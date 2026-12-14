import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/entities/playback_entities.dart';
import '../controllers/video_playback_controller.dart';
import 'video_overlay_controls.dart';
import 'video_surface.dart';

class VideoPlayerLayout extends StatefulWidget {
  final VideoPlaybackController controller;
  final VoidCallback onBack;
  final VoidCallback onLecturesTap;
  final VoidCallback onPdfTap;
  final VoidCallback onQualityTap;
  final VoidCallback? onSpeedTap;
  final VoidCallback onNextTap;
  final VoidCallback onToggleControls;

  /// FINAL_DECISIONS §11: opens the upgrade flow from the preview wall.
  final VoidCallback? onUpgradeTap;

  /// Saves a bookmark at the current playback position (null hides the action).
  final VoidCallback? onBookmarkTap;
  final VoidCallback? onDownloadTap;
  final bool isDownloading;
  final bool isPreparing;
  final bool isDownloaded;
  final double downloadProgress;
  final Color offlineAccentColor;

  /// Watermark text to display (defaults to controller.userId if omitted).
  final String? watermarkText;

  /// Section-aware toolbar label (Lectures / Revisions / Finals / Online).
  final String sectionButtonLabel;

  const VideoPlayerLayout({
    required this.controller,
    required this.onBack,
    required this.onLecturesTap,
    required this.onPdfTap,
    required this.onQualityTap,
    this.onSpeedTap,
    required this.onNextTap,
    required this.onToggleControls,
    this.onUpgradeTap,
    this.onBookmarkTap,
    this.onDownloadTap,
    this.isDownloading = false,
    this.isPreparing = false,
    this.isDownloaded = false,
    this.downloadProgress = 0.0,
    this.offlineAccentColor = const Color(0xFF10B981),
    this.watermarkText,
    this.sectionButtonLabel = 'Lectures',
    super.key,
  });

  @override
  State<VideoPlayerLayout> createState() => _VideoPlayerLayoutState();
}

class _VideoPlayerLayoutState extends State<VideoPlayerLayout>
    with SingleTickerProviderStateMixin {
  static const double _minZoomScale = 1.0;
  static const double _maxZoomScale = 4.0;
  static const double _zoomDeadzone = 1.02;
  static const double _snapResetThreshold = 1.04;

  final TransformationController _transformationController =
      TransformationController();
  late final AnimationController _resetAnimController;
  Animation<Matrix4>? _resetAnimation;

  double _currentScale = _minZoomScale;
  late String _lastLectureId;
  late bool _lastFullscreen;
  late bool _lastCanZoom;
  Size? _lastViewportSize;

  bool get _isZoomed => _currentScale > _zoomDeadzone;

  bool get _canZoom {
    final c = widget.controller;
    final engine = c.engine;
    return engine != null &&
        engine.value.isInitialized &&
        !c.locked &&
        !c.showUpgradePrompt &&
        c.playbackStatus != PlayerPlaybackStatus.loading &&
        c.playbackStatus != PlayerPlaybackStatus.error;
  }

  @override
  void initState() {
    super.initState();
    _lastLectureId = widget.controller.lectureId;
    _lastFullscreen = widget.controller.fullscreen;
    _lastCanZoom = _canZoom;
    _resetAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    )..addListener(_onResetAnimationTick);
    _transformationController.addListener(_onTransformChanged);
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant VideoPlayerLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _resetZoomImmediate();
    }
    _syncZoomWithControllerState();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _transformationController.removeListener(_onTransformChanged);
    _resetAnimController.removeListener(_onResetAnimationTick);
    _resetAnimController.dispose();
    _transformationController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final didReset = _syncZoomWithControllerState();
    final canZoomNow = _canZoom;
    if (didReset || canZoomNow != _lastCanZoom) {
      _lastCanZoom = canZoomNow;
      setState(() {});
    }
  }

  bool _syncZoomWithControllerState() {
    final c = widget.controller;
    final episodeChanged = c.lectureId != _lastLectureId;
    final orientationChanged = c.fullscreen != _lastFullscreen;
    _lastLectureId = c.lectureId;
    _lastFullscreen = c.fullscreen;

    if (episodeChanged || orientationChanged || !_canZoom) {
      if (_currentScale > _minZoomScale ||
          _transformationController.value != Matrix4.identity()) {
        _resetZoomImmediate();
        return true;
      }
    }
    return false;
  }

  void _onTransformChanged() {
    final nextScale = _transformationController.value.getMaxScaleOnAxis();
    final crossedThreshold =
        (nextScale > _zoomDeadzone) != (_currentScale > _zoomDeadzone);
    if (crossedThreshold || (nextScale - _currentScale).abs() >= 0.02) {
      if (mounted) {
        setState(() => _currentScale = nextScale);
      } else {
        _currentScale = nextScale;
      }
    }
  }

  void _stopResetAnimation() {
    if (_resetAnimController.isAnimating) {
      _resetAnimController.stop();
    }
    _resetAnimation = null;
  }

  void _onResetAnimationTick() {
    final animation = _resetAnimation;
    if (animation != null) {
      _transformationController.value = animation.value;
    }
  }

  void _resetZoomImmediate() {
    _stopResetAnimation();
    _currentScale = _minZoomScale;
    _transformationController.value = Matrix4.identity();
  }

  void _animateResetZoom() {
    _stopResetAnimation();
    _resetAnimation = Matrix4Tween(
      begin: _transformationController.value.clone(),
      end: Matrix4.identity(),
    ).animate(
      CurvedAnimation(
        parent: _resetAnimController,
        curve: Curves.easeOutCubic,
      ),
    );
    _resetAnimController.forward(from: 0);
  }

  void _handleViewportResize(Size size) {
    final previous = _lastViewportSize;
    _lastViewportSize = size;
    if (previous != null && previous != size && _isZoomed) {
      // Viewport dimensions changed (e.g. orientation or browser resize):
      // reset pan/zoom post-frame so translation never exceeds new bounds.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isZoomed) {
          _resetZoomImmediate();
          setState(() {});
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canZoom = _canZoom;
    _lastCanZoom = canZoom;
    final controlsShown =
        widget.controller.controlsVisible && !widget.controller.locked;

    // Reference `docs/video player .html`: `.ui-layer { position: absolute;
    // inset: 0 }` over a full-bleed video. The body fills 100% of the route
    // in every orientation: no 16:9 letterbox stage, no max-width box, no
    // orientation nudge. Notch/system-bar protection lives in the overlay
    // bars themselves (header/bottom padding), never by shrinking the video.
    return ColoredBox(
      color: Colors.black,
      child: LayoutBuilder(
        builder: (context, constraints) {
          _handleViewportResize(constraints.biggest);
          return Stack(
            fit: StackFit.expand,
            children: [
              // Pinch-to-zoom, pan (when zoomed), and mouse-wheel/trackpad
              // zoom around the student's chosen focal point. Stays identity
              // (visually unchanged) until the student zooms in.
              InteractiveViewer(
                key: const ValueKey('video_zoom_viewer'),
                transformationController: _transformationController,
                minScale: _minZoomScale,
                maxScale: _maxZoomScale,
                clipBehavior: Clip.hardEdge,
                panEnabled: canZoom && _isZoomed,
                scaleEnabled: canZoom,
                trackpadScrollCausesScale: true,
                boundaryMargin: EdgeInsets.zero,
                onInteractionStart: (_) => _stopResetAnimation(),
                onInteractionEnd: (_) {
                  if (_currentScale > _minZoomScale &&
                      _currentScale <= _snapResetThreshold) {
                    _animateResetZoom();
                  }
                },
                child: VideoSurface(controller: widget.controller),
              ),

              // Watermark stays outside InteractiveViewer so zooming in on a
              // region of the video never crops out student identity protection.
              _MovingWatermark(
                text: (widget.watermarkText != null &&
                        widget.watermarkText!.trim().isNotEmpty)
                    ? widget.watermarkText!.trim()
                    : widget.controller.userId,
              ),

              // Skip Intro
              if (widget.controller.canSkipIntro && !widget.controller.locked)
                Positioned(
                  right: 16,
                  bottom: 72,
                  child: FilledButton.tonalIcon(
                    onPressed: widget.controller.skipIntro,
                    icon: const Icon(Icons.fast_forward, size: 18),
                    label: const Text('تخطي المقدمة'),
                  ),
                ),

              VideoOverlayControls(
                controller: widget.controller,
                onBack: widget.onBack,
                onLecturesTap: widget.onLecturesTap,
                onPdfTap: widget.onPdfTap,
                onQualityTap: widget.onQualityTap,
                onSpeedTap: widget.onSpeedTap,
                onNextTap: widget.onNextTap,
                onToggleControls: widget.onToggleControls,
                onUpgradeTap: widget.onUpgradeTap,
                onBookmarkTap: widget.onBookmarkTap,
                onDownloadTap: widget.onDownloadTap,
                isDownloading: widget.isDownloading,
                isPreparing: widget.isPreparing,
                isDownloaded: widget.isDownloaded,
                downloadProgress: widget.downloadProgress,
                offlineAccentColor: widget.offlineAccentColor,
                sectionButtonLabel: widget.sectionButtonLabel,
              ),

              // Floating zoom level & one-tap reset pill (visible only while zoomed).
              if (canZoom && _isZoomed)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: controlsShown
                      ? 116.0
                      : MediaQuery.paddingOf(context).bottom + 20.0,
                  child: Center(
                    child: _ZoomResetPill(
                      key: const ValueKey('video_zoom_reset_pill'),
                      scale: _currentScale,
                      onReset: _animateResetZoom,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ZoomResetPill extends StatelessWidget {
  final double scale;
  final VoidCallback onReset;

  const _ZoomResetPill({
    required this.scale,
    required this.onReset,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final formattedScale = '${scale.toStringAsFixed(1)}x';
    return Semantics(
      button: true,
      label: 'إعادة ضبط التكبير',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onReset,
          borderRadius: BorderRadius.circular(999),
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.28),
              ),
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.zoom_in_rounded,
                    color: Colors.white,
                    size: 16,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    formattedScale,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 1,
                    height: 12,
                    color: Colors.white.withValues(alpha: 0.3),
                  ),
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.restart_alt_rounded,
                    color: Colors.white70,
                    size: 15,
                  ),
                  const SizedBox(width: 4),
                  const Text(
                    'إعادة',
                    textDirection: TextDirection.rtl,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MovingWatermark extends StatefulWidget {
  final String text;

  const _MovingWatermark({required this.text});

  @override
  State<_MovingWatermark> createState() => _MovingWatermarkState();
}

class _MovingWatermarkState extends State<_MovingWatermark> {
  Timer? _timer;
  int _positionIndex = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 18), (_) {
      if (mounted) {
        setState(() {
          _positionIndex = (_positionIndex + 1) % 4;
        });
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 4 corners:
    // 0: bottom-right (bottom: 42, right: 16)
    // 1: top-left (top: 64, left: 16)
    // 2: bottom-left (bottom: 42, left: 16)
    // 3: top-right (top: 64, right: 16)
    double? top;
    double? bottom;
    double? left;
    double? right;

    switch (_positionIndex) {
      case 0:
        bottom = 42;
        right = 16;
        break;
      case 1:
        top = 64;
        left = 16;
        break;
      case 2:
        bottom = 42;
        left = 16;
        break;
      case 3:
        top = 64;
        right = 16;
        break;
    }

    return Positioned(
      top: top,
      bottom: bottom,
      left: left,
      right: right,
      child: IgnorePointer(
        child: Opacity(
          opacity: 0.30,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black26,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 4,
              ),
              child: Text(
                widget.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
