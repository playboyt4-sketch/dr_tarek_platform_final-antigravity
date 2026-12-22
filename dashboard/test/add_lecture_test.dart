import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drtarek_dashboard/features/applications/presentation/providers/application_decision_provider.dart'
    show DecisionFailure;
import 'package:drtarek_dashboard/features/students/domain/entities/lecture_access.dart';
import 'package:drtarek_dashboard/features/students/domain/repositories/lecture_access_repository.dart';
import 'package:drtarek_dashboard/features/students/presentation/providers/grade_students_provider.dart';
import 'package:drtarek_dashboard/features/students/presentation/providers/lecture_access_providers.dart';
import 'package:drtarek_dashboard/features/students/presentation/providers/subject_details_provider.dart';
import 'package:drtarek_dashboard/features/students/presentation/screens/subject_details_screen.dart';
import 'package:drtarek_dashboard/features/students/presentation/widgets/add_lecture_overlay.dart';

/// Fake for [SubjectDetailsController]: records creation payloads and
/// replays success/failure without Firestore. The whole suite runs with
/// no Firebase app initialized, so any direct Firestore/Firebase call
/// from presentation would throw — passing proves test 17.
class FakeLectureController implements SubjectDetailsController {
  int nextOrderResult = 4;
  final List<Map<String, Object?>> created = <Map<String, Object?>>[];
  bool failCreate = false;

  @override
  Future<void> deleteLecture(String lectureId) async {}

  @override
  Future<void> deleteSubject(String subjectId) async {}

  @override
  Future<void> setLectureVisible(
    SubjectLecture lecture,
    bool visible, {
    String? actorId,
  }) async {}

  @override
  Future<String> createLectureFull({
    required String subjectId,
    required SubjectContentTab tab,
    required String title,
    required int displayOrder,
    DateTime? publishDateTime,
    required bool publishNow,
    required bool guestEnabled,
    int? previewMinutes,
    required List<NewLectureResource> resources,
    required Map<String, bool> accessByStudent,
    String? actorId,
    void Function(double progress, int sentBytes, int totalBytes)? onUploadProgress,
  }) async {
    if (failCreate) throw DecisionFailure('Rules deny lecture writes.');
    created.add(<String, Object?>{
      'subjectId': subjectId,
      'tab': tab,
      'title': title,
      'displayOrder': displayOrder,
      'publishDateTime': publishDateTime,
      'publishNow': publishNow,
      'guestEnabled': guestEnabled,
      'previewMinutes': previewMinutes,
      'resourceCount': resources.length,
      'resources': resources,
      'accessByStudent': accessByStudent,
    });
    return 'lec-new';
  }

  @override
  Future<int> nextLectureOrder({
    required String subjectId,
    required SubjectContentTab tab,
  }) async =>
      nextOrderResult;

  @override
  Future<void> renameSubject(String subjectId, String title) async {}

  @override
  Future<void> setSubjectVisible(String subjectId, bool visible) async {}

  @override
  Future<String> uploadLectureFile({
    required Uint8List bytes,
    required String fileName,
    required String contentType,
    required String lectureId,
    required String resourceId,
    void Function(double progress, int sentBytes, int totalBytes)? onProgress,
  }) async =>
      'lecture_resources/$lectureId/$resourceId/$fileName';

  @override
  Future<void> updateSubject(
    String subjectId, {
    String? title,
    String? gradeKey,
    String? coverUrl,
  }) async {}

  @override
  Future<LectureEditData> getLectureForEdit(String lectureId) async =>
      LectureEditData(
        lectureId: lectureId,
        title: 'Existing',
        displayOrder: 0,
        status: 'draft',
        guestEnabled: false,
        resources: const <LectureEditResource>[],
        accessOverrides: const <String, bool>{},
      );

  @override
  Future<void> updateLectureFull({
    required String lectureId,
    required String title,
    required int displayOrder,
    required bool publishNow,
    DateTime? publishDateTime,
    bool preserveStatus = false,
    bool clearPublishDate = false,
    required bool guestEnabled,
    int? previewMinutes,
    required List<NewLectureResource> newResources,
    required List<String> deleteResourceIds,
    List<UpdatedLectureResource> updatedResources =
        const <UpdatedLectureResource>[],
    required Map<String, bool> accessByStudent,
    String? actorId,
    void Function(double progress, int sentBytes, int totalBytes)? onUploadProgress,
  }) async {}
}

