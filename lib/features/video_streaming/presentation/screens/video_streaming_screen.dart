import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../subject_navigation/domain/entities/subject_learning_entities.dart';
import '../../../subject_navigation/presentation/providers/subject_navigation_providers.dart';
import '../../../subject_navigation/presentation/widgets/lecture_download_button.dart';
import '../../../authentication/presentation/providers/auth_provider.dart';
import '../../../bookmarks/presentation/providers/bookmarks_providers.dart';
import '../../data/repositories/playback_repository.dart';
import '../controllers/video_playback_controller.dart';
import '../providers/video_streaming_providers.dart';
import '../components/video_documents_sheet.dart';
import '../components/video_player_layout.dart';
import '../components/video_lecture_panel.dart';
import '../components/video_quality_sheet.dart';
import '../components/video_speed_sheet.dart';
import '../../data/services/video_download_service.dart';
import '../../../lecture/presentation/screens/pdf_viewer_screen.dart';
import '../../../membership/domain/entities/membership_entities.dart';
import '../../../membership/presentation/providers/membership_providers.dart';
import '../../../membership/presentation/screens/membership_plans_screen.dart';

class VideoStreamingScreen extends ConsumerStatefulWidget {
  final String subjectId;
  final String? studentId;
  final LectureSummary initialEpisode;
  final List<LectureSummary> episodes;
  final List<LearningSection> seasons;
  final Future<List<LectureSummary>> Function(String sectionId)? loadEpisodes;
  final PlaybackRepository? playbackRepositoryOverride;
  final bool preferOffline;

  const VideoStreamingScreen({
    required this.subjectId,
    required this.initialEpisode,
    required this.episodes,
    this.seasons = const [],
    this.loadEpisodes,
    this.playbackRepositoryOverride,
    this.studentId,
    this.preferOffline = false,
    super.key,
  });

  @override
  ConsumerState<VideoStreamingScreen> createState() =>
      _VideoStreamingScreenState();
}

