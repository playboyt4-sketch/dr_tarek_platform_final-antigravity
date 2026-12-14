import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dr_tarek_platform/features/notifications/data/models/app_notification_model.dart';
import 'package:dr_tarek_platform/features/notifications/domain/entities/app_notification.dart';
import 'package:dr_tarek_platform/features/notifications/domain/repositories/notifications_repository.dart';
import 'package:dr_tarek_platform/features/notifications/presentation/providers/notifications_providers.dart';
import 'package:dr_tarek_platform/features/notifications/presentation/screens/notifications_list_screen.dart';

class InMemoryNotificationsRepository implements NotificationsRepository {
  final List<AppNotification> _notifications = [];

  void addNotification(AppNotification notification) {
    _notifications.add(notification);
  }

  @override
  Future<List<AppNotification>> getNotifications({
    required String userId,
    int limit = 50,
  }) async {
    return _notifications.where((n) => n.userId == userId).take(limit).toList();
  }

  @override
  Future<void> markAllAsRead({required String userId}) async {
    for (int i = 0; i < _notifications.length; i++) {
      if (_notifications[i].userId == userId) {
        final old = _notifications[i];
        _notifications[i] = AppNotification(
          id: old.id,
          userId: old.userId,
          title: old.title,
          body: old.body,
          type: old.type,
          priority: old.priority,
          mediaType: old.mediaType,
          mediaUrl: old.mediaUrl,
          isRead: true,
          createdAt: old.createdAt,
        );
      }
    }
  }

  @override
  Future<void> markAsRead({required String notificationId}) async {
    final index = _notifications.indexWhere((n) => n.id == notificationId);
    if (index != -1) {
      final old = _notifications[index];
      _notifications[index] = AppNotification(
        id: old.id,
        userId: old.userId,
        title: old.title,
        body: old.body,
        type: old.type,
        priority: old.priority,
        mediaType: old.mediaType,
        mediaUrl: old.mediaUrl,
        isRead: true,
        createdAt: old.createdAt,
      );
    }
  }

  @override
  Stream<List<AppNotification>> watchNotifications({
    required String userId,
    int limit = 50,
  }) {
    return Stream.value(
      _notifications.where((n) => n.userId == userId).take(limit).toList(),
    );
  }

  @override
  Stream<int> watchUnreadCount({required String userId}) {
    return Stream.value(
      _notifications.where((n) => n.userId == userId && !n.isRead).length,
    );
  }

  @override
  Future<void> resetUnreadBadgeCount({required String userId}) async {}
}

