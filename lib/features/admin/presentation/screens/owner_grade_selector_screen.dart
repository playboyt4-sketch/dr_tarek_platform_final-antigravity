import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../authentication/domain/entities/auth_user.dart';
import '../../../authentication/presentation/providers/session_provider.dart';
import '../../../student_home/presentation/screens/student_home_screen.dart';
import 'admin_home_screen.dart';

/// Holds the currently selected preview grade (`grade_one` .. `grade_four`)
/// when the platform Owner (`doctor`) enters student preview mode.
class OwnerPreviewGradeNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? gradeKey) {
    state = gradeKey;
  }
}

final ownerPreviewGradeProvider =
    NotifierProvider<OwnerPreviewGradeNotifier, String?>(
  OwnerPreviewGradeNotifier.new,
);

/// Entry screen for the platform Owner (`doctor`) on mobile:
/// Lets the owner pick any of the 4 academic grades and preview all its
/// subjects, lectures, videos, PDFs, and Offline Mode with full Pro access
/// and screen-recording protection disabled (for demos & marketing videos).
class OwnerGradeSelectorScreen extends ConsumerWidget {
  final AuthUser user;

  const OwnerGradeSelectorScreen({required this.user, super.key});

  static const _grades = <({
    String key,
    String arabicTitle,
    String englishTitle,
    Color color,
  })>[
    (
      key: 'grade_one',
      arabicTitle: 'الفرقة الأولى',
      englishTitle: 'Grade One',
      color: AppColors.grade1Canvas,
    ),
    (
      key: 'grade_two',
      arabicTitle: 'الفرقة الثانية',
      englishTitle: 'Grade Two',
      color: AppColors.grade2Canvas,
    ),
    (
      key: 'grade_three',
      arabicTitle: 'الفرقة الثالثة',
      englishTitle: 'Grade Three',
      color: AppColors.grade3Canvas,
    ),
    (
      key: 'grade_four',
      arabicTitle: 'الفرقة الرابعة',
      englishTitle: 'Grade Four',
      color: AppColors.grade4Canvas,
    ),
  ];

  void _openGradePreview(
    BuildContext context,
    WidgetRef ref,
    String gradeKey,
  ) {
    ref.read(ownerPreviewGradeProvider.notifier).select(gradeKey);
    final previewUser = AuthUser(
      id: user.id,
      fullName: user.fullName,
      profilePhoto: user.profilePhoto,
      phoneNumber: user.phoneNumber,
      role: user.role,
      studentType: 'center_student',
      grade: gradeKey,
      approvalStatus: 'approved',
      accountStatus: 'active',
      currentDeviceId: user.currentDeviceId,
      phoneVerified: true,
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Stack(
          children: [
            StudentHomeScreen(user: previewUser),
            Positioned(
              left: 14,
              bottom: MediaQuery.paddingOf(context).bottom + 14,
              child: SafeArea(
                top: false,
                child: Material(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () => Navigator.of(context).pop(),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.swap_horiz_rounded,
                            color: Colors.white,
                            size: 18,
                          ),
                          SizedBox(width: 6),
                          Text(
                            'تغيير الفرقة',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFFFFCF7),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'أهلاً ${user.fullName}',
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF111827),
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'اختر الفرقة لمعاينة جميع المواد بباقة PRO',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: Color(0xFF6B7280),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'تسجيل الخروج',
                      icon: const Icon(
                        Icons.logout_rounded,
                        color: Color(0xFF374151),
                      ),
                      onPressed: () =>
                          ref.read(sessionProvider.notifier).logout(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.verified_user_rounded,
                        color: Color(0xFF059669),
                        size: 20,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'وضع المالك مفعّل: تصوير وتسجيل الشاشة مسموح + جميع المواد مفتوحة PRO.',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF065F46),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Expanded(
                  child: ListView.separated(
                    itemCount: _grades.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 14),
                    itemBuilder: (context, index) {
                      final grade = _grades[index];
                      return Material(
                        color: grade.color,
                        borderRadius: BorderRadius.circular(20),
                        elevation: 2,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () =>
                              _openGradePreview(context, ref, grade.key),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 22,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 46,
                                  height: 46,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.22),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.school_rounded,
                                    color: Colors.white,
                                    size: 24,
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        grade.arabicTitle,
                                        style: const TextStyle(
                                          fontSize: 19,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${grade.englishTitle} • PRO Access',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white
                                              .withValues(alpha: 0.9),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(
                                  Icons.arrow_forward_ios_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
                if (user.role.trim().toLowerCase() == 'doctor')
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.admin_panel_settings_outlined),
                    label: const Text(
                      'فتح لوحة الإدارة (Admin Dashboard)',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => AdminHomeScreen(user: user),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