const GradeStudentsData _roster = GradeStudentsData(
  gradeKey: 'grade_one',
  students: <GradeStudent>[
    GradeStudent(
      id: 's-ahmed',
      name: 'Ahmed',
      isCenter: true,
      isActive: true,
      lastSignIn: '',
    ),
    GradeStudent(
      id: 's-mohamed',
      name: 'Mohamed',
      isCenter: true,
      isActive: true,
      lastSignIn: '',
    ),
  ],
  pendingCount: 0,
  breakdown: <PlanBreakdownRow>[],
  isFallback: false,
);

const List<LectureAccessStudent> _lectureAccessRoster =
    <LectureAccessStudent>[
  LectureAccessStudent(id: 's-ahmed', name: 'Ahmed', plan: 'FREE'),
  LectureAccessStudent(id: 's-mohamed', name: 'Mohamed', plan: 'PRO'),
];

class FakeLectureAccessRepository implements LectureAccessRepository {
  String? savedLectureId;
  Map<String, bool>? savedAccess;
  List<LectureAccessGrant> grants = const <LectureAccessGrant>[];

  @override
  Future<List<LectureAccessStudent>> getSubjectRoster(String subjectId) async =>
      _lectureAccessRoster;

  @override
  Future<List<LectureAccessGrant>> getLectureGrants(String lectureId) async =>
      grants.where((LectureAccessGrant grant) =>
          grant.lectureId == lectureId).toList();

  @override
  Future<void> saveLectureGrants({
    required String lectureId,
    required Map<String, bool> allowedByStudent,
    required String actorId,
  }) async {
    savedLectureId = lectureId;
    savedAccess = Map<String, bool>.from(allowedByStudent);
  }
}