class _VideoStreamingScreenState extends ConsumerState<VideoStreamingScreen>
    with WidgetsBindingObserver {
  VideoPlaybackController? _controller;
  Timer? _hideControlsTimer;
  bool _initializingController = false;
  bool _wasPlaying = false;
  bool _wereControlsVisible = false;
  String? _lastSyncedLectureId;
  OpenableLectureDocument? _floatingPdf;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Landscape-first player: the course videos are 16:9 landscape, so the
    // route locks to landscape + immersive while it is on screen. Restored
    // to portrait in [dispose]. Best-effort on web (orientation lock may
    // reject without a user gesture — the layout itself is responsive).
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
    unawaited(
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(_controller?.handleLifecycle(state));
  }

  void _ensureController() {
    if (_controller != null || _initializingController) return;
    final prefsAsync = ref.read(sharedPreferencesProvider);
    prefsAsync.whenData((preferences) {
      if (!mounted || _controller != null) return;
      _initializingController = true;
      final userId = widget.studentId ?? FirebaseAuth.instance.currentUser?.uid;
      if (userId == null) {
        _initializingController = false;
        return;
      }
      final controller = VideoPlaybackController(
        userId: userId,
        subjectId: widget.subjectId,
        sourceResolver: ref.read(videoSourceResolverProvider),
        entitlementService: ref.read(videoEntitlementServiceProvider),
        playbackRepository:
            widget.playbackRepositoryOverride ??
            playbackRepositoryFor(userId: userId, preferences: preferences),
        episodes: widget.episodes,
        episode: widget.initialEpisode,
        watchWindowGateway: ref.watch(watchWindowGatewayProvider),
        sessionGateway: ref.read(playbackSessionGatewayProvider),
        preferOffline: widget.preferOffline,
      );
      // NOTE: a temporary DIAGNOSIS-ONLY forced token refresh
      // (`getIdTokenResult(true)`) lived here during the permission-denied
      // hunt and was removed: the player needs only the uid (above), every
      // authorization verdict is re-checked server-side per issuance, and a
      // forced refresh on every open adds avoidable auth latency.
      controller.addListener(_onControllerChanged);
      _controller = controller;
      _initializingController = false;
      // Keep the controller flag in sync with the route-level landscape
      // lock above (drives any fullscreen-aware layout + its own dispose
      // restore). Orientation calls are idempotent.
      controller.fullscreen = true;
      unawaited(controller.initialize());
      unawaited(
        ref.read(videoDownloadControllerProvider.notifier).syncLectureStatus(
              subjectId: widget.subjectId,
              lectureId: controller.lectureId,
            ),
      );
      _scheduleHideControls();
      setState(() {});
    });
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final controller = _controller;
    if (controller == null) return;
    final playingNow = controller.isPlaying;
    final controlsNow = controller.controlsVisible;
    if ((playingNow && !_wasPlaying) ||
        (playingNow && controlsNow && !_wereControlsVisible)) {
      _scheduleHideControls();
    } else if (!playingNow && _wasPlaying) {
      _hideControlsTimer?.cancel();
    }
    _wasPlaying = playingNow;
    _wereControlsVisible = controlsNow;

    final currentLectureId = controller.lectureId;
    if (currentLectureId != _lastSyncedLectureId) {
      _lastSyncedLectureId = currentLectureId;
      if (ref.read(videoDownloadControllerProvider)[currentLectureId] == null) {
        unawaited(
          ref.read(videoDownloadControllerProvider.notifier).syncLectureStatus(
                subjectId: widget.subjectId,
                lectureId: currentLectureId,
              ),
        );
      }
    }
  }

  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    if (_controller?.locked == true || _controller?.isPlaying != true) return;
    _hideControlsTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _controller != null && !_controller!.locked) {
        setState(() => _controller!.controlsVisible = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _ensureController();
    final preferences = ref.watch(sharedPreferencesProvider);
    if (preferences.isLoading || _controller == null) {
      // Single-route loading state: full-screen black, no AppBar — the
      // overlay chevron below is the only back affordance and pops the
      // player route exactly once (same contract as the ready state).
      return Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            const Center(child: CircularProgressIndicator()),
            Positioned(
              top: MediaQuery.paddingOf(context).top + 8,
              left: 8,
              child: IconButton(
                // P4: pinned LTR so the chevron always points left even
                // under the app's RTL Directionality.
                icon: const Directionality(
                  textDirection: TextDirection.ltr,
                  child: Icon(
                    Icons.chevron_left,
                    size: 32,
                    color: Colors.white,
                  ),
                ),
                onPressed: () {
                  Navigator.pop(context);
                },
              ),
            ),
          ],
        ),
      );
    }
    if (preferences.hasError) {
      // Single-route error state: full-screen black, no AppBar widget.
      // The overlay chevron is the only back affordance (single pop to
      // the subject page); retry stays in-route, never pushes.
      if (kDebugMode) {
        debugPrint('preferences error: ${preferences.error}');
      }
      const message = 'تعذر تهيئة التخزين المحلي. يرجى المحاولة مرة أخرى.';
      return Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.rtl,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
              ),
            ),
            Positioned(
              top: MediaQuery.paddingOf(context).top + 8,
              left: 8,
              child: IconButton(
                // P4: pinned LTR so the chevron always points left even
                // under the app's RTL Directionality.
                icon: const Directionality(
                  textDirection: TextDirection.ltr,
                  child: Icon(
                    Icons.chevron_left,
                    size: 32,
                    color: Colors.white,
                  ),
                ),
                onPressed: () {
                  Navigator.pop(context);
                },
              ),
            ),
          ],
        ),
      );
    }
    return AnimatedBuilder(
      animation: _controller!,
      // Reference design has no app bar: the overlay top bar (back chevron
      // + title + quality pill) is the only chrome. The overlay back
      // chevron pops this route exactly once, landing directly on the
      // subject page — no intermediate route, no fullscreen-exit hop.
      builder: (context, _) {
        final authUser = ref.watch(authProvider).value;
        final phone = authUser?.phoneNumber.trim();
        final watermarkText = (phone != null && phone.isNotEmpty)
            ? phone
            : _controller!.userId;
        final resolvedDuration = _controller!.duration;
        if (resolvedDuration > Duration.zero) {
          final lectureId = _controller!.lectureId;
          final cached = ref.read(lectureResolvedDurationProvider)[lectureId];
          if (cached != resolvedDuration) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              ref
                  .read(lectureResolvedDurationProvider.notifier)
                  .record(lectureId, resolvedDuration);
            });
          }
        }
        final downloadState = ref.watch(
              videoDownloadControllerProvider.select(
                (map) => map[_controller!.lectureId],
              ),
            ) ??
            const LectureDownloadState();

        // Offline Mode button appears ONLY inside the video player for active
        // Pro & Max subscriptions — never shown for Free / Guest.
        final activeUserId =
            widget.studentId ?? FirebaseAuth.instance.currentUser?.uid ?? '';
        final subscription = activeUserId.isEmpty
            ? null
            : ref
                .watch(
                  activeSubscriptionProvider((
                    studentId: activeUserId,
                    subjectId: _controller!.subjectId,
                  )),
                )
                .asData
                ?.value;
        final bool hasActiveSub = subscription != null &&
            (subscription.status == 'active' ||
                subscription.status == 'trial') &&
            subscription.isWithinAcademicTerm;
        final List<PlanFeature> planFeatures = hasActiveSub
            ? (ref
                    .watch(planFeaturesProvider(subscription.planId))
                    .asData
                    ?.value ??
                const <PlanFeature>[])
            : const <PlanFeature>[];
        final bool canUseOfflineMode = hasActiveSub &&
            isOfflineModeAllowedForPlan(
              planId: subscription.planId,
              features: planFeatures,
            );
        final List<double> allowedSpeeds = hasActiveSub
            ? resolveAllowedPlaybackSpeeds(planFeatures)
            : const <double>[1.0];
        final String planIdLower =
            (subscription?.planId ?? '').trim().toLowerCase();
        final bool isMaxPlan = planIdLower.endsWith('_max') ||
            planIdLower == 'max' ||
            planIdLower == 'maximum';
        final Color offlineGradientStart = isMaxPlan
            ? AppColors.avatarBadgeMaxStart
            : AppColors.avatarBadgeProStart;
        final Color offlineGradientEnd = isMaxPlan
            ? AppColors.avatarBadgeMaxEnd
            : AppColors.avatarBadgeProEnd;
        final Color offlineAccent = isMaxPlan
            ? AppColors.avatarBadgeMaxStart
            : AppColors.avatarBadgeProEnd;

        return Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              VideoPlayerLayout(
                controller: _controller!,
                watermarkText: watermarkText,
                sectionButtonLabel: _sectionButtonLabel(),
                onDownloadTap: canUseOfflineMode
                    ? () => _handlePlayerDownloadTap(downloadState)
                    : null,
                isDownloading: downloadState.isDownloading,
                isPreparing: downloadState.isPreparing,
                isDownloaded: downloadState.isDownloaded,
                downloadProgress: downloadState.progress,
                offlineAccentColor: offlineAccent,
                onBack: () {
                  Navigator.pop(context);
                },
                onLecturesTap: _showEpisodesPanel,
                onUpgradeTap: () {
                  final navigator = Navigator.of(context);
                  final user = ref.read(authProvider).value;
                  if (user == null) return;
                  unawaited(navigator.push(MaterialPageRoute(
                    builder: (_) => MembershipPlansScreen(user: user),
                  )));
                },
                onPdfTap: () async {
                  if (_controller == null) return;
                  final navigator = Navigator.of(context);
                  final messenger = ScaffoldMessenger.of(context);
                  List<OpenableLectureDocument> documents = const [];
                  if (_controller!.isPlayingOffline) {
                    documents = await VideoDownloadController
                        .loadOfflineDocumentsForLecture(
                      subjectId: _controller!.subjectId,
                      lectureId: _controller!.lectureId,
                    );
                  } else {
                    try {
                      showDialog(
                        context: context,
                        barrierDismissible: false,
                        builder: (_) => const Center(
                          child: CircularProgressIndicator(),
                        ),
                      );

                      final resources = await _controller!.sourceResolver
                          .loadResources(_controller!.lectureId);

                      if (mounted) {
                        navigator.pop();
                      }
                      documents = LectureDocuments.fromResources(resources);
                    } catch (_) {
                      if (mounted) {
                        navigator.pop();
                      }
                      // Fallback to bundled offline PDFs if network dropped.
                      documents = await VideoDownloadController
                          .loadOfflineDocumentsForLecture(
                        subjectId: _controller!.subjectId,
                        lectureId: _controller!.lectureId,
                      );
                      if (documents.isEmpty) {
                        if (mounted) {
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text('تعذر تحميل موارد المحاضرة.'),
                            ),
                          );
                        }
                        return;
                      }
                    }
                  }

                  if (documents.isEmpty) {
                    if (mounted) {
                      messenger.showSnackBar(
                        const SnackBar(
                          content: Text('لا توجد ملفات متاحة لهذه المحاضرة.'),
                        ),
                      );
                    }
                    return;
                  }

                  // Float PDF directly over the full-screen playing video
                  // without pushing a new screen or shrinking the player.
                  if (documents.length == 1 && documents.single.isPdf) {
                    if (mounted) {
                      setState(() => _floatingPdf = documents.single);
                    }
                    return;
                  }

                  if (!mounted) return;
                  await showLectureDocumentsSheet(
                    this.context,
                    documents: documents,
                    subjectId: _controller!.subjectId,
                    lectureId: _controller!.lectureId,
                    videoController: _controller,
                    onOpenPdf: (doc) {
                      if (mounted) {
                        setState(() => _floatingPdf = doc);
                      }
                    },
                  );
                },
                onQualityTap: _showQualitySheet,
                onSpeedTap: allowedSpeeds.length > 1
                    ? () => _showSpeedSheet(allowedSpeeds)
                    : null,
                onBookmarkTap: _saveBookmark,
                onNextTap: () {
                  if (_controller!.hasNextEpisode) {
                    _controller!.nextEpisode();
                  }
                },
                onToggleControls: () {
                  _controller!.toggleControls();
                  _scheduleHideControls();
                },
              ),
              if (_controller!.isPlayingOffline || downloadState.isDownloaded)
                Positioned(
                  // Positioned to the left of the top-right Quality pill in
                  // VideoHeader so it never overlaps Auto/720p/1080p.
                  top: MediaQuery.paddingOf(context).top + 18,
                  right: MediaQuery.paddingOf(context).right + 110,
                  child: IgnorePointer(
                    child: Container(
                      key: const ValueKey('player_offline_mode_badge'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            offlineGradientStart.withValues(alpha: 0.92),
                            offlineGradientEnd.withValues(alpha: 0.92),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.55),
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.offline_pin_rounded,
                            color: Colors.white,
                            size: 14,
                          ),
                          SizedBox(width: 5),
                          Text(
                            'Offline Mode',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (_floatingPdf != null)
                Positioned.fill(
                  child: SafeArea(
                    child: PdfViewerScreen(
                      key: ValueKey('floating_pdf_${_floatingPdf!.resourceId}'),
                      resourceId: _floatingPdf!.resourceId,
                      title: _floatingPdf!.title,
                      subjectId: _controller!.subjectId,
                      lectureId: _controller!.lectureId,
                      storageProvider: _floatingPdf!.storageProvider,
                      videoController: _controller,
                      embeddedOverlay: true,
                      onClose: () {
                        if (mounted) {
                          setState(() => _floatingPdf = null);
                        }
                      },
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _handlePlayerDownloadTap(LectureDownloadState downloadState) async {
    final controller = _controller;
    if (controller == null) return;
    if (downloadState.isDownloading) return;

    final userId = widget.studentId ?? FirebaseAuth.instance.currentUser?.uid;
    if (userId == null || userId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى تسجيل الدخول أولاً.')),
      );
      return;
    }

    if (downloadState.isDownloaded) {
      final shouldDelete = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(controller.episodeTitle),
          content: const Text(
            'هذه المحاضرة محفوظة في Offline Mode للمشاهدة بدون إنترنت. هل تريد إزالتها من الجهاز؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إغلاق'),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('إزالة من Offline Mode'),
            ),
          ],
        ),
      );
      if (shouldDelete == true && mounted) {
        await ref
            .read(videoDownloadControllerProvider.notifier)
            .deleteDownloadedLecture(
              subjectId: controller.subjectId,
              lectureId: controller.lectureId,
            );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تمت إزالة المحاضرة من Offline Mode.')),
          );
        }
      }
      return;
    }

    final currentLecture = controller.episodes.cast<LectureSummary?>().firstWhere(
          (item) => item?.id == controller.lectureId,
          orElse: () => null,
        ) ??
        widget.initialEpisode;

    final outcome = await ref
        .read(videoDownloadControllerProvider.notifier)
        .downloadLecture(
          userId: userId,
          subjectId: controller.subjectId,
          lecture: currentLecture,
          preferredQuality: controller.selectedQuality,
        );
    if (!mounted) return;
    if (outcome.requiresUpgrade) {
      await showDownloadUpgradeSheet(
        context,
        title: currentLecture.title,
        currentPlanLabel: outcome.currentPlanLabel,
      );
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(outcome.message)));
  }

  /// Persists a bookmark for the current lecture at the current position.
  Future<void> _saveBookmark() async {
    final controller = _controller;
    if (controller == null) return;
    final userId = widget.studentId ?? FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) return;

    final messenger = ScaffoldMessenger.of(context);
    final position = controller.position;
    try {
      await ref.read(bookmarksRepositoryProvider).createBookmark(
            studentId: userId,
            subjectId: controller.subjectId,
            lectureId: controller.lectureId,
            title: controller.episodeTitle,
            videoTimestampSeconds: position.inSeconds,
          );
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'تم الحفظ عند الموضع ${_formatBookmarkTime(position)}.',
          ),
        ),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('تعذر حفظ الإشارة المرجعية.')),
      );
    }
  }

  static String _formatBookmarkTime(Duration duration) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(duration.inMinutes.remainder(60))}:${two(duration.inSeconds.remainder(60))}';
  }

  /// Section-aware toolbar label matching the reference design order:
  /// Lectures (explanation/default) | Revisions | Finals | Online.
  /// Resolved from the active episode's section against the catalog.
  String _sectionButtonLabel() {
    final sectionId = _controller?.sectionId;
    String? key;
    if (sectionId != null && sectionId.isNotEmpty) {
      for (final section in widget.seasons) {
        if (section.id == sectionId) {
          key = section.sectionKey?.toLowerCase();
          break;
        }
      }
    }
    return switch (key) {
      'revision' || 'revisions' => 'Revisions',
      'final_review' || 'final' || 'finals' => 'Finals',
      'online' => 'Online',
      _ => 'Lectures',
    };
  }

  Future<void> _showQualitySheet() async {
    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Quality',
      // Transparent barrier: the sheet itself paints the single reference
      // rgba(0,0,0,0.8) overlay and handles outside-tap close, so the
      // dialog barrier must not add a second dim layer.
      barrierColor: Colors.transparent,
      pageBuilder: (context, animation, secondaryAnimation) => Material(
        type: MaterialType.transparency,
        child: VideoQualitySheet(
          controller: _controller!,
          onClose: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }

  Future<void> _showSpeedSheet(List<double> allowedSpeeds) async {
    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Speed',
      barrierColor: Colors.transparent,
      pageBuilder: (context, animation, secondaryAnimation) => Material(
        type: MaterialType.transparency,
        child: VideoSpeedSheet(
          controller: _controller!,
          allowedSpeeds: allowedSpeeds,
          onClose: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }

  Future<void> _showEpisodesPanel() async {
    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Lectures',
      barrierColor: Colors.black,
      pageBuilder: (context, animation, secondaryAnimation) => Material(
        color: Colors.black,
        child: VideoLecturePanel(
          controller: _controller!,
          panelTitle: _sectionButtonLabel(),
          seasonLabel: _activeSeasonTitle(),
          onClose: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }

  /// Title of the active section for the season pill ('' hides it).
  String _activeSeasonTitle() {
    final sectionId = _controller?.sectionId;
    if (sectionId == null || sectionId.isEmpty) return '';
    for (final section in widget.seasons) {
      if (section.id == sectionId) return section.title;
    }
    return '';
  }

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller?.removeListener(_onControllerChanged);
    _controller?.dispose();
    // Restore the app-wide portrait + edge-to-edge chrome on exit.
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    unawaited(
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]),
    );
    super.dispose();
  }
}
