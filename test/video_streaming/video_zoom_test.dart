import 'package:dr_tarek_platform/features/subject_navigation/domain/entities/subject_learning_entities.dart';
import 'package:dr_tarek_platform/features/video_streaming/data/repositories/playback_repository.dart';
import 'package:dr_tarek_platform/features/video_streaming/data/services/video_source_resolver.dart';
import 'package:dr_tarek_platform/features/video_streaming/domain/entities/playback_entities.dart';
import 'package:dr_tarek_platform/features/video_streaming/presentation/components/video_player_layout.dart';
import 'package:dr_tarek_platform/features/video_streaming/presentation/controllers/video_playback_controller.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _FakeVideoPlatform extends VideoPlayerPlatform {
  @override
  Future<void> dispose(int playerId) async {}
}

class _FakeSourceGateway implements VideoSourceGateway {
  @override
  Future<List<VideoResource>> loadResources(String lectureId) async =>
      const <VideoResource>[];

  @override
  Future<ResolvedVideoSource> resolve({
    required VideoResource resource,
    required VideoQuality quality,
    String? subjectId,
    String? lectureId,
  }) =>
      throw UnimplementedError();
}

class _AllowEntitlement implements VideoEntitlementGateway {
  @override
  Future<VideoEntitlement> resolve({
    required String userId,
    required String subjectId,
  }) async =>
      const VideoEntitlement(
        allowed: true,
        allowedQualities: {VideoQuality.q720},
      );
}

class _FakePlaybackRepo implements PlaybackRepository {
  @override
  Future<List<PlaybackProgressRecord>> getContinueWatching({
    int limit = 20,
  }) async =>
      const [];

  @override
  Future<PlaybackProgressRecord?> read(String lectureId) async => null;

  @override
  Future<void> save(
    PlaybackProgressRecord record, {
    bool syncCloud = true,
  }) async {}
}

LectureSummary _episode(String id) => LectureSummary(
      id: id,
      title: 'المحاضرة $id',
      status: 'published',
      displayOrder: 0,
      isLocked: false,
      subjectId: 'subj-1',
      sectionId: 'sec-1',
      duration: const Duration(minutes: 25),
    );

VideoPlaybackController _buildController({
  required bool initializedEngine,
  bool controlsVisible = false,
}) {
  final controller = VideoPlaybackController(
    userId: 'student-1',
    subjectId: 'subj-1',
    sourceResolver: _FakeSourceGateway(),
    entitlementService: _AllowEntitlement(),
    playbackRepository: _FakePlaybackRepo(),
    episodes: [_episode('lec-1'), _episode('lec-2')],
    episode: _episode('lec-1'),
  );
  controller.controlsVisible = controlsVisible;
  controller.playbackStatus = PlayerPlaybackStatus.playing;
  if (initializedEngine) {
    final engine = VideoPlayerController.networkUrl(
      Uri.parse('https://example.com/video/playlist.m3u8'),
    );
    engine.value = engine.value.copyWith(
      isInitialized: true,
      duration: const Duration(minutes: 25),
      size: const Size(1280, 720),
    );
    controller.debugInjectEngine(engine);
    addTearDown(() async => engine.dispose());
  }
  addTearDown(controller.dispose);
  return controller;
}

Widget _buildPlayer(
  VideoPlaybackController controller, {
  VoidCallback? onToggleControls,
}) {
  return MaterialApp(
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: VideoPlayerLayout(
          controller: controller,
          watermarkText: '01000000001',
          onBack: () {},
          onLecturesTap: () {},
          onPdfTap: () {},
          onQualityTap: () {},
          onNextTap: () {},
          onToggleControls: onToggleControls ?? controller.toggleControls,
        ),
      ),
    ),
  );
}

