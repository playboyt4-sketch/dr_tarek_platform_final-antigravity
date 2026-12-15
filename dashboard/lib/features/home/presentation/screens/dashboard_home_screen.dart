import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../applications/domain/grade.dart';
import '../../../students/presentation/providers/subject_details_provider.dart';
import '../../../students/presentation/widgets/add_lecture_overlay.dart';
import '../providers/home_stats_provider.dart';
import '../widgets/quick_announcement_dialog.dart';

/// Weekday labels (`dashboard - home`, 1280 x 800) for the activity chart.
/// Only the labels are kept: all chart values come from live analytics.
abstract final class HomeFigmaData {
  static const List<String> weekDays = <String>[
    'Sat', 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri',
  ];
}

/// Accent color per canonical grade key (matches the pie sectors).
Color accentForGrade(String gradeKey) {
  return switch (gradeKey) {
    'grade_one' => AppColors.gradeOne,
    'grade_two' => AppColors.gradeTwo,
    'grade_three' => AppColors.gradeThree,
    'grade_four' => AppColors.gradeFour,
    _ => AppColors.headingInk,
  };
}

class GradeBreakdown {
  final String gradeKey;
  final String title;
  final int total;
  final int pending;
  final int center;
  final String centerShare;
  final int guest;
  final String guestShare;
  final Color accent;

  const GradeBreakdown({
    required this.gradeKey,
    required this.title,
    required this.total,
    required this.pending,
    required this.center,
    required this.centerShare,
    required this.guest,
    required this.guestShare,
    required this.accent,
  });

  factory GradeBreakdown.fromAnalytics(GradeAnalytics analytics) {
    return GradeBreakdown(
      gradeKey: analytics.gradeKey,
      title: gradeAnalyticsTitle(analytics.gradeKey),
      total: analytics.total,
      pending: analytics.pending,
      center: analytics.center,
      centerShare: analytics.centerShareLabel,
      guest: analytics.guest,
      guestShare: analytics.guestShareLabel,
      accent: accentForGrade(analytics.gradeKey),
    );
  }
}

/// Dashboard home (`dashboard - home`, 1280 x 800, white, 80 px margins).
///
/// - header: brand 540 x 80 at X 370 / Y 24, Google Sans Flex 48
///   (400 + 100). The unified [DashboardShell] draws the single fixed
///   menu button at (80, 24, 80 x 80); this screen only reserves the
///   80 + 210 spacer so the brand never shifts a pixel;
/// - middle (Y 136): pie card 250 x 304 + four grade cards 395 x 140
///   in a 2 x 2 grid, driven by [homeAnalyticsProvider] (live data;
///   loading shows a skeleton, errors show a retry state);
/// - bottom (Y 472): upload 250 x 210 + announcement 250 x 210 +
///   activity 537 x 306. The two pills open functional quick-action
///   dialogs (upload lecture / broadcast announcement).
///
/// [onMenuPressed] is kept for API compatibility but ignored — the
/// shell's fixed top-layer button owns open/close. [onNavigate]
/// receives the tapped card's canonical grade key
/// (`grade_one` … `grade_four`) for the shell's existing grade navigation.
class DashboardHomeScreen extends ConsumerWidget {
  final VoidCallback? onMenuPressed;
  final ValueChanged<String>? onNavigate;

  const DashboardHomeScreen({
    super.key,
    this.onMenuPressed,
    this.onNavigate,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        final DashboardBreakpoint breakpoint = breakpointForWidth(width);
        final double horizontalPadding = switch (breakpoint) {
          DashboardBreakpoint.mobile => 16,
          DashboardBreakpoint.tablet => 28,
          DashboardBreakpoint.desktop => 48,
        };
        final double verticalGap =
            breakpoint == DashboardBreakpoint.mobile ? 20 : 28;

        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            breakpoint == DashboardBreakpoint.mobile ? 12 : 20,
            horizontalPadding,
            32,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const ResponsiveScreenHeader(),
              SizedBox(height: verticalGap),
              _TopAnalytics(onNavigate: onNavigate),
              SizedBox(height: verticalGap),
              const _BottomSection(),
            ],
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------- top analytics

class _TopAnalytics extends ConsumerWidget {
  final ValueChanged<String>? onNavigate;

  const _TopAnalytics({this.onNavigate});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<HomeAnalytics> analyticsAsync =
        ref.watch(homeAnalyticsProvider);
    return analyticsAsync.when(
      // Fixed-size skeleton keeps the 1280 x 800 geometry stable.
      loading: () => const _TopAnalyticsSkeleton(),
      // Real error state with retry: synthetic analytics are never shown.
      error: (Object error, StackTrace stackTrace) => _TopAnalyticsError(
        onRetry: () => ref.invalidate(homeAnalyticsProvider),
      ),
      data: (HomeAnalytics analytics) => _TopAnalyticsContent(
        analytics: analytics,
        onNavigate: onNavigate,
      ),
    );
  }
}

/// Error state for the top analytics section: muted message + retry that
/// re-runs [homeAnalyticsProvider]. Same geometry rhythm as the content.
class _TopAnalyticsError extends StatelessWidget {
  final VoidCallback onRetry;

