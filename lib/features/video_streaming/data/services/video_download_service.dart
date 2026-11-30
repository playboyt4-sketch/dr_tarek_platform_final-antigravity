import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/constants/bunny_playback_headers.dart';
import '../../../../core/device/device_identity_store.dart';
import '../../../lecture/data/datasources/pdf_remote_data_source.dart';
import '../../../membership/domain/entities/membership_entities.dart';
import '../../../membership/presentation/providers/membership_providers.dart';
import '../../../pdf_viewer/presentation/providers/pdf_viewer_providers.dart';
import '../../../subject_navigation/domain/entities/subject_learning_entities.dart';
import '../../domain/entities/playback_entities.dart';
import '../../presentation/components/video_documents_sheet.dart';
import '../../presentation/providers/video_streaming_providers.dart';

/// Shared state for a single lecture's offline download, observed by both the
/// external lecture card button and the in-player download toolbar button.
@immutable
class LectureDownloadState {
  final bool isDownloading;
  final bool isPreparing;
  final bool isDownloaded;
  final double progress;
  final String? resourceId;
  final String? subjectId;
  final bool isVideo;

  const LectureDownloadState({
    this.isDownloading = false,
    this.isPreparing = false,
    this.isDownloaded = false,
    this.progress = 0.0,
    this.resourceId,
    this.subjectId,
    this.isVideo = false,
  });

  LectureDownloadState copyWith({
    bool? isDownloading,
    bool? isPreparing,
    bool? isDownloaded,
    double? progress,
    String? resourceId,
    String? subjectId,
    bool? isVideo,
  }) {
    return LectureDownloadState(
      isDownloading: isDownloading ?? this.isDownloading,
      isPreparing: isPreparing ?? this.isPreparing,
      isDownloaded: isDownloaded ?? this.isDownloaded,
      progress: progress ?? this.progress,
      resourceId: resourceId ?? this.resourceId,
      subjectId: subjectId ?? this.subjectId,
      isVideo: isVideo ?? this.isVideo,
    );
  }
}

@immutable
class VideoDownloadActionOutcome {
  final bool success;
  final String message;
  final bool requiresUpgrade;
  final String? currentPlanLabel;

  const VideoDownloadActionOutcome({
    required this.success,
    required this.message,
    this.requiresUpgrade = false,
    this.currentPlanLabel,
  });
}

String _resolvePlanLabel(String planId) {
  final lower = planId.trim().toLowerCase();
  if (lower.endsWith('_max') || lower == 'max' || lower == 'maximum') {
    return 'MAX';
  }
  if (lower.endsWith('_pro') || lower == 'pro') return 'PRO';
  if (lower.endsWith('_guest') || lower == 'guest') return 'GUEST';
  if (lower.endsWith('_free') || lower == 'free') return 'FREE';
  return 'FREE';
}

/// Checks whether the student's active plan enables video Offline Mode.
/// Supports both the canonical `offline.mode` feature key (used in Firestore
/// `plan_features` for Pro/Max) and the legacy `video.download` key.
bool isVideoDownloadFeatureEnabled(List<PlanFeature> features) {
  return features.any(
    (item) =>
        (item.featureKey == 'offline.mode' ||
            item.featureKey == 'video.download') &&
        item.enabled == true,
  );
}

/// Resolves whether the **Offline Mode** action should be visible & enabled
/// inside the video player for a given [planId] and [features].
///
/// Policy:
/// - **FREE / GUEST / missing plan**: ALWAYS `false` (Offline Mode is hidden).
/// - **PRO / MAX**: enabled unless explicitly turned OFF via `offline.mode`
///   (or `video.download`) in `plan_features`.
bool isOfflineModeAllowedForPlan({
  required String? planId,
  required List<PlanFeature> features,
}) {
  if (planId == null || planId.trim().isEmpty) return false;
  final label = _resolvePlanLabel(planId);
  if (label != 'PRO' && label != 'MAX') return false;

  final offlineRow = features.cast<PlanFeature?>().firstWhere(
        (item) => item?.featureKey == 'offline.mode',
        orElse: () => null,
      );
  if (offlineRow != null) return offlineRow.enabled;

  final legacyDownloadRow = features.cast<PlanFeature?>().firstWhere(
        (item) => item?.featureKey == 'video.download',
        orElse: () => null,
      );
  if (legacyDownloadRow != null) return legacyDownloadRow.enabled;

  // Pro/Max default when plan_features has no explicit offline.mode row.
  return true;
}

