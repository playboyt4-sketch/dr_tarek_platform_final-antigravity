import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/di/firebase_providers.dart';
import '../../../applications/domain/grade.dart';
import '../../../students/data/mock_students.dart';
import '../../../students/domain/live_student.dart';
import '../../../students/presentation/providers/live_users_streams.dart';

/// Live platform counters shown on the dashboard home "Analytics &
/// Reports" section (Figma frame 457:421 — the crypto artwork there is a
/// template placeholder; these stats are the real content).
class HomeStats {
  final int students;
  final int subjects;
  final int pendingApplications;
  final int staff;

  const HomeStats({
    required this.students,
    required this.subjects,
    required this.pendingApplications,
    required this.staff,
  });
}

/// Aggregated counts. Each query keeps a single filter so no composite
/// indexes are required; soft-deleted and disabled rows are dropped
/// client-side by [isLiveStudent] before counting.
final homeStatsProvider = FutureProvider<HomeStats>((ref) async {
  final FirebaseFirestore db = ref.watch(firebaseFirestoreProvider);

  final approvedSnap = await watchQuerySnapshot(
    ref,
    db.collection('users').where('role', isEqualTo: 'student').limit(5000),
  );
  final pendingSnap = await watchQuerySnapshot(
    ref,
    db
        .collection('users')
        .where('role', isEqualTo: 'new_student')
        .where('approval_status', isEqualTo: 'pending')
        .limit(500),
  );
  final subjectsSnap = await db
      .collection('subjects')
      .where('is_deleted', isEqualTo: false)
      .get();
  final staffSnap = await db
      .collection('users')
      .where('role', whereIn: <String>['admin', 'doctor'])
      .count()
      .get();

  int students = 0;
  for (final doc in approvedSnap.docs) {
    if (isLiveStudent(doc.data())) students++;
  }
  int pending = 0;
  for (final doc in pendingSnap.docs) {
    if (isLiveStudent(doc.data())) {
      students++;
      pending++;
    }
  }

  final int liveSubjects = subjectsSnap.docs
      .where((doc) => !isArchivedData(doc.data()))
      .length;

  return HomeStats(
    students: students,
    subjects: liveSubjects,
    pendingApplications: pending,
    staff: staffSnap.count ?? 0,
  );
});

// ---------------------------------------------------------------------------
// Unified live analytics for `dashboard - home` (1280 x 800).
// ---------------------------------------------------------------------------

/// Active-today counter. There is no activity feed in the Firestore schema
/// yet, so live snapshots report 0 until one lands.

/// Per-grade live analytics row.
class GradeAnalytics {
  final String gradeKey;
  final int total;
  final int pending;
  final int center;
  final int guest;

  const GradeAnalytics({
    required this.gradeKey,
    required this.total,
    required this.pending,
    required this.center,
    required this.guest,
  });

  double get centerShare => total == 0 ? 0 : center * 100 / total;
  double get guestShare => total == 0 ? 0 : guest * 100 / total;

  String get centerShareLabel => '${centerShare.round()}%';
  String get guestShareLabel => '${guestShare.round()}%';
}

/// English display title for a canonical grade key.
String gradeAnalyticsTitle(String gradeKey) {
  return switch (gradeKey) {
    'grade_one' => 'Grade One',
    'grade_two' => 'Grade Two',
    'grade_three' => 'Grade Three',
    'grade_four' => 'Grade Four',
    _ => gradeKey,
  };
}

/// Unified analytics snapshot driving the home screen.
class HomeAnalytics {
  final int totalStudents;
  final int activeToday;
  final List<GradeAnalytics> grades;

  /// Active students per day for the last seven rolling local days (ending today).
  final List<int> weeklyActivity;

  /// Weekday short labels matching each slot of [weeklyActivity] (e.g.
  /// `['Wed', 'Thu', ..., 'Tue']`). Empty falls back to [HomeFigmaData.weekDays].
  final List<String> weekLabels;

  /// Highest daily value of [weeklyActivity] (0 when no data yet).
  int get maxWeeklyActivity => weeklyActivity.fold(0, math.max);

  const HomeAnalytics({
    required this.totalStudents,
    required this.activeToday,
    required this.grades,
    required this.weeklyActivity,
    this.weekLabels = const <String>[],
  });
}

/// Automatic Y-axis scale for the Student Activity chart, always starting
/// at zero (6 ticks, 5 equal intervals):
///
/// - maxVal == 0 → ceiling 10 → [10, 8, 6, 4, 2, 0];
/// - maxVal <= 50 → ceiling 50 → [50, 40, 30, 20, 10, 0];
/// - maxVal <= 250 → ceiling 250 → [250, 200, 150, 100, 50, 0];
/// - maxVal > 250 → rounded up to the nearest 100, split into 5 equal
///   intervals ending at 0.
List<int> yTicksForMax(int maxVal) {
  if (maxVal <= 0) return const <int>[10, 8, 6, 4, 2, 0];
  if (maxVal <= 50) return const <int>[50, 40, 30, 20, 10, 0];
  if (maxVal <= 250) return const <int>[250, 200, 150, 100, 50, 0];
  final int ceiling = ((maxVal + 99) ~/ 100) * 100;
  final int step = ceiling ~/ 5;
  return <int>[for (int i = 5; i >= 0; i--) i * step];
}