Future<void> _setLandscapeViewport(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pinchOut(
  WidgetTester tester, {
  required Offset center,
  double startHalfSpan = 30,
  double endHalfSpan = 120,
}) async {
  final p1 = await tester.startGesture(center - Offset(startHalfSpan, 0));
  final p2 = await tester.startGesture(center + Offset(startHalfSpan, 0));
  await tester.pump();
  final steps = 8;
  for (var i = 1; i <= steps; i++) {
    final span = startHalfSpan + ((endHalfSpan - startHalfSpan) * i / steps);
    await p1.moveTo(center - Offset(span, 0));
    await p2.moveTo(center + Offset(span, 0));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await p1.up();
  await p2.up();
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    VideoPlayerPlatform.instance = _FakeVideoPlatform();
  });

  group('VideoPlayerLayout zoom', () {
    testWidgets(
      'pinch-to-zoom zooms around chosen focal point and shows reset pill',
      (tester) async {
        await _setLandscapeViewport(tester);
        final controller = _buildController(initializedEngine: true);

        await tester.pumpWidget(_buildPlayer(controller));
        await tester.pump();

        expect(
          find.byKey(const ValueKey('video_zoom_reset_pill')),
          findsNothing,
        );

        // Pinch near the top-right quadrant of the 800x400 video.
        await _pinchOut(tester, center: const Offset(620, 120));

        final viewer = tester.widget<InteractiveViewer>(
          find.byKey(const ValueKey('video_zoom_viewer')),
        );
        final matrix = viewer.transformationController!.value;
        final scale = matrix.getMaxScaleOnAxis();
        final translation = matrix.getTranslation();

        expect(scale, greaterThan(1.5));
        expect(scale, lessThanOrEqualTo(4.0));
        // Zooming into the right/top region shifts content left/up (negative x, y).
        expect(translation.x, lessThan(0));
        expect(translation.y, lessThan(0));

        expect(
          find.byKey(const ValueKey('video_zoom_reset_pill')),
          findsOneWidget,
        );
        expect(find.text('${scale.toStringAsFixed(1)}x'), findsOneWidget);
        expect(find.text('إعادة'), findsOneWidget);
      },
    );

    testWidgets(
      'panning moves zoomed viewport and tapping reset pill returns to 1.0x',
      (tester) async {
        await _setLandscapeViewport(tester);
        final controller = _buildController(initializedEngine: true);

        await tester.pumpWidget(_buildPlayer(controller));
        await tester.pump();

        await _pinchOut(tester, center: const Offset(400, 200));

        final viewer = tester.widget<InteractiveViewer>(
          find.byKey(const ValueKey('video_zoom_viewer')),
        );
        final beforePan = viewer.transformationController!.value.getTranslation();

        await tester.dragFrom(
          const Offset(400, 200),
          const Offset(-80, -40),
        );
        await tester.pumpAndSettle();

        final afterPan = viewer.transformationController!.value.getTranslation();
        expect(afterPan.x, lessThan(beforePan.x));
        expect(afterPan.y, lessThan(beforePan.y));

        // Tap reset pill -> animates back to 1.0x and pill disappears.
        await tester.tap(find.byKey(const ValueKey('video_zoom_reset_pill')));
        await tester.pumpAndSettle();

        expect(
          viewer.transformationController!.value.getMaxScaleOnAxis(),
          closeTo(1.0, 0.001),
        );
        expect(
          find.byKey(const ValueKey('video_zoom_reset_pill')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'single tap toggles controls both at 1x and while zoomed',
      (tester) async {
        await _setLandscapeViewport(tester);
        var toggles = 0;
        final controller = _buildController(initializedEngine: true);

        await tester.pumpWidget(
          _buildPlayer(controller, onToggleControls: () => toggles++),
        );
        await tester.pump();

        await tester.tapAt(const Offset(400, 200));
        await tester.pump();
        expect(toggles, 1);

        await _pinchOut(tester, center: const Offset(400, 200));
        expect(
          find.byKey(const ValueKey('video_zoom_reset_pill')),
          findsOneWidget,
        );

        await tester.tapAt(const Offset(400, 200));
        await tester.pump();
        expect(toggles, 2);
        // Controls tap must not reset zoom.
        expect(
          find.byKey(const ValueKey('video_zoom_reset_pill')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'watermark stays outside InteractiveViewer so zooming never crops it out',
      (tester) async {
        await _setLandscapeViewport(tester);
        final controller = _buildController(initializedEngine: true);

        await tester.pumpWidget(_buildPlayer(controller));
        await tester.pump();

        expect(find.text('01000000001'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('video_zoom_viewer')),
            matching: find.text('01000000001'),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'mouse wheel zoom works on desktop/web over the video surface',
      (tester) async {
        await _setLandscapeViewport(tester);
        final controller = _buildController(initializedEngine: true);

        await tester.pumpWidget(_buildPlayer(controller));
        await tester.pump();

        final pointer = TestPointer(1, PointerDeviceKind.mouse);
        await tester.sendEventToBinding(
          pointer.hover(const Offset(550, 150)),
        );
        await tester.sendEventToBinding(
          pointer.scroll(const Offset(0, -180)),
        );
        await tester.pumpAndSettle();

        final viewer = tester.widget<InteractiveViewer>(
          find.byKey(const ValueKey('video_zoom_viewer')),
        );
        expect(
          viewer.transformationController!.value.getMaxScaleOnAxis(),
          greaterThan(1.1),
        );
        expect(
          find.byKey(const ValueKey('video_zoom_reset_pill')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'zoom is disabled before engine initialization and resets on error',
      (tester) async {
        await _setLandscapeViewport(tester);
        final uninitController = _buildController(initializedEngine: false);
        await tester.pumpWidget(_buildPlayer(uninitController));
        await tester.pump();

        await _pinchOut(tester, center: const Offset(400, 200));
        expect(
          find.byKey(const ValueKey('video_zoom_reset_pill')),
          findsNothing,
        );

        final readyController = _buildController(initializedEngine: true);
        await tester.pumpWidget(_buildPlayer(readyController));
        await tester.pump();

        await _pinchOut(tester, center: const Offset(400, 200));
        expect(
          find.byKey(const ValueKey('video_zoom_reset_pill')),
          findsOneWidget,
        );

        readyController.playbackStatus = PlayerPlaybackStatus.error;
        readyController.errorMessage = 'network error';
        // ignore: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
        readyController.notifyListeners();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('video_zoom_reset_pill')),
          findsNothing,
        );
      },
    );
  });
}