  const _TopAnalyticsError({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text(
              'Could not load analytics.',
              style: TextStyle(
                fontFamily: AppTypography.fontFamily,
                fontSize: 14,
                color: Color(0xFF6B7280),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: onRetry,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopAnalyticsSkeleton extends StatelessWidget {
  const _TopAnalyticsSkeleton();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        final Widget pieSkeleton = Container(
          height: width < AppBreakpoints.mobileMax ? 260 : 304,
          decoration: BoxDecoration(
            color: const Color(0xFFF3F4F6),
            borderRadius: BorderRadius.circular(28),
          ),
        );
        final bool twoCol = width >= 540;
        final Widget cardsGrid = twoCol
            ? Column(
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(child: _skeletonCard()),
                      const SizedBox(width: 16),
                      Expanded(child: _skeletonCard()),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: <Widget>[
                      Expanded(child: _skeletonCard()),
                      const SizedBox(width: 16),
                      Expanded(child: _skeletonCard()),
                    ],
                  ),
                ],
              )
            : Column(
                children: <Widget>[
                  for (int i = 0; i < 4; i++) ...<Widget>[
                    if (i > 0) const SizedBox(height: 12),
                    _skeletonCard(),
                  ],
                ],
              );

        if (width < 900) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              pieSkeleton,
              const SizedBox(height: 16),
              cardsGrid,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(width: 260, child: pieSkeleton),
            const SizedBox(width: 24),
            Expanded(child: cardsGrid),
          ],
        );
      },
    );
  }

  Widget _skeletonCard() => Container(
        height: 140,
        decoration: BoxDecoration(
          color: const Color(0xFFF3F4F6),
          borderRadius: BorderRadius.circular(28),
        ),
      );
}

class _TopAnalyticsContent extends StatelessWidget {
  final HomeAnalytics analytics;

  /// Canonical grade key (`grade_one` … `grade_four`) of the tapped card,
  /// or null when the cards are not interactive. Owned and interpreted by
  /// the shell's existing grade navigation; this section only forwards it.
  final ValueChanged<String>? onNavigate;

  const _TopAnalyticsContent({required this.analytics, this.onNavigate});

  @override
  Widget build(BuildContext context) {
    final List<GradeBreakdown> grades = <GradeBreakdown>[
      for (final grade in analytics.grades)
        GradeBreakdown.fromAnalytics(grade),
    ];
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        final bool isMobile = width < AppBreakpoints.mobileMax;
        final bool sideBySide = width >= 900;
        final bool twoColCards = width >= 540;

        final Widget pieCard = Container(
          height: isMobile ? 276 : 304,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: AppColors.inputStroke, width: 1),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              _PieChart(
                analytics: analytics,
                diameter: isMobile ? 176 : 200,
              ),
              const SizedBox(height: 8),
              _PieTotal(total: analytics.totalStudents),
            ],
          ),
        );

        Widget buildCard(GradeBreakdown grade) => _GradeCard(
              data: grade,
              compact: isMobile,
              onTap: onNavigate == null
                  ? null
                  : () => onNavigate!(grade.gradeKey),
            );

        final Widget gradeGrid;
        if (!twoColCards) {
          gradeGrid = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (int i = 0; i < grades.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(height: 12),
                buildCard(grades[i]),
              ],
            ],
          );
        } else {
          final double gap = isMobile ? 12 : 20;
          gradeGrid = Column(
            children: <Widget>[
              for (int row = 0; row < grades.length; row += 2) ...<Widget>[
                if (row > 0) SizedBox(height: gap),
                Row(
                  children: <Widget>[
                    Expanded(child: buildCard(grades[row])),
                    SizedBox(width: gap),
                    Expanded(
                      child: row + 1 < grades.length
                          ? buildCard(grades[row + 1])
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ],
            ],
          );
        }

        if (!sideBySide) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              pieCard,
              const SizedBox(height: 16),
              gradeGrid,
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(width: 260, child: pieCard),
            const SizedBox(width: 24),
            Expanded(child: gradeGrid),
          ],
        );
      },
    );
  }
}

