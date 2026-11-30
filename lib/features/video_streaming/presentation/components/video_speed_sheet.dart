import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../data/services/video_download_service.dart'
    show formatPlaybackSpeedLabel;
import '../controllers/video_playback_controller.dart';

/// Plan-gated playback speed selector matching [VideoQualitySheet]:
/// full-screen dark overlay (rgba 0,0,0,0.8), centered 300px box (#111,
/// radius 16, #333 border), "Speed" title, ascending speed options allowed
/// by the student's active subscription plan (`video.playback_speed.x*`).
class VideoSpeedSheet extends StatelessWidget {
  final VideoPlaybackController controller;
  final List<double> allowedSpeeds;
  final VoidCallback onClose;

  const VideoSpeedSheet({
    required this.controller,
    required this.allowedSpeeds,
    required this.onClose,
    super.key,
  });

  static const _overlayColor = Color(0xCC000000);
  static const _boxColor = Color(0xFF111111);
  static const _boxBorderColor = Color(0xFF333333);
  static const _activeColor = Color(0xFF00C896);

  @override
  Widget build(BuildContext context) {
    final boxWidth = math.min(
      300.0,
      MediaQuery.sizeOf(context).width * 0.84,
    );
    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onClose,
        child: Container(
          color: _overlayColor,
          alignment: Alignment.center,
          child: GestureDetector(
            onTap: () {},
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Container(
                width: boxWidth,
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.78,
                ),
                decoration: BoxDecoration(
                  color: _boxColor,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _boxBorderColor),
                ),
                padding: const EdgeInsets.all(20),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Speed',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const SizedBox(height: 15),
                      for (final speed in allowedSpeeds)
                        _buildSpeedRow(context, speed),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSpeedRow(BuildContext context, double speed) {
    final isActive = (controller.playbackSpeed - speed).abs() < 0.01;
    return GestureDetector(
      onTap: () async {
        await controller.setPlaybackSpeed(speed);
        onClose();
      },
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: const BoxDecoration(
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              formatPlaybackSpeedLabel(speed),
              style: TextStyle(
                fontSize: 14,
                color: isActive ? _activeColor : Colors.white,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.normal,
                decoration: TextDecoration.none,
              ),
            ),
            if (isActive)
              const Icon(Icons.check, size: 18, color: _activeColor),
          ],
        ),
      ),
    );
  }
}