/// Resolves the ascending list of playback speeds permitted by the student's
/// active subscription `plan_features` (`video.playback_speed.x0_5`, `x1_0`,
/// `x2_0`, `x3_0`, `x4_0`, etc.). Always includes `1.0` (normal speed).
List<double> resolveAllowedPlaybackSpeeds(List<PlanFeature> features) {
  final allowed = <double>{1.0};
  final regex = RegExp(r'^video\.playback_speed\.x(\d+)(?:_(\d+))?$');
  final explicitDisabled = <double>{};

  for (final feature in features) {
    final match = regex.firstMatch(feature.featureKey.trim().toLowerCase());
    if (match == null) continue;
    final major = match.group(1)!;
    final minor = match.group(2);
    final parsed = double.tryParse(minor == null ? major : '$major.$minor');
    if (parsed == null || parsed <= 0 || parsed > 4.0) continue;
    if (feature.enabled) {
      allowed.add(parsed);
    } else {
      explicitDisabled.add(parsed);
    }
  }

  // When 2.0x is enabled on the plan, also offer smooth intermediate 1.25x &
  // 1.5x steps unless explicitly disabled in plan_features.
  if (allowed.any((s) => s >= 2.0)) {
    if (!explicitDisabled.contains(1.25)) allowed.add(1.25);
    if (!explicitDisabled.contains(1.5)) allowed.add(1.5);
  }

  final sorted = allowed.toList()..sort();
  return sorted;
}

/// Formats a playback speed multiplier cleanly (`0.5x`, `1x`, `1.25x`, `2x`).
String formatPlaybackSpeedLabel(double speed) {
  if ((speed - speed.roundToDouble()).abs() < 0.001) {
    return '${speed.round()}x';
  }
  final text = speed.toStringAsFixed(2);
  if (text.endsWith('0')) {
    return '${text.substring(0, text.length - 1)}x';
  }
  return '${text}x';
}

/// Checks whether the student's active plan allows offline document downloads.
bool isPdfDownloadFeatureEnabled(List<PlanFeature> features) {
  return features.any(
    (item) =>
        (item.featureKey == 'pdf.download' || item.featureKey == 'pdf.offline') &&
        item.enabled == true,
  );
}

/// Returns the configured max downloaded videos cap (0 means unlimited).
int resolveVideoDownloadMaxCount(List<PlanFeature> features) {
  final feature = features.cast<PlanFeature?>().firstWhere(
    (item) =>
        item?.featureKey == 'video.download.max_count' &&
        item?.enabled == true,
    orElse: () => null,
  );
  if (feature == null) return 0;
  final raw = feature.featureValue;
  if (raw is int && raw > 0) return raw;
  if (raw is num && raw > 0) return raw.toInt();
  if (raw is String) {
    final parsed = int.tryParse(raw.trim());
    if (parsed != null && parsed > 0) return parsed;
  }
  return 0;
}

/// Builds the ordered list of Bunny MP4 quality candidates (capped at 1080p)
/// permitted by the student's plan so fallback works cleanly if one rendition
/// is missing on older Bunny uploads.
List<VideoQuality> resolveDownloadQualityCandidates({
  required List<PlanFeature> features,
  VideoQuality? preferredQuality,
}) {
  const ordered = <VideoQuality>[
    VideoQuality.q1080,
    VideoQuality.q720,
    VideoQuality.q480,
    VideoQuality.q360,
    VideoQuality.q240,
    VideoQuality.q144,
  ];
  final allowed = <VideoQuality>{};
  for (final feature in features) {
    if (!feature.enabled || !feature.featureKey.startsWith('video.quality.')) {
      continue;
    }
    if (feature.featureKey == 'video.quality.max') {
      final cap = VideoQuality.fromBackend(feature.featureValue);
      if (cap != VideoQuality.auto) {
        for (final q in ordered) {
          if (q.rank <= cap.rank) allowed.add(q);
        }
      }
      continue;
    }
    final parsed = VideoQuality.fromFeatureKey(feature.featureKey);
    if (parsed != VideoQuality.auto && parsed.rank <= VideoQuality.q1080.rank) {
      allowed.add(parsed);
    }
  }

  final pool = allowed.isEmpty
      ? <VideoQuality>[VideoQuality.q720, VideoQuality.q480, VideoQuality.q360]
      : ordered.where(allowed.contains).toList();

  if (preferredQuality != null &&
      preferredQuality != VideoQuality.auto &&
      preferredQuality.rank <= VideoQuality.q1080.rank &&
      (allowed.isEmpty || allowed.contains(preferredQuality))) {
    return <VideoQuality>[
      preferredQuality,
      ...pool.where((q) => q != preferredQuality),
    ];
  }
  return pool;
}