class _PieChart extends StatelessWidget {
  final HomeAnalytics analytics;
  final double diameter;

  const _PieChart({required this.analytics, this.diameter = 200});

  int _countFor(String gradeKey) {
    for (final GradeAnalytics grade in analytics.grades) {
      if (grade.gradeKey == gradeKey) return grade.total;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final double size = diameter;

    // Real per-grade student counts (100% dynamic, no fixed shares).
    final int gradeOneCount = _countFor('grade_one');
    final int gradeTwoCount = _countFor('grade_two');
    final int gradeThreeCount = _countFor('grade_three');
    final int gradeFourCount = _countFor('grade_four');
    final int total =
        gradeOneCount + gradeTwoCount + gradeThreeCount + gradeFourCount;

    // a) No students → empty circle, no colored sectors, no % labels.
    if (total == 0) {
      return SizedBox(
        width: size,
        height: size,
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFFF9FAFB),
            border: Border.all(color: const Color(0xFFE5E7EB), width: 1.5),
          ),
        ),
      );
    }

    // b) Real students → one sector per grade that actually has students,
    // each keeping its own canonical color and real share.
    const List<Color> gradeColors = <Color>[
      Color(0xFFF59E0B), // grade_one (yellow)
      Color(0xFF1D4ED8), // grade_two (blue)
      Color(0xFF15803D), // grade_three (green)
      Color(0xFFDC2626), // grade_four (red)
    ];
    final List<int> counts = <int>[
      gradeOneCount,
      gradeTwoCount,
      gradeThreeCount,
      gradeFourCount,
    ];

    final List<double> fractions = <double>[];
    final List<Color> colors = <Color>[];
    final List<String> labels = <String>[];
    for (int i = 0; i < counts.length; i++) {
      final int gradeCount = counts[i];
      if (gradeCount <= 0) continue;
      final double sweepAngle = (gradeCount / total) * 2 * math.pi;
      final int percentage = (gradeCount / total * 100).round();
      fractions.add(sweepAngle / (2 * math.pi));
      colors.add(gradeColors[i]);
      labels.add('$percentage%');
    }

    double cumulative = -math.pi / 2;
    final List<_PieLabel> labelsPos = <_PieLabel>[];
    for (int i = 0; i < fractions.length; i++) {
      final double mid = cumulative + fractions[i] * math.pi;
      labelsPos.add(
        _PieLabel(
          alignment: Alignment(
            math.cos(mid) * 0.55,
            math.sin(mid) * 0.55,
          ),
          text: labels[i],
        ),
      );
      cumulative += fractions[i] * 2 * math.pi;
    }

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: <Widget>[
          CustomPaint(
            size: Size(size, size),
            painter: _PiePainter(fractions: fractions, colors: colors),
          ),
          for (final label in labelsPos)
            Align(
              alignment: label.alignment,
              child: Text(
                label.text,
                style: const TextStyle(
                  fontFamily: AppTypography.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PieLabel {
  final Alignment alignment;
  final String text;

  const _PieLabel({required this.alignment, required this.text});
}

class _PiePainter extends CustomPainter {
  final List<double> fractions;
  final List<Color> colors;

  const _PiePainter({required this.fractions, required this.colors});

  @override
  void paint(Canvas canvas, Size size) {
    // Empty state is handled by [_PieChart] (light circle widget), so
    // nothing is painted here when there are no sectors.
    if (fractions.isEmpty || colors.isEmpty) return;
    final Offset center = size.center(Offset.zero);
    final double radius = size.shortestSide / 2;
    double start = -math.pi / 2;
    for (int i = 0; i < fractions.length; i++) {
      final double sweep = fractions[i] * 2 * math.pi;
      if (sweep <= 0) continue;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        start,
        sweep,
        true,
        Paint()..color = colors[i % colors.length],
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _PiePainter oldDelegate) =>
      oldDelegate.fractions != fractions || oldDelegate.colors != colors;
}

class _PieTotal extends StatelessWidget {
  final int total;

  const _PieTotal({required this.total});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        // Frame 40.
        Text('Total Students', style: AppTypography.totalCaption()),
        Text('$total', style: AppTypography.totalValue()),
      ],
    );
  }
}

class _GradeCard extends StatelessWidget {
  final GradeBreakdown data;
  final bool compact;

  /// Tap destination for the whole card. Null keeps the card static.
  final VoidCallback? onTap;

  const _GradeCard({
    required this.data,
    this.compact = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final Widget card = Container(
      constraints: BoxConstraints(minHeight: compact ? 132 : 140),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: data.accent, width: 1.5),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 18 : 22,
        vertical: compact ? 14 : 16,
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Text(
                  data.title,
                  style: AppTypography.gradeTitle(
                    fontSize: compact ? 20 : 22,
                  ),
                ),
                const SizedBox(height: 8),
                Text('Total Students', style: AppTypography.gradeLabel()),
                Text(
                  '${data.total}',
                  style: AppTypography.gradeValue(
                    fontSize: compact ? 22 : 24,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Text(
                  'Pending ${data.pending}',
                  style: AppTypography.gradeLabel(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Text(
                  'Center ${data.center} (${data.centerShare})',
                  style: AppTypography.gradeValue(fontSize: 13),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Text(
                  'Guest ${data.guest} (${data.guestShare})',
                  style: AppTypography.gradeValue(fontSize: 13),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
    final VoidCallback? tap = onTap;
    if (tap == null) return card;
    return Semantics(
      button: true,
      label: data.title,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: tap,
          behavior: HitTestBehavior.opaque,
          child: card,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------- bottom

class _BottomSection extends ConsumerWidget {
  const _BottomSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        final DashboardBreakpoint breakpoint = breakpointForWidth(width);

        final Widget uploadCard = _QuickActionCard(
          icon: SvgPicture.asset(
            'assets/images/Upload.svg',
            width: 24,
            height: 24,
            semanticsLabel: 'Upload icon',
          ),
          title: 'Quick Upload',
          description: 'Add new video, PDFs & assign to grades',
          buttonText: '+ Upload Now',
          onTap: () => _openQuickAdd(context),
        );
        final Widget announcementCard = _QuickActionCard(
          icon: SvgPicture.asset(
            'assets/images/notifications.svg',
            width: 24,
            height: 24,
            semanticsLabel: 'Notifications icon',
          ),
          title: 'Send Announcement',
          description: 'Broadcast notifications to students',
          buttonText: 'Send Notice ->',
          onTap: () => showQuickAnnouncementDialog(context),
        );
        const Widget activityCard = _StudentActivityCard();

        if (breakpoint == DashboardBreakpoint.mobile) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              uploadCard,
              const SizedBox(height: 14),
              announcementCard,
              const SizedBox(height: 16),
              activityCard,
            ],
          );
        }

        if (breakpoint == DashboardBreakpoint.tablet) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(child: uploadCard),
                  const SizedBox(width: 20),
                  Expanded(child: announcementCard),
                ],
              ),
              const SizedBox(height: 20),
              activityCard,
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(flex: 2, child: uploadCard),
            const SizedBox(width: 24),
            Expanded(flex: 2, child: announcementCard),
            const SizedBox(width: 24),
            const Expanded(flex: 4, child: activityCard),
          ],
        );
      },
    );
  }

  /// Figma prototype: `+ Upload Now` opens the Quick Add New Lecture
  /// overlay (node 886-980) directly. Grade/Subject/Section selection
  /// lives inside that overlay; there is no intermediate picker.
  Future<void> _openQuickAdd(BuildContext context) async {
    final String gradeKey = canonicalGradeKeys.first;
    await AddLectureOverlay.show(
      context,
      subjectId: '',
      gradeKey: gradeKey,
      tab: SubjectContentTab.lectures,
      initialOrder: 0,
      gradeColor: accentForGrade(gradeKey),
    );
  }
}

/// Unified quick-action card used for both Quick Upload and Send Announcement.
class _QuickActionCard extends StatelessWidget {
  final Widget icon;
  final String title;
  final String description;
  final String buttonText;
  final VoidCallback onTap;

  const _QuickActionCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.buttonText,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 200),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.actionCardFill,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: AppColors.actionCardStroke, width: 1.5),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x0F000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          SizedBox(width: 24, height: 24, child: icon),
          const SizedBox(height: 12),
          Text(
            title,
            style: const TextStyle(
              fontFamily: AppTypography.fontFamily,
              fontSize: 20,
              fontWeight: FontWeight.w600,
              fontVariations: <FontVariation>[FontVariation('wght', 600)],
              color: Colors.black,
            ),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 6),
          Text(
            description,
            style: const TextStyle(
              fontFamily: AppTypography.fontFamily,
              fontSize: 13,
              fontWeight: FontWeight.w400,
              fontVariations: <FontVariation>[FontVariation('wght', 400)],
              color: Color(0xFF6B7280),
            ),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 16),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onTap,
              child: Semantics(
                button: true,
                label: buttonText,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 42),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.pillFill,
                    borderRadius: BorderRadius.circular(9999),
                  ),
                  child: Text(
                    buttonText,
                    style: const TextStyle(
                      fontFamily: AppTypography.fontFamily,
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                      fontVariations: <FontVariation>[
                        FontVariation('wght', 400),
                      ],
                      color: Colors.white,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StudentActivityCard extends ConsumerWidget {
  const _StudentActivityCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<HomeAnalytics> analyticsAsync =
        ref.watch(homeAnalyticsProvider);
    return analyticsAsync.when(
      loading: () => const _ActivityCardSkeleton(),
      error: (Object error, StackTrace stackTrace) => _ActivityCardError(
        onRetry: () => ref.invalidate(homeAnalyticsProvider),
      ),
      data: (HomeAnalytics analytics) =>
          _ActivityCardContent(analytics: analytics),
    );
  }
}

/// Loading skeleton for the activity card: same 306 chrome, quiet fill.
class _ActivityCardSkeleton extends StatelessWidget {
  const _ActivityCardSkeleton();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 306,
      decoration: BoxDecoration(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(28),
      ),
    );
  }
}