Future<void> _pumpForm(
  WidgetTester tester,
  FakeLectureController fake, {
  String? lectureId,
  FakeLectureAccessRepository? accessRepository,
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        subjectDetailsControllerProvider.overrideWithValue(fake),
        gradeStudentsProvider('grade_one')
            .overrideWith((ref) => Future.value(_roster)),
        subjectLectureRosterProvider('sub-1')
            .overrideWith((ref) => Future.value(_lectureAccessRoster)),
        if (accessRepository != null)
          lectureAccessRepositoryProvider.overrideWithValue(accessRepository),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => ElevatedButton(
              onPressed: () => AddLectureOverlay.show(
                context,
                subjectId: 'sub-1',
                gradeKey: 'grade_one',
                tab: SubjectContentTab.lectures,
                initialOrder: 4,
                gradeColor: const Color(0xFFF59E0B),
                lectureId: lectureId,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

/// Scrolls the form's scrollable so below-fold controls (Save actions,
/// guest row, access panel) receive pointer events in tests.
Future<void> _scrollFormDown(WidgetTester tester) async {
  final Finder scrollables = find.byType(SingleChildScrollView);
  expect(scrollables, findsWidgets);
  final Finder scrollable = find
      .descendant(
        of: scrollables.first,
        matching: find.byType(Scrollable),
      )
      .first;
  final ScrollableState state = tester.state<ScrollableState>(scrollable);
  state.position.jumpTo(state.position.maxScrollExtent);
  await tester.pumpAndSettle();
}

Future<void> _fillName(WidgetTester tester, String name) async {
  final Finder fields = find.byType(TextField);
  await tester.ensureVisible(fields.at(0));
  await tester.pumpAndSettle();
  await tester.enterText(fields.at(0), name);
  await tester.pumpAndSettle();
}

Future<void> _fillOrder(WidgetTester tester, String order) async {
  final Finder fields = find.byType(TextField);
  await tester.ensureVisible(fields.at(1));
  await tester.pumpAndSettle();
  await tester.enterText(fields.at(1), order);
  await tester.pumpAndSettle();
}

/// Stages one video resource through the real "+ Add Resource" flow.
/// The video dialog saves with its defaults (empty name -> 'Video').
Future<void> _stageVideoResource(WidgetTester tester) async {
  await tester.ensureVisible(find.text('+ Add Resource'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('+ Add Resource'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Video'));
  await tester.pumpAndSettle();
  final Finder videoIdField = find.byType(TextField).last;
  await tester.enterText(
    videoIdField,
    '11111111-1111-4111-8111-111111111111',
  );
  // Two 'Save' texts exist while the video dialog is open (form + dialog);
  // the dialog lives in the overlay route above, so its Save comes last.
  await tester.tap(find.text('Save').last);
  await tester.pumpAndSettle();
}

void main() {
  group('AddLectureOverlay form', () {
    testWidgets('2. empty name is rejected', (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      final Finder saveButton = find.text('Save').last;
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      expect(find.text('Enter the lecture name.'), findsOneWidget);
      expect(fake.created, isEmpty);
    });

    testWidgets('3. display order starts prefilled with a 00 hint',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      final TextField orderField =
          tester.widget<TextField>(find.byType(TextField).at(1));
      // Locked context (subject known): prefilled from initialOrder.
      expect(orderField.controller?.text, '04');
      expect(orderField.decoration?.hintText, '00');
      await _fillName(tester, 'Algebra');
      // Numbering starts at 00: -1 is rejected...
      await tester.enterText(find.byType(TextField).at(1), '-1');
      await _scrollFormDown(tester);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid display order.'), findsOneWidget);
      expect(fake.created, isEmpty);
      // ...while 0 is accepted.
      await tester.enterText(find.byType(TextField).at(1), '0');
      await _scrollFormDown(tester);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(fake.created.single['displayOrder'], 0);
    });

    testWidgets('4/5. date picker opens on current month/year, selects a day, and Save returns it',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      final DateTime now = DateTime.now();
      const List<String> formattedMonths = <String>[
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sept', 'Oct', 'Nov', 'Dec',
      ];
      await _pumpForm(tester, fake);
      await tester.tap(find.text('Select Date'));
      await tester.pumpAndSettle();
      // Calendar popup is open (month grid with a day cell).
      expect(find.text('15'), findsWidgets);
      // Day tap only selects (highlight); the picker stays open.
      await tester.tap(find.text('15').first);
      await tester.pumpAndSettle();
      expect(find.text('Select Date'), findsOneWidget);
      // Save passes the date back; the field shows today's month/year + day 15.
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      expect(find.text('Select Date'), findsNothing);
      expect(
        find.text('${formattedMonths[now.month - 1]} 15, ${now.year}'),
        findsOneWidget,
      );
    });

    testWidgets('date cancel preserves the previous value',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      await tester.tap(find.text('Select Date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Select Date'), findsOneWidget);
    });

    testWidgets('calendar header navigates months and years',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      final DateTime now = DateTime.now();
      const List<String> shortMonths = <String>[
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
      ];
      final String curMonthLabel = shortMonths[now.month - 1];
      final String nextMonthLabel = shortMonths[now.month % 12];
      final int nextMonthYear = now.month == 12 ? now.year + 1 : now.year;
      final String prevMonthLabel = shortMonths[(now.month - 2 + 12) % 12];
      final int prevMonthYear = now.month == 1 ? now.year - 1 : now.year;
      final String targetYear = '${now.year + 2}';

      await _pumpForm(tester, fake);
      await tester.tap(find.text('Select Date'));
      await tester.pumpAndSettle();
      // Interactive header starts on the live current month + year.
      expect(find.byIcon(Icons.chevron_left), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
      expect(find.text(curMonthLabel), findsOneWidget);
      expect(find.text('${now.year}'), findsOneWidget);
      // Next month wraps cleanly across year boundary.
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();
      expect(find.text(nextMonthLabel), findsOneWidget);
      expect(find.text('$nextMonthYear'), findsOneWidget);
      // Back twice -> previous month relative to today.
      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pumpAndSettle();
      expect(find.text(prevMonthLabel), findsOneWidget);
      expect(find.text('$prevMonthYear'), findsOneWidget);
      // Month dropdown jumps straight to Feb (never collides with Jan).
      await tester.tap(find.text(prevMonthLabel));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Feb'));
      await tester.pumpAndSettle();
      expect(find.text('Feb'), findsOneWidget);
      // Year dropdown jumps straight to targetYear, then back to Jan of prev year.
      await tester.tap(find.text('$prevMonthYear'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(targetYear));
      await tester.pumpAndSettle();
      expect(find.text(targetYear), findsOneWidget);
      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pumpAndSettle();
      expect(find.text('Jan'), findsOneWidget);
      // Save returns the navigated date.
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      expect(find.text('Select Date'), findsNothing);
    });

    testWidgets('6/7. time picker opens on live current time and Set returns it',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      await tester.tap(find.text('Select Time'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('hourWheel')), findsOneWidget);
      expect(find.byKey(const Key('minuteWheel')), findsOneWidget);
      expect(find.byKey(const Key('periodWheel')), findsOneWidget);
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      expect(find.text('Select Time'), findsNothing);
      expect(
        find.textContaining(RegExp(r'^\d{2}:\d{2} (AM|PM)$')),
        findsOneWidget,
      );
    });

    testWidgets('time cancel preserves the previous value',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      await tester.tap(find.text('Select Time'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Select Time'), findsOneWidget);
    });

    testWidgets('8. date and time stay independent',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      await tester.tap(find.text('Select Date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select Time'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      final Finder timeFinder = find.textContaining(
        RegExp(r'^\d{2}:\d{2} (AM|PM)$'),
      );
      expect(timeFinder, findsOneWidget);
      final String pickedTimeText =
          tester.widget<Text>(timeFinder).data!;
      // Reopen date, pick another day: time text must not change.
      await tester.tap(find.textContaining('15'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('20').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      expect(find.text(pickedTimeText), findsOneWidget);
      // Reopen time shows the current selection (Set keeps it).
      await tester.tap(find.text(pickedTimeText));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      expect(find.text(pickedTimeText), findsOneWidget);
    });

    testWidgets('9/11. bottom Save publishes immediately when no date is picked; Publish Now also publishes',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      await _fillName(tester, 'Algebra');
      await _fillOrder(tester, '1');
      await _stageVideoResource(tester);
      final Finder saveButton = find.text('Save').last;
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      expect(fake.created.single['publishNow'], isTrue);
      expect(fake.created.single['guestEnabled'], isFalse);
      expect(find.text('Add New Lecture'), findsNothing);
    });

    testWidgets('10/11. Save Draft stays unpublished without a date',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      await _fillName(tester, 'Algebra');
      await _fillOrder(tester, '1');
      final Finder draftButton = find.text('Save Draft');
      await tester.ensureVisible(draftButton);
      await tester.pumpAndSettle();
      await tester.tap(draftButton);
      await tester.pumpAndSettle();
      final Map<String, Object?> payload = fake.created.single;
      expect(payload['publishNow'], isFalse);
      expect(payload['publishDateTime'], isNull);
    });

    testWidgets('11. Save honors a scheduled date without publishing',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      await _fillName(tester, 'Algebra');
      await _fillOrder(tester, '1');
      await _stageVideoResource(tester);
      await tester.tap(find.text('Select Date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select Time'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      final Finder saveButton = find.text('Save').last;
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      final Map<String, Object?> payload = fake.created.single;
      expect(payload['publishNow'], isFalse);
      final DateTime? scheduled =
          payload['publishDateTime'] as DateTime?;
      final DateTime now = DateTime.now();
      expect(scheduled, isNotNull);
      expect(scheduled!.year, now.year);
      expect(scheduled.month, now.month);
      expect(scheduled.day, 15);
    });

    testWidgets('picking only Select Time schedules for today at that time',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      await _fillName(tester, 'Physics Today');
      await _fillOrder(tester, '2');
      await _stageVideoResource(tester);
      await tester.tap(find.text('Select Time'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      final Finder saveButton = find.text('Save').last;
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      final Map<String, Object?> payload = fake.created.single;
      expect(payload['publishNow'], isFalse);
      final DateTime? scheduled = payload['publishDateTime'] as DateTime?;
      final DateTime now = DateTime.now();
      expect(scheduled, isNotNull);
      expect(scheduled!.year, now.year);
      expect(scheduled.month, now.month);
      expect(scheduled.day, now.day);
    });

    testWidgets('12. guest toggle defaults OFF and enables Available Minutes when turned ON',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      final Finder minutesFinder = find.byType(TextField).at(2);
      expect(tester.widget<TextField>(minutesFinder).enabled, isFalse);
      final Finder guestToggle = find.byType(CupertinoSwitch);
      await tester.ensureVisible(guestToggle);
      await tester.pumpAndSettle();
      await tester.tap(guestToggle);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(minutesFinder).enabled, isTrue);
      await tester.tap(guestToggle);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(minutesFinder).enabled, isFalse);
    });

    testWidgets('13. minutes reject zero/negative values',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      await _fillName(tester, 'Algebra');
      final Finder guestToggle = find.byType(CupertinoSwitch);
      await tester.ensureVisible(guestToggle);
      await tester.pumpAndSettle();
      await tester.tap(guestToggle);
      await tester.pumpAndSettle();
      final Finder minutesField = find.byType(TextField).at(2);
      await tester.ensureVisible(minutesField);
      await tester.pumpAndSettle();
      await tester.enterText(minutesField, '0');
      final Finder saveButton = find.text('Save').last;
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      expect(
          find.text('Available minutes must be greater than zero.'),
          findsOneWidget);
      expect(fake.created, isEmpty);
    });

    testWidgets('14. minutes map to the guest preview representation',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      await _fillName(tester, 'Algebra');
      final Finder guestToggle = find.byType(CupertinoSwitch);
      await tester.ensureVisible(guestToggle);
      await tester.pumpAndSettle();
      await tester.tap(guestToggle);
      await tester.pumpAndSettle();
      final Finder minutesField = find.byType(TextField).at(2);
      await tester.ensureVisible(minutesField);
      await tester.pumpAndSettle();
      await tester.enterText(minutesField, '7');
      final Finder saveButton = find.text('Save').last;
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      final Map<String, Object?> payload = fake.created.single;
      expect(payload['guestEnabled'], isTrue);
      expect(payload['previewMinutes'], 7);
    });

    testWidgets('15. Add Resource opens the four-type flow, no Quiz',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      final Finder addResource = find.text('+ Add Resource');
      await tester.ensureVisible(addResource);
      await tester.pumpAndSettle();
      await tester.tap(addResource);
      await tester.pumpAndSettle();
      expect(find.text('Add New Resource'), findsOneWidget);
      expect(find.text('Video'), findsOneWidget);
      expect(find.text('PDF'), findsOneWidget);
      expect(find.text('Attachment'), findsOneWidget);
      expect(find.text('External Link'), findsOneWidget);
      expect(find.text('Timeline Quiz'), findsNothing);
      // Video flow stages a Bunny-ID-only resource row. The dialog
      // contributes the last three TextFields (the form's own fields
      // sit beneath it in the tree).
      await tester.tap(find.text('Video'));
      await tester.pumpAndSettle();
      expect(find.text('Add New Video'), findsOneWidget);
      final int fieldCount =
          find.byType(TextField).evaluate().length;
      final Finder fields =
          find.byType(TextField);
      final TextField videoDetailsField =
          tester.widget<TextField>(fields.at(fieldCount - 3));
      expect(videoDetailsField.minLines, 4);
      expect(videoDetailsField.maxLines, 8);
      expect(videoDetailsField.keyboardType, TextInputType.multiline);
      expect(videoDetailsField.textInputAction, TextInputAction.newline);
      expect(videoDetailsField.scrollPhysics, isA<BouncingScrollPhysics>());
      await tester.enterText(
          fields.at(fieldCount - 3), 'Part 01\nLine 2\nLine 3\nLine 4');
      await tester.enterText(
        fields.at(fieldCount - 1),
        '22222222-2222-4222-8222-222222222222',
      );
      final Finder resourceSave =
          find.byKey(const Key('resourceDialogSave'));
      await tester.ensureVisible(resourceSave);
      await tester.pumpAndSettle();
      await tester.tap(resourceSave);
      await tester.pumpAndSettle();
      expect(find.textContaining('Part 01'), findsOneWidget);
    });

    testWidgets('16. Configure Access toggles persist per student',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      await _pumpForm(tester, fake);
      await _fillName(tester, 'Algebra');
      final Finder configureAccess = find.text('Configure Access');
      await tester.ensureVisible(configureAccess);
      await tester.pumpAndSettle();
      await tester.tap(configureAccess);
      await tester.pumpAndSettle();
      expect(find.text('Ahmed'), findsOneWidget);
      expect(find.text('Mohamed'), findsOneWidget);
      // Deny Mohamed, save, and inspect the staged access map.
      await tester.tap(
        find.byKey(const Key('lectureAccessToggle-s-mohamed')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      final Finder formSave = find.text('Save').last;
      await tester.ensureVisible(formSave);
      await tester.pumpAndSettle();
      await tester.tap(formSave);
      await tester.pumpAndSettle();
      final Map<String, bool> access = fake
          .created.single['accessByStudent'] as Map<String, bool>;
      expect(access['s-ahmed'], isTrue);
      expect(access['s-mohamed'], isFalse);
    });

    testWidgets('Configure Access edits persist to the existing lecture',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController();
      final FakeLectureAccessRepository accessRepository =
          FakeLectureAccessRepository();
      accessRepository.grants = const <LectureAccessGrant>[
        LectureAccessGrant(
          lectureId: 'lec-existing',
          studentId: 's-mohamed',
          allowed: false,
        ),
      ];
      await _pumpForm(
        tester,
        fake,
        lectureId: 'lec-existing',
        accessRepository: accessRepository,
      );
      final Finder configureAccess = find.text('Configure Access');
      await tester.ensureVisible(configureAccess);
      await tester.pumpAndSettle();
      await tester.tap(configureAccess);
      await tester.pumpAndSettle();
      expect(find.text('Ahmed'), findsOneWidget);
      expect(find.text('Mohamed'), findsOneWidget);

      final Finder saveButton = find.text('Save').last;
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      expect(accessRepository.savedLectureId, 'lec-existing');
      expect(accessRepository.savedAccess?['s-ahmed'], isTrue);
      expect(accessRepository.savedAccess?['s-mohamed'], isFalse);
      expect(find.text('Configure Access'), findsOneWidget);
    });

    testWidgets('save failure keeps the form open with an error',
        (WidgetTester tester) async {
      final FakeLectureController fake = FakeLectureController()
        ..failCreate = true;
      await _pumpForm(tester, fake);
      await _fillName(tester, 'Algebra');
      await _fillOrder(tester, '1');
      await _scrollFormDown(tester);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Rules deny lecture writes.'), findsOneWidget);
      expect(find.text('Quick Upload'), findsOneWidget);
    });
  });

  group('SubjectDetailsScreen Add Lecture entry', () {
    testWidgets('1. Add Lecture opens the form from Subject Details',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final FakeLectureController fake = FakeLectureController();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            subjectDetailsControllerProvider.overrideWithValue(fake),
            subjectDetailsProvider('sub-1').overrideWith(
              (ref) => Stream.value(
                const SubjectDetails(
                    id: 'sub-1',
                    title: 'Math',
                    isVisible: true),
              ),
            ),
            for (final SubjectContentTab tab in SubjectContentTab.values)
              tabLecturesProvider((subjectId: 'sub-1', tab: tab))
                  .overrideWith((ref) =>
                      Stream.value(const <SubjectLecture>[])),
            gradeStudentsProvider('grade_one')
                .overrideWith((ref) => Future.value(_roster)),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SubjectDetailsScreen(
                gradeKey: 'grade_one',
                subjectId: 'sub-1',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Lecture'));
      await tester.pumpAndSettle();
      expect(find.text('Quick Upload'), findsOneWidget);
      expect(find.text('Access for free Guest'), findsOneWidget);
      expect(find.text('Configure Access'), findsOneWidget);
    });
  });
}