void main() {
  group('Notifications Feature Tests', () {
    test('AppNotificationModel parses announcements, priority, and media', () {
      final map = {
        'user_id': 'student_123',
        'title': 'New lecture released',
        'body': 'Lecture 4 is now available in your course.',
        'type': 'Lecture',
        'priority': 'critical',
        'media_type': 'video',
        'media_url': 'https://storage.googleapis.com/preview.mp4',
        'is_read': false,
      };

      final notif = AppNotificationModel.fromMap('notif_1', map);
      expect(notif.id, 'notif_1');
      expect(notif.title, 'New lecture released');
      expect(notif.priority, 'critical');
      expect(notif.mediaType, 'video');
      expect(notif.isRead, isFalse);
    });

    test('NotificationsRepository manages read status and unread count',
        () async {
      final repo = InMemoryNotificationsRepository();

      repo.addNotification(
        AppNotification(
          id: 'n1',
          userId: 'student_1',
          title: 'Welcome',
          body: 'Welcome to the platform',
          type: 'Announcements',
          createdAt: DateTime.now(),
        ),
      );
      repo.addNotification(
        AppNotification(
          id: 'n2',
          userId: 'student_1',
          title: 'Exam Scheduled',
          body: 'Midterm exam is tomorrow',
          type: 'Lecture',
          createdAt: DateTime.now(),
        ),
      );

      final unreadCountBefore = await repo.watchUnreadCount(userId: 'student_1').first;
      expect(unreadCountBefore, 2);

      await repo.markAsRead(notificationId: 'n1');
      final unreadCountAfterOne =
          await repo.watchUnreadCount(userId: 'student_1').first;
      expect(unreadCountAfterOne, 1);

      await repo.markAllAsRead(userId: 'student_1');
      final unreadCountAfterAll =
          await repo.watchUnreadCount(userId: 'student_1').first;
      expect(unreadCountAfterAll, 0);
    });

    testWidgets(
      'NotificationsScreen clearly differentiates unread vs read and updates on tap',
      (tester) async {
        final repo = InMemoryNotificationsRepository();

        final unreadItem = AppNotification(
          id: 'n_unread',
          userId: 'student_1',
          title: 'محاضرة جديدة',
          body: 'تم نشر الجزء الأول من الفاينال',
          type: 'Lecture',
          isRead: false,
          createdAt: DateTime(2026, 12, 14, 20, 0),
        );
        final readItem = AppNotification(
          id: 'n_read',
          userId: 'student_1',
          title: 'إشعار سابق',
          body: 'تم فتح هذا الإشعار مسبقاً',
          type: 'Announcements',
          isRead: true,
          createdAt: DateTime(2026, 12, 13, 18, 0),
        );
        repo.addNotification(unreadItem);
        repo.addNotification(readItem);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              notificationsRepositoryProvider.overrideWithValue(repo),
              userNotificationsStreamProvider('student_1').overrideWith(
                (ref) => Stream.value([unreadItem, readItem]),
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(
                backgroundColor: Color(0xFFDC2626),
                body: NotificationsScreen(
                  studentId: 'student_1',
                  embedded: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Unread card shows dot, "جديد" badge, and active bell.
        expect(find.byKey(const ValueKey('notification_unread_dot_n_unread')), findsOneWidget);
        expect(find.byKey(const ValueKey('notification_unread_badge_n_unread')), findsOneWidget);
        expect(find.text('غير مقروء (1)'), findsOneWidget);
        expect(find.byKey(const ValueKey('mark_all_notifications_read')), findsOneWidget);

        // Read card shows double-check read icon and NO unread dot/badge.
        expect(find.byKey(const ValueKey('notification_read_icon_n_read')), findsOneWidget);
        expect(find.byKey(const ValueKey('notification_unread_dot_n_read')), findsNothing);
        expect(find.byKey(const ValueKey('notification_unread_badge_n_read')), findsNothing);

        // Tap unread notification -> immediately transitions to read visually.
        await tester.tap(find.byKey(const ValueKey('notification_card_n_unread')));
        await tester.pumpAndSettle();

        // Close details bottom sheet.
        await tester.tap(find.text('إغلاق'));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('notification_unread_dot_n_unread')), findsNothing);
        expect(find.byKey(const ValueKey('notification_unread_badge_n_unread')), findsNothing);
        expect(find.byKey(const ValueKey('notification_read_icon_n_unread')), findsOneWidget);
        expect(find.byKey(const ValueKey('mark_all_notifications_read')), findsNothing);
        expect(await repo.watchUnreadCount(userId: 'student_1').first, 0);
      },
    );

    testWidgets(
      'NotificationsScreen mark all as read clears all unread badges',
      (tester) async {
        final repo = InMemoryNotificationsRepository();
        final n1 = AppNotification(
          id: 'n1',
          userId: 'student_1',
          title: 'الأول',
          body: 'رسالة ١',
          type: 'Lecture',
          isRead: false,
          createdAt: DateTime(2026, 12, 14, 19, 0),
        );
        final n2 = AppNotification(
          id: 'n2',
          userId: 'student_1',
          title: 'الثاني',
          body: 'رسالة ٢',
          type: 'Announcements',
          isRead: false,
          createdAt: DateTime(2026, 12, 14, 18, 0),
        );
        repo.addNotification(n1);
        repo.addNotification(n2);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              notificationsRepositoryProvider.overrideWithValue(repo),
              userNotificationsStreamProvider('student_1').overrideWith(
                (ref) => Stream.value([n1, n2]),
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(
                backgroundColor: Color(0xFF1D4ED8),
                body: NotificationsScreen(
                  studentId: 'student_1',
                  embedded: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('غير مقروء (2)'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('mark_all_notifications_read')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('notification_unread_badge_n1')), findsNothing);
        expect(find.byKey(const ValueKey('notification_unread_badge_n2')), findsNothing);
        expect(find.byKey(const ValueKey('notification_read_icon_n1')), findsOneWidget);
        expect(find.byKey(const ValueKey('notification_read_icon_n2')), findsOneWidget);
        expect(await repo.watchUnreadCount(userId: 'student_1').first, 0);
      },
    );
  });
}
