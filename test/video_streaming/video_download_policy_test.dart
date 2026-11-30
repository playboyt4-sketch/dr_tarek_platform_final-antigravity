import 'package:dr_tarek_platform/features/membership/domain/entities/membership_entities.dart';
import 'package:dr_tarek_platform/features/subject_navigation/domain/entities/subject_learning_entities.dart';
import 'package:dr_tarek_platform/features/video_streaming/data/repositories/playback_repository.dart';
import 'package:dr_tarek_platform/features/video_streaming/data/services/video_download_service.dart';
import 'package:dr_tarek_platform/features/video_streaming/data/services/video_source_resolver.dart';
import 'package:dr_tarek_platform/features/video_streaming/domain/entities/playback_entities.dart';
import 'package:dr_tarek_platform/features/video_streaming/presentation/components/video_bottom_action_bar.dart';
import 'package:dr_tarek_platform/features/video_streaming/presentation/controllers/video_playback_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubSourceGateway implements VideoSourceGateway {
  @override
  Future<List<VideoResource>> loadResources(String lectureId) async => const [];

  @override
  Future<ResolvedVideoSource> resolve({
    required VideoResource resource,
    required VideoQuality quality,
    String? subjectId,
    String? lectureId,
  }) => throw UnimplementedError();
}

class _StubEntitlement implements VideoEntitlementGateway {
  @override
  Future<VideoEntitlement> resolve({
    required String userId,
    required String subjectId,
  }) async => const VideoEntitlement(
    allowed: true,
    allowedQualities: {VideoQuality.q720},
  );
}

class _StubPlaybackRepo implements PlaybackRepository {
  @override
  Future<List<PlaybackProgressRecord>> getContinueWatching({
    int limit = 20,
  }) async => const [];

  @override
  Future<PlaybackProgressRecord?> read(String lectureId) async => null;

  @override
  Future<void> save(
    PlaybackProgressRecord record, {
    bool syncCloud = true,
  }) async {}
}

VideoPlaybackController _controller() {
  return VideoPlaybackController(
    userId: 'u1',
    subjectId: 's1',
    sourceResolver: _StubSourceGateway(),
    entitlementService: _StubEntitlement(),
    playbackRepository: _StubPlaybackRepo(),
    episodes: const [
      LectureSummary(
        id: 'lec-1',
        title: 'المحاضرة الأولى',
        status: 'published',
        displayOrder: 0,
        isLocked: false,
      ),
    ],
    episode: const LectureSummary(
      id: 'lec-1',
      title: 'المحاضرة الأولى',
      status: 'published',
      displayOrder: 0,
      isLocked: false,
    ),
  );
}

