import 'package:flutter_test/flutter_test.dart';

import 'package:dr_tarek_platform/features/subject_navigation/data/datasources/subject_navigation_remote_data_source.dart';

void main() {
  group('isLectureVisibleToStudent', () {
    test('returns true for published visible or legacy lectures', () {
      expect(
        isLectureVisibleToStudent(<String, dynamic>{
          'status': 'published',
          'is_deleted': false,
          'is_visible': true,
        }),
        isTrue,
      );
      expect(
        isLectureVisibleToStudent(<String, dynamic>{
          'status': 'published',
          'is_deleted': false,
        }),
        isTrue,
      );
    });

    test('returns false when is_visible is false or lecture is archived', () {
      expect(
        isLectureVisibleToStudent(<String, dynamic>{
          'status': 'published',
          'is_deleted': false,
          'is_visible': false,
        }),
        isFalse,
      );
      expect(
        isLectureVisibleToStudent(<String, dynamic>{
          'status': 'published',
          'is_archived': true,
          'is_visible': true,
        }),
        isFalse,
      );
    });
  });
}