/// Compact error state for the activity card: muted message + retry that
/// re-runs [homeAnalyticsProvider]. Synthetic activity is never shown.
class _ActivityCardError extends StatelessWidget {
  final VoidCallback onRetry;

  const _ActivityCardError({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 306,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: AppColors.inputStroke, width: 1),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text(
              'Could not load activity.',
              style: TextStyle(
                fontFamily: AppTypography.fontFamily,
                fontSize: 14,
                color: Color(0xFF6B7280),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: onRetry,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityCardContent extends StatelessWidget {
  final HomeAnalytics analytics;

  const _ActivityCardContent({required this.analytics});

  @override
  Widget build(BuildContext context) {
    final int activeToday = analytics.activeToday;
    final List<int> weeklyActivity = analytics.weeklyActivity;
    final int maxVal = weeklyActivity.fold(0, math.max);
    final List<int> yTicks = yTicksForMax(maxVal);
    return Container(
      constraints: const BoxConstraints(minHeight: 306),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: AppColors.inputStroke, width: 1),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('Student Activity',
                        style: AppTypography.chartTitle()),
                    Text('Last 7 days',
                        style: AppTypography.totalCaption()),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Text('$activeToday',
                      style: AppTypography.totalValue(fontSize: 28)),
                  const Text(
                    'Active Today',
                    style: TextStyle(
                      fontFamily: AppTypography.fontFamily,
                      fontSize: 14,
                      color: AppColors.activityGreen,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          _ActivityChart(
            weeklyActivity: weeklyActivity,
            activeToday: activeToday,
            yTicks: yTicks,
            weekLabels: analytics.weekLabels,
          ),
        ],
      ),
    );
  }
}

class _ActivityChart extends StatelessWidget {
  final List<int> weeklyActivity;
  final int activeToday;
  final List<int> yTicks;
  final List<String> weekLabels;

  const _ActivityChart({
    required this.weeklyActivity,
    required this.activeToday,
    required this.yTicks,
    this.weekLabels = const <String>[],
  });

  // Grid area height. Ticks are always 6 uniform steps from the ceiling
  // down to 0, so Column(spaceBetween) centers every number exactly on
  // its 1px line — no separate Y widget to drift.
  static const double gridHeight = 180;

  @override
  Widget build(BuildContext context) {
    // Draw curve whenever any day in the 7-day window has real activity.
    final bool showCurve =
        activeToday > 0 || weeklyActivity.fold(0, math.max) > 0;
    final List<String> labels =
        weekLabels.length == 7 ? weekLabels : HomeFigmaData.weekDays;
    final int ceiling = yTicks.first;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          height: gridHeight,
          width: double.infinity,
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              // 6 uniform rows: number + line pixel-locked in one Row.
              Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  for (final int tick in yTicks)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        SizedBox(
                          width: 32,
                          child: Text(
                            '$tick',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontFamily: 'GoogleSansFlex',
                              fontSize: 12,
                              height: 1.0,
                              color: Color(0xFF6B7280),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Container(
                            height: 1,
                            color: const Color(0xFFE5E7EB),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              // Real-data curve over the grid, starting where the grid
              // lines start (X: 40 = 32 number + 8 gap).
              if (showCurve)
                Positioned(
                  left: 40,
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: CustomPaint(
                    painter: _ActivityCurvePainter(
                      values: weeklyActivity,
                      ceiling: ceiling,
                    ),
                    child: Container(),
                  ),
                ),
            ],
          ),
        ),
        // Weekdays fully below the grid, aligned with the lines.
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.only(left: 40),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              for (final day in labels)
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      day,
                      style: const TextStyle(
                        fontFamily: 'GoogleSansFlex',
                        fontSize: 12,
                        height: 1.0,
                        color: Color(0xFF6B7280),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Dynamic curve painter: smooth cubic-bezier black curve (2.5px,
/// #111827) + Friday end dot, mapped onto the auto-scaled grid
/// (0 at the bottom row … ceiling at the top row).
class _ActivityCurvePainter extends CustomPainter {
  final List<int> values;
  final int ceiling;

  const _ActivityCurvePainter({
    required this.values,
    required this.ceiling,
  });

  Offset _pointAt(int i, Size size) {
    final double x = values.length == 1
        ? size.width / 2
        : i * size.width / (values.length - 1);
    // Grid rows are uniform from 0..ceiling; edge rows sit half a label
    // (~6px) inside the box, mirrored here so points hit the lines.
    const double edgePad = 6;
    final double span = size.height - edgePad * 2;
    final double t = ceiling <= 0
        ? 0.0
        : (values[i] / ceiling).clamp(0.0, 1.0).toDouble();
    return Offset(x, edgePad + (1 - t) * span);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final Offset start = _pointAt(0, size);
    const double edgePad = 6;
    final double maxY = size.height - edgePad;
    final Path path = Path()..moveTo(start.dx, start.dy);
    for (int i = 0; i < values.length - 1; i++) {
      final Offset p0 = _pointAt(i == 0 ? i : i - 1, size);
      final Offset p1 = _pointAt(i, size);
      final Offset p2 = _pointAt(i + 1, size);
      final Offset p3 =
          _pointAt(i + 2 >= values.length ? i + 1 : i + 2, size);
      final double c1y = (p1.dy + (p2.dy - p0.dy) / 6).clamp(edgePad, maxY);
      final double c2y = (p2.dy - (p3.dy - p1.dy) / 6).clamp(edgePad, maxY);
      path.cubicTo(
        p1.dx + (p2.dx - p0.dx) / 6,
        c1y,
        p2.dx - (p3.dx - p1.dx) / 6,
        c2y,
        p2.dx,
        p2.dy,
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF111827)
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(
      _pointAt(values.length - 1, size),
      4,
      Paint()..color = const Color(0xFF111827),
    );
  }

  @override
  bool shouldRepaint(covariant _ActivityCurvePainter oldDelegate) =>
      oldDelegate.values != values || oldDelegate.ceiling != ceiling;
}