void main() {
  group('Video download plan feature policy', () {
    test('checks video.download, max count, and MP4 quality candidates <= 1080p', () {
      const proFeatures = <PlanFeature>[
        PlanFeature(
          id: '1',
          planId: 'pro',
          featureKey: 'video.download',
          enabled: true,
        ),
        PlanFeature(
          id: '2',
          planId: 'pro',
          featureKey: 'video.download.max_count',
          enabled: true,
          featureValue: 24,
        ),
        PlanFeature(
          id: '3',
          planId: 'pro',
          featureKey: 'video.quality.720p',
          enabled: true,
        ),
        PlanFeature(
          id: '4',
          planId: 'pro',
          featureKey: 'video.quality.480p',
          enabled: true,
        ),
        PlanFeature(
          id: '5',
          planId: 'pro',
          featureKey: 'video.quality.max',
          enabled: true,
          featureValue: '720p',
        ),
      ];

      expect(isVideoDownloadFeatureEnabled(proFeatures), isTrue);
      expect(resolveVideoDownloadMaxCount(proFeatures), 24);
      expect(
        resolveDownloadQualityCandidates(
          features: proFeatures,
          preferredQuality: VideoQuality.q480,
        ),
        [
          VideoQuality.q480,
          VideoQuality.q720,
          VideoQuality.q360,
          VideoQuality.q240,
          VideoQuality.q144,
        ],
      );

      expect(
        isVideoDownloadFeatureEnabled(const [
          PlanFeature(
            id: 'f_offline',
            planId: 'pro',
            featureKey: 'offline.mode',
            enabled: true,
          ),
        ]),
        isTrue,
      );

      expect(
        isOfflineModeAllowedForPlan(
          planId: 'center_pro',
          features: const [
            PlanFeature(
              id: 'f_offline',
              planId: 'center_pro',
              featureKey: 'offline.mode',
              enabled: true,
            ),
          ],
        ),
        isTrue,
      );
      expect(
        isOfflineModeAllowedForPlan(
          planId: 'center_max',
          features: const [],
        ),
        isTrue,
      );
      expect(
        isOfflineModeAllowedForPlan(
          planId: 'center_free',
          features: const [
            PlanFeature(
              id: 'f_free',
              planId: 'center_free',
              featureKey: 'offline.mode',
              enabled: true,
            ),
          ],
        ),
        isFalse,
      );

      expect(
        isVideoDownloadFeatureEnabled(const [
          PlanFeature(
            id: 'f1',
            planId: 'free',
            featureKey: 'video.download',
            enabled: false,
          ),
        ]),
        isFalse,
      );
    });
  });

  group('VideoBottomActionBar Offline Mode control', () {
    testWidgets(
      'renders Offline Mode (no Download icon/label), progress %, and hides completely when onDownloadTap is null (Free)',
      (tester) async {
        final controller = _controller();
        addTearDown(controller.dispose);
        var taps = 0;

        Widget wrap(Widget child) => MaterialApp(
              home: Scaffold(backgroundColor: Colors.black, body: child),
            );

        // Free plan: onDownloadTap == null -> Offline Mode hidden completely.
        await tester.pumpWidget(
          wrap(
            VideoBottomActionBar(
              controller: controller,
              onLecturesTap: () {},
              onPdfTap: () {},
              onQualityTap: () {},
              onNextTap: () {},
              onDownloadTap: null,
            ),
          ),
        );
        expect(find.text('Offline Mode'), findsNothing);
        expect(find.text('Download'), findsNothing);

        // Pro/Max plan: Offline Mode shown with offline_pin icon (no download icon).
        await tester.pumpWidget(
          wrap(
            VideoBottomActionBar(
              controller: controller,
              onLecturesTap: () {},
              onPdfTap: () {},
              onQualityTap: () {},
              onNextTap: () {},
              onDownloadTap: () => taps++,
            ),
          ),
        );
        expect(find.text('Offline Mode'), findsOneWidget);
        expect(find.text('Download'), findsNothing);
        expect(find.byIcon(Icons.file_download_outlined), findsNothing);
        await tester.tap(find.text('Offline Mode'));
        expect(taps, 1);

        // Saving in progress: shows % + Offline Mode.
        await tester.pumpWidget(
          wrap(
            VideoBottomActionBar(
              controller: controller,
              onLecturesTap: () {},
              onPdfTap: () {},
              onQualityTap: () {},
              onNextTap: () {},
              onDownloadTap: () {},
              isDownloading: true,
              downloadProgress: 0.42,
            ),
          ),
        );
        expect(find.text('42%'), findsOneWidget);
        expect(find.text('Offline Mode'), findsOneWidget);

        // Saved: shows green Offline Mode pin.
        await tester.pumpWidget(
          wrap(
            VideoBottomActionBar(
              controller: controller,
              onLecturesTap: () {},
              onPdfTap: () {},
              onQualityTap: () {},
              onNextTap: () {},
              onDownloadTap: () {},
              isDownloaded: true,
            ),
          ),
        );
        expect(find.text('Offline Mode'), findsOneWidget);
        expect(find.byIcon(Icons.offline_pin_rounded), findsOneWidget);
      },
    );

    test(
      'loadOfflineDocumentsForLecture restores bundled offline PDFs for a lecture',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'offline_lecture_docs_lec-9':
              '[{"resourceId":"pdf-1","title":"ملزمة المحاضرة","isPdf":true,"storageProvider":"firebase"}]',
        });

        final docs = await VideoDownloadController.loadOfflineDocumentsForLecture(
          subjectId: 'sub-1',
          lectureId: 'lec-9',
        );

        expect(docs, hasLength(1));
        expect(docs.first.resourceId, 'pdf-1');
        expect(docs.first.title, 'ملزمة المحاضرة');
        expect(docs.first.isPdf, isTrue);
      },
    );

    test(
      'resolveAllowedPlaybackSpeeds parses subscription video.playback_speed.x* features accurately',
      () {
        expect(
          resolveAllowedPlaybackSpeeds(const <PlanFeature>[
            PlanFeature(
              id: 's1',
              planId: 'free',
              featureKey: 'video.playback_speed.x1_0',
              enabled: true,
            ),
            PlanFeature(
              id: 's2',
              planId: 'free',
              featureKey: 'video.playback_speed.x2_0',
              enabled: false,
            ),
          ]),
          [1.0],
        );

        expect(
          resolveAllowedPlaybackSpeeds(const <PlanFeature>[
            PlanFeature(
              id: 's1',
              planId: 'pro',
              featureKey: 'video.playback_speed.x0_5',
              enabled: true,
            ),
            PlanFeature(
              id: 's2',
              planId: 'pro',
              featureKey: 'video.playback_speed.x1_0',
              enabled: true,
            ),
            PlanFeature(
              id: 's3',
              planId: 'pro',
              featureKey: 'video.playback_speed.x2_0',
              enabled: true,
            ),
            PlanFeature(
              id: 's4',
              planId: 'pro',
              featureKey: 'video.playback_speed.x3_0',
              enabled: false,
            ),
          ]),
          [0.5, 1.0, 1.25, 1.5, 2.0],
        );
      },
    );
  });
}