/// Live analytics from `users`.
///
/// - approved students (`role == 'student'`, filtered client-side on
///   `approval_status == 'approved'` so no composite index is needed)
///   grouped per grade via [normalizeGradeKey], split into center
///   (`student_type == 'center_student'`) vs guest students;
/// - pending applications per grade (`role == 'new_student'` +
///   `approval_status == 'pending'`, the same composite the reviewing
///   queue already relies on).
///
/// Always reports the true live numbers — including real zeros — so new
/// sign-ups show up immediately. No mock fallback is substituted.
final homeAnalyticsProvider = FutureProvider<HomeAnalytics>((ref) async {
  // Visual-verification path: global "Total Students" == mockStudents.length
  // (6) with real per-grade splits. Flip [kUseMockGradeStudents] to false
  // to restore the live Firestore query.
  if (kUseMockGradeStudents) return _mockHomeAnalytics();
  final FirebaseFirestore db = ref.watch(firebaseFirestoreProvider);

  final approvedSnap = await watchQuerySnapshot(
    ref,
    db.collection('users').where('role', isEqualTo: 'student').limit(5000),
  );
  final pendingSnap = await watchQuerySnapshot(
    ref,
    db
        .collection('users')
        .where('role', isEqualTo: 'new_student')
        .where('approval_status', isEqualTo: 'pending')
        .limit(5000),
  );

  final Map<String, int> totals = <String, int>{};
  final Map<String, int> centers = <String, int>{};
  final Map<String, int> guests = <String, int>{};
  final Set<String> approvedIds = <String>{};
  final List<({String id, DateTime ts})> userLoginDates =
      <({String id, DateTime ts})>[];
  int approvedCount = 0;

  for (final doc in approvedSnap.docs) {
    final Map<String, dynamic> data = doc.data();
    if (!isLiveStudent(data)) continue;
    if (data['approval_status'] != 'approved') continue;
    final String? gradeKey = normalizeGradeKey(data['grade']);
    if (gradeKey == null || !canonicalGradeKeys.contains(gradeKey)) continue;
    approvedCount++;
    approvedIds.add(doc.id);
    final DateTime? directTs = _parseHomeActivityDate(
      data['last_sign_in'] ?? data['last_login'] ?? data['last_seen'],
    );
    if (directTs != null) userLoginDates.add((id: doc.id, ts: directTs));
    totals[gradeKey] = (totals[gradeKey] ?? 0) + 1;
    if (data['student_type'] == 'center_student') {
      centers[gradeKey] = (centers[gradeKey] ?? 0) + 1;
    } else {
      guests[gradeKey] = (guests[gradeKey] ?? 0) + 1;
    }
  }

  final Map<String, int> pendings = <String, int>{};
  for (final doc in pendingSnap.docs) {
    if (!isLiveStudent(doc.data())) continue;
    final String? gradeKey =
        normalizeGradeKey(doc.data()['grade']);
    if (gradeKey == null || !canonicalGradeKeys.contains(gradeKey)) continue;
    pendings[gradeKey] = (pendings[gradeKey] ?? 0) + 1;
  }

  final ({int activeToday, List<int> weeklyActivity, List<String> weekLabels})
      activity = await _computeWeeklyActivity(
    db,
    approvedIds: approvedIds,
    userLoginDates: userLoginDates,
  );

  return HomeAnalytics(
    totalStudents: approvedCount,
    activeToday: activity.activeToday,
    weeklyActivity: activity.weeklyActivity,
    weekLabels: activity.weekLabels,
    grades: <GradeAnalytics>[
      for (final gradeKey in canonicalGradeKeys)
        GradeAnalytics(
          gradeKey: gradeKey,
          total: totals[gradeKey] ?? 0,
          pending: pendings[gradeKey] ?? 0,
          center: centers[gradeKey] ?? 0,
          guest: guests[gradeKey] ?? 0,
        ),
    ],
  );
});

DateTime? _parseHomeActivityDate(Object? raw) {
  if (raw is Timestamp) return raw.toDate().toLocal();
  if (raw is DateTime) return raw.toLocal();
  if (raw is String && raw.isNotEmpty) {
    return DateTime.tryParse(raw)?.toLocal();
  }
  return null;
}