/// Manages local private-sandbox video and document offline downloads, ensuring
/// zero OOM buffering (streams MP4 bytes via IOSink) and live state syncing
/// across lecture cards and the video player toolbar.
class VideoDownloadController extends Notifier<Map<String, LectureDownloadState>> {
  static const String _prefPrefix = 'offline_lecture_';
  static const String _resourcePrefPrefix = 'offline_lecture_res_';
  static const String _kindPrefPrefix = 'offline_lecture_kind_';
  static const String _relPathPrefPrefix = 'offline_lecture_vrel_';
  static const String _expiryPrefPrefix = 'offline_lecture_vexp_';
  static const String _subjectPrefPrefix = 'offline_lecture_vsubj_';
  static const String _docsManifestPrefPrefix = 'offline_lecture_docs_';
  static const String _bundleV2MigratedKey = 'offline_bundle_v3_migrated';
  static const String _vaultDirName = '.dr_tarek_vault';
  static const String _videosDirName = 'videos';
  static const String _pdfsDirName = 'pdfs';
  static const String _attachmentsDirName = 'attachments';

  final Map<String, Future<VideoDownloadActionOutcome>> _inFlight =
      <String, Future<VideoDownloadActionOutcome>>{};

  @override
  Map<String, LectureDownloadState> build() => const <String, LectureDownloadState>{};

  static Future<Directory> _getVideosRoot() async {
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDir.path, _vaultDirName, _videosDirName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<Directory> _getPdfsRoot() async {
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDir.path, _vaultDirName, _pdfsDirName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Resolves a valid, non-expired private-sandbox offline PDF file path for
  /// [lectureId] + [resourceId], returning `null` if missing or expired.
  static Future<String?> resolveValidOfflinePdfPath({
    required String subjectId,
    required String lectureId,
    required String resourceId,
  }) async {
    if (kIsWeb) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final expiryStr = prefs.getString('$_expiryPrefPrefix$lectureId');
      if (expiryStr != null) {
        final expiry = DateTime.tryParse(expiryStr);
        if (expiry != null && DateTime.now().isAfter(expiry)) {
          return null;
        }
      }
      final root = await _getPdfsRoot();
      final file = File(p.join(root.path, subjectId, '${lectureId}_$resourceId.pdf'));
      if (await file.exists() && await file.length() > 0) {
        return file.path;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<Directory> _getAttachmentsRoot() async {
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDir.path, _vaultDirName, _attachmentsDirName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// One-time migration: clears legacy v1 video-only offline downloads that
  /// were saved before PDF/attachment bundling landed so students can re-save
  /// the complete lecture bundle (video + PDFs + attachments) cleanly.
  static Future<void> _ensureV2BundleMigration(SharedPreferences prefs) async {
    if (prefs.getBool(_bundleV2MigratedKey) == true) return;
    final legacyLectureIds = prefs
        .getKeys()
        .where((k) => k.startsWith(_prefPrefix))
        .map((k) => k.substring(_prefPrefix.length))
        .toList(growable: false);
    for (final lecId in legacyLectureIds) {
      if (prefs.getString('$_docsManifestPrefPrefix$lecId') == null) {
        await _purgeVideoFilesForLecture(prefs, lecId);
      }
    }
    await prefs.setBool(_bundleV2MigratedKey, true);
  }

  /// Resolves a valid, non-expired offline MP4 file path for [lectureId],
  /// returning `null` (and cleaning stale metadata) when missing or expired.
  static Future<String?> resolveValidOfflineVideoPath({
    required String subjectId,
    required String lectureId,
  }) async {
    if (kIsWeb) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await _ensureV2BundleMigration(prefs);
      final downloaded = prefs.getBool('$_prefPrefix$lectureId') ?? false;
      final kind = prefs.getString('$_kindPrefPrefix$lectureId');
      final relPath = prefs.getString('$_relPathPrefPrefix$lectureId');
      if (!downloaded || kind != 'video' || relPath == null || relPath.isEmpty) {
        return null;
      }
      final storedSubject = prefs.getString('$_subjectPrefPrefix$lectureId');
      if (storedSubject != null && storedSubject != subjectId) {
        return null;
      }

      final expiryStr = prefs.getString('$_expiryPrefPrefix$lectureId');
      if (expiryStr != null) {
        final expiry = DateTime.tryParse(expiryStr);
        if (expiry != null && DateTime.now().isAfter(expiry)) {
          await _purgeVideoFilesForLecture(prefs, lectureId);
          return null;
        }
      }

      final root = await _getVideosRoot();
      final file = File(p.join(root.path, relPath));
      if (!await file.exists() || await file.length() <= 0) {
        await _purgeVideoFilesForLecture(prefs, lectureId);
        return null;
      }
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// Loads the locally saved offline documents (PDFs) bundled with [lectureId]
  /// when the student enabled Offline Mode. Returns an empty list if none exist.
  static Future<List<OpenableLectureDocument>> loadOfflineDocumentsForLecture({
    required String subjectId,
    required String lectureId,
  }) async {
    if (kIsWeb) return const <OpenableLectureDocument>[];
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_docsManifestPrefPrefix$lectureId');
      if (raw == null || raw.isEmpty) return const <OpenableLectureDocument>[];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <OpenableLectureDocument>[];
      final docs = <OpenableLectureDocument>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final resId = (item['resourceId'] as String?)?.trim() ?? '';
        if (resId.isEmpty) continue;
        docs.add(
          OpenableLectureDocument(
            resourceId: resId,
            title: (item['title'] as String?)?.trim().isNotEmpty == true
                ? (item['title'] as String).trim()
                : 'ملف المحاضرة',
            isPdf: item['isPdf'] != false,
            storageProvider: (item['storageProvider'] as String?) ?? 'firebase',
          ),
        );
      }
      return docs;
    } catch (_) {
      return const <OpenableLectureDocument>[];
    }
  }

  static Future<void> _purgeVideoFilesForLecture(
    SharedPreferences prefs,
    String lectureId,
  ) async {
    final relPath = prefs.getString('$_relPathPrefPrefix$lectureId');
    if (relPath != null && relPath.isNotEmpty) {
      try {
        final root = await _getVideosRoot();
        final file = File(p.join(root.path, relPath));
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
    await prefs.remove('$_prefPrefix$lectureId');
    await prefs.remove('$_resourcePrefPrefix$lectureId');
    await prefs.remove('$_kindPrefPrefix$lectureId');
    await prefs.remove('$_relPathPrefPrefix$lectureId');
    await prefs.remove('$_expiryPrefPrefix$lectureId');
    await prefs.remove('$_subjectPrefPrefix$lectureId');
    await prefs.remove('$_docsManifestPrefPrefix$lectureId');
  }

  Future<void> syncLectureStatus({
    required String subjectId,
    required String lectureId,
  }) async {
    if (state[lectureId]?.isDownloading == true) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await _ensureV2BundleMigration(prefs);
      final downloaded = prefs.getBool('$_prefPrefix$lectureId') ?? false;
      final resId = prefs.getString('$_resourcePrefPrefix$lectureId');
      final kind = prefs.getString('$_kindPrefPrefix$lectureId');

      if (!downloaded || resId == null) {
        _setLectureState(
          lectureId,
          const LectureDownloadState(isDownloaded: false),
        );
        return;
      }

      if (kind == 'video') {
        final path = await resolveValidOfflineVideoPath(
          subjectId: subjectId,
          lectureId: lectureId,
        );
        _setLectureState(
          lectureId,
          LectureDownloadState(
            isDownloaded: path != null,
            resourceId: path != null ? resId : null,
            subjectId: path != null ? subjectId : null,
            isVideo: path != null,
          ),
        );
        return;
      }

      final drmRepo = await ref.read(drmRepositoryProvider.future);
      final hasPdf = await drmRepo.hasEncryptedFile(
        subjectId: subjectId,
        resourceId: resId,
      );
      _setLectureState(
        lectureId,
        LectureDownloadState(
          isDownloaded: hasPdf,
          resourceId: hasPdf ? resId : null,
          subjectId: hasPdf ? subjectId : null,
          isVideo: false,
        ),
      );
    } catch (_) {}
  }

  void _setLectureState(String lectureId, LectureDownloadState next) {
    state = <String, LectureDownloadState>{
      ...state,
      lectureId: next,
    };
  }

  Future<VideoDownloadActionOutcome> downloadLecture({
    required String userId,
    required String subjectId,
    required LectureSummary lecture,
    VideoQuality preferredQuality = VideoQuality.q720,
  }) {
    final existing = _inFlight[lecture.id];
    if (existing != null) return existing;
    final task = _performDownload(
      userId: userId,
      subjectId: subjectId,
      lecture: lecture,
      preferredQuality: preferredQuality,
    ).whenComplete(() => _inFlight.remove(lecture.id));
    _inFlight[lecture.id] = task;
    return task;
  }

  Future<VideoDownloadActionOutcome> _performDownload({
    required String userId,
    required String subjectId,
    required LectureSummary lecture,
    required VideoQuality preferredQuality,
  }) async {
    if (kIsWeb) {
      return const VideoDownloadActionOutcome(
        success: false,
        message: 'التحميل أوفلاين متاح في تطبيق الهاتف فقط.',
      );
    }
    if (lecture.isLocked) {
      return const VideoDownloadActionOutcome(
        success: false,
        message: 'المحاضرة مقفلة، يرجى تفعيل الاشتراك أولاً.',
      );
    }

    try {
      // 1) Check subscription + plan features BEFORE setting isDownloading: true
      //    so Free / unauthorized plans never flash or hang on a spinner.
      final subscription = await ref
          .read(
            activeSubscriptionProvider((
              studentId: userId,
              subjectId: subjectId,
            )).future,
          )
          .timeout(const Duration(seconds: 12));
      if (subscription == null ||
          (subscription.status != 'active' && subscription.status != 'trial') ||
          !subscription.isWithinAcademicTerm) {
        return const VideoDownloadActionOutcome(
          success: false,
          requiresUpgrade: true,
          currentPlanLabel: 'FREE',
          message: 'يرجى التأكد من وجود اشتراك نشط للمادة أو الترقية للتحميل.',
        );
      }

      final features = await ref
          .read(planFeaturesProvider(subscription.planId).future)
          .timeout(const Duration(seconds: 12));
      final planLabel = _resolvePlanLabel(subscription.planId);

      // Immediate plan gate BEFORE loading resources or showing any spinner:
      // Offline Mode is exclusively for Pro and Max plans.
      final canDownloadVideo = isOfflineModeAllowedForPlan(
        planId: subscription.planId,
        features: features,
      );
      final canDownloadPdf =
          canDownloadVideo || isPdfDownloadFeatureEnabled(features);
      if (!canDownloadVideo && !canDownloadPdf) {
        return VideoDownloadActionOutcome(
          success: false,
          requiresUpgrade: true,
          currentPlanLabel: planLabel,
          message: 'ميزة Offline Mode متاحة لباقتي Pro و Max فقط.',
        );
      }

      // Eligible Pro/Max student: immediately show preparing indicator so the
      // button never looks unresponsive while fetching resources & signed URL.
      _setLectureState(
        lecture.id,
        LectureDownloadState(
          isDownloading: true,
          isPreparing: true,
          progress: 0.0,
          subjectId: subjectId,
          isVideo: true,
        ),
      );

      final resolver = ref.read(videoSourceResolverProvider);
      final resources = await resolver
          .loadResources(lecture.id)
          .timeout(const Duration(seconds: 15));
      final videoResource = resources
          .cast<VideoResource?>()
          .firstWhere(
            (r) =>
                r != null &&
                r.isVideo &&
                r.bunnyVideoId != null &&
                r.bunnyVideoId!.trim().isNotEmpty,
            orElse: () => null,
          );

      if (videoResource != null) {
        if (!canDownloadVideo) {
          _setLectureState(lecture.id, const LectureDownloadState());
          return VideoDownloadActionOutcome(
            success: false,
            requiresUpgrade: true,
            currentPlanLabel: planLabel,
            message: 'تحميل الفيديوهات أوفلاين متاح في باقتي Pro و Max فقط.',
          );
        }

        final prefs = await SharedPreferences.getInstance();
        final maxCount = resolveVideoDownloadMaxCount(features);
        if (maxCount > 0) {
          final downloadedCount = prefs
              .getKeys()
              .where(
                (k) =>
                    k.startsWith(_kindPrefPrefix) &&
                    prefs.getString(k) == 'video' &&
                    k != '$_kindPrefPrefix${lecture.id}',
              )
              .length;
          if (downloadedCount >= maxCount) {
            _setLectureState(lecture.id, const LectureDownloadState());
            return VideoDownloadActionOutcome(
              success: false,
              message:
                  'تم الوصول للحد الأقصى للتنزيلات في باقتك ($maxCount محاضرة). احذف محاضرة أولاً.',
            );
          }
        }

        final candidates = resolveDownloadQualityCandidates(
          features: features,
          preferredQuality: preferredQuality,
        );
        final functions = FirebaseFunctions.instance;
        final deviceId = await const DeviceIdentityStore().getOrCreate();

        final root = await _getVideosRoot();
        final relPath = p.join(
          subjectId,
          '${lecture.id}_${videoResource.id}.mp4',
        );
        final finalFile = File(p.join(root.path, relPath));
        await finalFile.parent.create(recursive: true);
        final partFile = File('${finalFile.path}.part');

        bool downloadedOk = false;
        Object? lastError;
        int? lastHttpStatus;

        for (final quality in candidates) {
          try {
            final response = await functions
                .httpsCallable('generateBunnySignedUrl')
                .call(<String, dynamic>{
                  'videoId': videoResource.bunnyVideoId!.trim(),
                  'quality': quality.backendValue,
                  'subjectId': subjectId,
                  'lectureId': lecture.id,
                  if (videoResource.bunnyLibraryId != null)
                    'libraryId': videoResource.bunnyLibraryId,
                  'format': 'mp4',
                  'deviceId': deviceId,
                })
                .timeout(const Duration(seconds: 20));
            final data = Map<String, dynamic>.from(response.data as Map);
            final rawUrl = data['url'] as String?;
            if (rawUrl == null || rawUrl.isEmpty) continue;

            final httpResult = await _streamUrlToFile(
              url: Uri.parse(rawUrl),
              targetPartFile: partFile,
              finalFile: finalFile,
              headers: bunnyPlaybackHttpHeaders,
              onProgress: (pVal) {
                _setLectureState(
                  lecture.id,
                  LectureDownloadState(
                    isDownloading: true,
                    isPreparing: false,
                    progress: pVal,
                    resourceId: videoResource.id,
                    subjectId: subjectId,
                    isVideo: true,
                  ),
                );
              },
            );
            if (httpResult.ok) {
              downloadedOk = true;
              break;
            }
            lastHttpStatus = httpResult.statusCode;
          } catch (e) {
            lastError = e;
            // Try next fallback quality unless explicitly forbidden/denied.
            if (e is FirebaseFunctionsException &&
                (e.code == 'permission-denied' ||
                    e.code == 'resource-exhausted')) {
              rethrow;
            }
          }
        }

        if (!downloadedOk) {
          if (await partFile.exists()) await partFile.delete();
          if (lastError != null) {
            throw lastError;
          }
          _setLectureState(lecture.id, const LectureDownloadState());
          final statusSuffix = lastHttpStatus != null ? ' (HTTP $lastHttpStatus)' : '';
          return VideoDownloadActionOutcome(
            success: false,
            message:
                'تعذر العثور على ملف MP4 قابل للتحميل لهذا الفيديو حالياً$statusSuffix. يرجى التواصل مع الدعم لتفعيل MP4 Fallback على الفيديو.',
          );
        }

        final expiry =
            subscription.endDate ?? DateTime.now().add(const Duration(days: 30));

        // Bundle ALL attached PDFs and lecture attachments into offline storage
        // so Offline Mode includes the video + PDFs + any lecture attachments.
        final attachedDocs = LectureDocuments.fromResources(resources);
        final savedDocsManifest = <Map<String, dynamic>>[];
        if (attachedDocs.isNotEmpty) {
          final drmRepo = await ref.read(drmRepositoryProvider.future);
          final pdfSource = PdfRemoteDataSource();
          for (final doc in attachedDocs) {
            try {
              PdfSignedUrlResult? urlResult;
              try {
                urlResult = await pdfSource
                    .getDownloadUrl(
                      doc.resourceId,
                      storageProvider: doc.storageProvider,
                    )
                    .timeout(const Duration(seconds: 20));
              } catch (_) {
                // Fallback to view signed URL (uses `pdf.access`, which Pro/Max
                // always have even when legacy `pdf.download` is not enabled).
                urlResult = await pdfSource
                    .getViewUrl(
                      doc.resourceId,
                      storageProvider: doc.storageProvider,
                    )
                    .timeout(const Duration(seconds: 20));
              }

              final docBytes = await _downloadSmallBytes(
                Uri.parse(urlResult.url),
                headers: doc.storageProvider == 'bunny'
                    ? bunnyPlaybackHttpHeaders
                    : const <String, String>{},
                onProgress: (_) {},
              );

              if (doc.isPdf) {
                // Save to private app sandbox vault first (always works offline
                // even if iOS Keychain is locked/unavailable) AND save to the
                // encrypted DRM vault with subscription `expiry` (NOT the
                // 10-minute signed URL expiry!).
                final pdfRoot = await _getPdfsRoot();
                final pdfFile = File(
                  p.join(pdfRoot.path, subjectId, '${lecture.id}_${doc.resourceId}.pdf'),
                );
                await pdfFile.parent.create(recursive: true);
                await pdfFile.writeAsBytes(docBytes, flush: true);
                try {
                  await drmRepo.saveEncryptedFile(
                    subjectId: subjectId,
                    resourceId: doc.resourceId,
                    plaintextBytes: docBytes,
                    userId: userId,
                    expiresAt: expiry,
                  );
                } catch (_) {}
              } else {
                final attRoot = await _getAttachmentsRoot();
                final attFile = File(
                  p.join(attRoot.path, subjectId, '${lecture.id}_${doc.resourceId}'),
                );
                await attFile.parent.create(recursive: true);
                await attFile.writeAsBytes(docBytes, flush: true);
              }

              savedDocsManifest.add(<String, dynamic>{
                'resourceId': doc.resourceId,
                'title': doc.title,
                'isPdf': doc.isPdf,
                'storageProvider': doc.storageProvider,
              });
            } catch (e) {
              debugPrint(
                '[OfflineMode] Failed to bundle doc ${doc.resourceId}: $e',
              );
            }
          }
        }

        await prefs.setBool('$_prefPrefix${lecture.id}', true);
        await prefs.setString(
          '$_resourcePrefPrefix${lecture.id}',
          videoResource.id,
        );
        await prefs.setString('$_kindPrefPrefix${lecture.id}', 'video');
        await prefs.setString('$_relPathPrefPrefix${lecture.id}', relPath);
        await prefs.setString(
          '$_expiryPrefPrefix${lecture.id}',
          expiry.toIso8601String(),
        );
        await prefs.setString('$_subjectPrefPrefix${lecture.id}', subjectId);
        if (savedDocsManifest.isNotEmpty) {
          await prefs.setString(
            '$_docsManifestPrefPrefix${lecture.id}',
            jsonEncode(savedDocsManifest),
          );
        } else {
          await prefs.remove('$_docsManifestPrefPrefix${lecture.id}');
        }

        _setLectureState(
          lecture.id,
          LectureDownloadState(
            isDownloading: false,
            isDownloaded: true,
            progress: 1.0,
            resourceId: videoResource.id,
            subjectId: subjectId,
            isVideo: true,
          ),
        );
        final pdfSuffix = savedDocsManifest.isNotEmpty ? ' وملفات الـ PDF المرفقة' : '';
        return VideoDownloadActionOutcome(
          success: true,
          message:
              'تم حفظ فيديو «${lecture.title}»$pdfSuffix في Offline Mode للمشاهدة بدون إنترنت.',
        );
      }

      // Fallback for document-only lectures (no video attached).
      final documents = LectureDocuments.fromResources(resources);
      if (documents.isEmpty) {
        _setLectureState(lecture.id, const LectureDownloadState());
        return const VideoDownloadActionOutcome(
          success: false,
          message: 'لا توجد ملفات أو فيديوهات قابلة للتحميل لهذه المحاضرة.',
        );
      }
      if (!isPdfDownloadFeatureEnabled(features)) {
        _setLectureState(lecture.id, const LectureDownloadState());
        return VideoDownloadActionOutcome(
          success: false,
          requiresUpgrade: true,
          currentPlanLabel: planLabel,
          message: 'التحميل أوفلاين غير متاح في باقتك الحالية.',
        );
      }

      final doc = documents.first;
      _setLectureState(
        lecture.id,
        LectureDownloadState(
          isDownloading: true,
          progress: 0.01,
          resourceId: doc.resourceId,
          subjectId: subjectId,
          isVideo: false,
        ),
      );
      final result = await PdfRemoteDataSource()
          .getDownloadUrl(
            doc.resourceId,
            storageProvider: doc.storageProvider,
          )
          .timeout(const Duration(seconds: 15));
      final bytes = await _downloadSmallBytes(
        Uri.parse(result.url),
        onProgress: (pVal) {
          _setLectureState(
            lecture.id,
            LectureDownloadState(
              isDownloading: true,
              progress: pVal,
              resourceId: doc.resourceId,
              subjectId: subjectId,
              isVideo: false,
            ),
          );
        },
      );
      final drmRepo = await ref.read(drmRepositoryProvider.future);
      await drmRepo.saveEncryptedFile(
        subjectId: subjectId,
        resourceId: doc.resourceId,
        plaintextBytes: bytes,
        userId: userId,
        expiresAt: result.expiresAt,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('$_prefPrefix${lecture.id}', true);
      await prefs.setString('$_resourcePrefPrefix${lecture.id}', doc.resourceId);
      await prefs.setString('$_kindPrefPrefix${lecture.id}', 'pdf');
      await prefs.setString('$_subjectPrefPrefix${lecture.id}', subjectId);

      _setLectureState(
        lecture.id,
        LectureDownloadState(
          isDownloading: false,
          isDownloaded: true,
          progress: 1.0,
          resourceId: doc.resourceId,
          subjectId: subjectId,
          isVideo: false,
        ),
      );
      return VideoDownloadActionOutcome(
        success: true,
        message:
            'تم تحميل «${lecture.title}» بنجاح ومتاحة للمذاكرة بدون إنترنت.',
      );
    } on TimeoutException {
      _setLectureState(lecture.id, const LectureDownloadState());
      return const VideoDownloadActionOutcome(
        success: false,
        message: 'انتهت مهلة التحميل. يرجى التحقق من سرعة الإنترنت والمحاولة مرة أخرى.',
      );
    } on FirebaseFunctionsException catch (e) {
      _setLectureState(lecture.id, const LectureDownloadState());
      final msg = (e.message != null && e.message!.trim().isNotEmpty)
          ? e.message!
          : 'تعذر تحميل المحاضرة حالياً.';
      return VideoDownloadActionOutcome(success: false, message: msg);
    } catch (_) {
      _setLectureState(lecture.id, const LectureDownloadState());
      return const VideoDownloadActionOutcome(
        success: false,
        message: 'تعذر تحميل المحاضرة. يرجى التحقق من الاتصال والمحاولة مرة أخرى.',
      );
    }
  }

  Future<void> deleteDownloadedLecture({
    required String subjectId,
    required String lectureId,
  }) async {
    final current = state[lectureId];
    final prefs = await SharedPreferences.getInstance();
    final resId =
        current?.resourceId ?? prefs.getString('$_resourcePrefPrefix$lectureId');
    final kind = prefs.getString('$_kindPrefPrefix$lectureId');

    if (kind == 'video' || current?.isVideo == true) {
      // Also delete any bundled offline PDFs stored in the DRM vault.
      final bundledDocs = await loadOfflineDocumentsForLecture(
        subjectId: subjectId,
        lectureId: lectureId,
      );
      if (bundledDocs.isNotEmpty) {
        try {
          final drmRepo = await ref.read(drmRepositoryProvider.future);
          final pdfRoot = await _getPdfsRoot();
          for (final doc in bundledDocs) {
            await drmRepo.deleteEncryptedFile(
              subjectId: subjectId,
              resourceId: doc.resourceId,
            );
            final pdfFile = File(
              p.join(pdfRoot.path, subjectId, '${lectureId}_${doc.resourceId}.pdf'),
            );
            if (await pdfFile.exists()) {
              await pdfFile.delete();
            }
          }
        } catch (_) {}
      }
      await _purgeVideoFilesForLecture(prefs, lectureId);
    } else {
      if (resId != null) {
        try {
          final drmRepo = await ref.read(drmRepositoryProvider.future);
          await drmRepo.deleteEncryptedFile(
            subjectId: subjectId,
            resourceId: resId,
          );
        } catch (_) {}
      }
      await prefs.remove('$_prefPrefix$lectureId');
      await prefs.remove('$_resourcePrefPrefix$lectureId');
      await prefs.remove('$_kindPrefPrefix$lectureId');
      await prefs.remove('$_subjectPrefPrefix$lectureId');
    }

    _setLectureState(lectureId, const LectureDownloadState(isDownloaded: false));
  }

  static Future<({bool ok, int? statusCode})> _streamUrlToFile({
    required Uri url,
    required File targetPartFile,
    required File finalFile,
    required Map<String, String> headers,
    required void Function(double progress) onProgress,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(url).timeout(const Duration(seconds: 15));
      headers.forEach(req.headers.set);
      final response = await req.close().timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        return (ok: false, statusCode: response.statusCode);
      }

      if (await targetPartFile.exists()) {
        await targetPartFile.delete();
      }
      final sink = targetPartFile.openWrite();
      final headerLen = int.tryParse(
        response.headers.value(HttpHeaders.contentLengthHeader) ?? '',
      );
      final total = response.contentLength > 0
          ? response.contentLength
          : (headerLen != null && headerLen > 0 ? headerLen : -1);
      var received = 0;
      var lastPercent = -1;
      var lastEmit = DateTime.fromMillisecondsSinceEpoch(0);

      void emit(double val) {
        final clamped = val.clamp(0.01, 1.0);
        final pct = (clamped * 100).round();
        final now = DateTime.now();
        if (pct != lastPercent ||
            now.difference(lastEmit) >= const Duration(milliseconds: 200)) {
          lastPercent = pct;
          lastEmit = now;
          onProgress(clamped);
        }
      }

      emit(0.01);
      try {
        await for (final chunk
            in response.timeout(const Duration(seconds: 30))) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            emit(received / total);
          } else {
            // Chunked stream fallback without Content-Length: smooth asymptotic
            // progress (1%..95%) so the UI keeps updating meaningfully.
            final mb = received / (1024 * 1024);
            emit(0.05 + (0.90 * (mb / (mb + 25.0))));
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (received <= 0) {
        if (await targetPartFile.exists()) await targetPartFile.delete();
        return (ok: false, statusCode: response.statusCode);
      }

      if (await finalFile.exists()) {
        await finalFile.delete();
      }
      await targetPartFile.rename(finalFile.path);
      onProgress(1.0);
      return (ok: true, statusCode: response.statusCode);
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<int>> _downloadSmallBytes(
    Uri url, {
    Map<String, String> headers = const <String, String>{},
    required void Function(double progress) onProgress,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client
          .getUrl(url)
          .timeout(const Duration(seconds: 15));
      headers.forEach(request.headers.set);
      final response = await request
          .close()
          .timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}', uri: url);
      }
      final headerLen = int.tryParse(
        response.headers.value(HttpHeaders.contentLengthHeader) ?? '',
      );
      final total = response.contentLength > 0
          ? response.contentLength
          : (headerLen != null && headerLen > 0 ? headerLen : -1);
      var received = 0;
      var lastPercent = -1;
      final bytes = <int>[];
      onProgress(0.01);
      await for (final chunk
          in response.timeout(const Duration(seconds: 30))) {
        bytes.addAll(chunk);
        received += chunk.length;
        if (total > 0) {
          final pVal = (received / total).clamp(0.01, 1.0);
          final pct = (pVal * 100).round();
          if (pct != lastPercent) {
            lastPercent = pct;
            onProgress(pVal);
          }
        }
      }
      onProgress(1.0);
      return bytes;
    } finally {
      client.close(force: true);
    }
  }
}

final videoDownloadControllerProvider =
    NotifierProvider<VideoDownloadController, Map<String, LectureDownloadState>>(
  VideoDownloadController.new,
);