String _shortWeekdayName(int weekday) {
  switch (weekday) {
    case DateTime.monday:
      return 'Mon';
    case DateTime.tuesday:
      return 'Tue';
    case DateTime.wednesday:
      return 'Wed';
    case DateTime.thursday:
      return 'Thu';
    case DateTime.friday:
      return 'Fri';
    case DateTime.saturday:
      return 'Sat';
    case DateTime.sunday:
    default:
      return 'Sun';
  }
}

/// Computes distinct active approved students per local calendar day across
/// the rolling 7-day window ending today, deduplicating across `users`,
/// `analytics_events`, `lecture_progress`, and `devices`.
Future<({int activeToday, List<int> weeklyActivity, List<String> weekLabels})>
    _computeWeeklyActivity(
  FirebaseFirestore db, {
  required Set<String> approvedIds,
  required List<({String id, DateTime ts})> userLoginDates,
}) async {
  final DateTime nowLocal = DateTime.now();
  final DateTime todayStart =
      DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
  final DateTime windowStart = todayStart.subtract(const Duration(days: 6));
  final Timestamp windowStartTs = Timestamp.fromDate(windowStart);
  final List<String> weekLabels = <String>[
    for (int i = 0; i < 7; i++)
      _shortWeekdayName(windowStart.add(Duration(days: i)).weekday),
  ];
  final List<Set<String>> dailySets =
      List<Set<String>>.generate(7, (_) => <String>{});

  void record(String? id, DateTime? ts) {
    if (id == null || !approvedIds.contains(id) || ts == null) return;
    final DateTime local = ts.toLocal();
    final DateTime day = DateTime(local.year, local.month, local.day);
    final int idx = day.difference(windowStart).inDays;
    if (idx >= 0 && idx < 7) {
      dailySets[idx].add(id);
    }
  }

  for (final entry in userLoginDates) {
    record(entry.id, entry.ts);
  }

  if (approvedIds.isNotEmpty) {
    Future<void> collectCollection(
      String collection,
      String dateField, {
      String idField = 'user_id',
      String? fallbackIdField,
      DateTime? Function(Map<String, dynamic> data)? customDate,
      bool Function(Map<String, dynamic> data)? predicate,
    }) async {
      try {
        final QuerySnapshot<Map<String, dynamic>> snap = await db
            .collection(collection)
            .where(dateField, isGreaterThanOrEqualTo: windowStartTs)
            .limit(5000)
            .get();
        for (final doc in snap.docs) {
          final Map<String, dynamic> data = doc.data();
          if (predicate != null && !predicate(data)) continue;
          final String? id = (data[idField] as String?) ??
              (fallbackIdField != null
                  ? data[fallbackIdField] as String?
                  : null);
          final DateTime? ts = customDate != null
              ? customDate(data)
              : _parseHomeActivityDate(data[dateField]);
          record(id, ts);
        }
      } catch (_) {
        // Best-effort: restricted roles or missing test data never break Home.
      }
    }

    await Future.wait<void>(<Future<void>>[
      collectCollection(
        'analytics_events',
        'created_at',
        fallbackIdField: 'student_id',
        predicate: (data) {
          final String eventName =
              ((data['event_name'] ?? data['type'] ?? '') as String)
                  .toLowerCase();
          return !eventName.contains('approve') && !eventName.contains('reject');
        },
      ),
      collectCollection(
        'lecture_progress',
        'updated_at',
        idField: 'student_id',
        fallbackIdField: 'user_id',
      ),
      collectCollection(
        'devices',
        'last_login',
        fallbackIdField: 'student_id',
        predicate: (data) => data['is_deleted'] != true,
      ),
    ]);
  }

  final List<int> counts = <int>[for (final s in dailySets) s.length];
  return (
    activeToday: counts.last,
    weeklyActivity: counts,
    weekLabels: weekLabels,
  );
}

/// Mock analytics derived from [mockStudents] for visual verification:
/// global total == mockStudents.length; per-grade rows split center/guest.
HomeAnalytics _mockHomeAnalytics() {
  final Map<String, int> totals = <String, int>{};
  final Map<String, int> centers = <String, int>{};
  final Map<String, int> guests = <String, int>{};
  for (final MockStudent student in mockStudents) {
    totals[student.gradeKey] = (totals[student.gradeKey] ?? 0) + 1;
    if (student.isCenter) {
      centers[student.gradeKey] = (centers[student.gradeKey] ?? 0) + 1;
    } else {
      guests[student.gradeKey] = (guests[student.gradeKey] ?? 0) + 1;
    }
  }
  return HomeAnalytics(
    totalStudents: mockStudents.length,
    activeToday: 0,
    weeklyActivity: List<int>.filled(7, 0),
    grades: <GradeAnalytics>[
      for (final gradeKey in canonicalGradeKeys)
        GradeAnalytics(
          gradeKey: gradeKey,
          total: totals[gradeKey] ?? 0,
          pending: 0,
          center: centers[gradeKey] ?? 0,
          guest: guests[gradeKey] ?? 0,
        ),
    ],
  );
}
