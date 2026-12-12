import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:smart_vision/services/attendance_reminder_service.dart';
import 'package:smart_vision/services/notification_service.dart';

/// اختبار فعلي لجدولة تذكيرات موعد البصمة.
///
/// نُحاكي قناة `flutter_local_notifications` الأصلية
/// (`dexterous.com/flutter/local_notifications`) لالتقاط نداءات
/// `zonedSchedule` والتأكد من جدولة الإشعارات الأربعة (حضور/انصراف
/// الفترة الأولى والثانية) وفي الأوقات الصحيحة (قبل الموعد بمدة التنبيه).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel =
      MethodChannel('dexterous.com/flutter/local_notifications');

  late List<MethodCall> calls;

  setUp(() {
    // إجبار منصة الاختبار على Android حتى يسلك المكوّن الإضافي مسار الجدولة
    // على أندرويد، وضبط تنفيذ المنصة يدوياً (لا يُشغّل تسجيل المكوّنات في الاختبارات).
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    FlutterLocalNotificationsPlatform.instance =
        AndroidFlutterLocalNotificationsPlugin();

    calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'initialize':
          return true;
        case 'canScheduleExactNotifications':
          // نحاكي منح صلاحية المنبهات الدقيقة.
          return true;
        case 'pendingNotificationRequests':
          return <Map<String, Object?>>[];
        case 'zonedSchedule':
        case 'cancel':
        case 'cancelAll':
          return null;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  List<Map<Object?, Object?>> scheduledCalls() => calls
      .where((c) => c.method == 'zonedSchedule')
      .map((c) => (c.arguments as Map).cast<Object?, Object?>())
      .toList();

  bool hasRange(Iterable<int> ids, int base) {
    final end = base + NotificationService.attendanceReminderDays;
    return ids.any((id) => id >= base && id < end);
  }

  test('وردية بفترتين: تُجدول الإشعارات الأربعة (حضور/انصراف لكل فترة)',
      () async {
    // أيام عمل كاملة (1=الأحد .. 7=السبت) لضمان وجود أيام قادمة في الجدولة.
    final workDays = <Map<String, dynamic>>[
      for (int d = 1; d <= 7; d++)
        {'dayNumber': d, 'startTime': '12:00', 'endTime': '12:10'},
    ];

    SharedPreferences.setMockInitialValues({
      'attendance_reminder_checkin_enabled': true,
      'attendance_reminder_checkout_enabled': true,
      'attendance_reminder_checkin_lead': 15,
      'attendance_reminder_checkout_lead': 15,
      // بدون clientId/employeeNumber حتى لا نحتاج اتصالاً بالشبكة.
      'attendance_reminder_spec': jsonEncode({
        'startTime': '12:00',
        'endTime': '12:10',
        'secondStartTime': '12:20',
        'secondEndTime': '12:30',
        'workDays': workDays,
        'lang': 'ar',
      }),
    });

    await AttendanceReminderService.rescheduleFromStored();

    final scheduled = scheduledCalls();
    final ids = scheduled.map((a) => a['id'] as int).toSet();

    expect(
      hasRange(ids, NotificationService.attendanceReminderBaseId),
      isTrue,
      reason: 'يجب جدولة تذكير حضور الفترة الأولى',
    );
    expect(
      hasRange(ids, NotificationService.attendanceCheckoutReminderBaseId),
      isTrue,
      reason: 'يجب جدولة تذكير انصراف الفترة الأولى',
    );
    expect(
      hasRange(ids, NotificationService.attendanceSecondReminderBaseId),
      isTrue,
      reason: 'يجب جدولة تذكير حضور الفترة الثانية',
    );
    expect(
      hasRange(
        ids,
        NotificationService.attendanceCheckoutSecondReminderBaseId,
      ),
      isTrue,
      reason: 'يجب جدولة تذكير انصراف الفترة الثانية',
    );

    // التحقق من التوقيت: إشعار انصراف الفترة الأولى يجب أن يسبق وقت الانصراف
    // (12:10) بمدة التنبيه (15 دقيقة) => 11:55.
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final checkoutFirst = scheduled
        .where((a) {
          final id = a['id'] as int;
          return id >= NotificationService.attendanceCheckoutReminderBaseId &&
              id <
                  NotificationService.attendanceCheckoutReminderBaseId +
                      NotificationService.attendanceReminderDays;
        })
        .toList();
    expect(checkoutFirst, isNotEmpty);

    for (final a in checkoutFirst) {
      final id = a['id'] as int;
      final offset = id - NotificationService.attendanceCheckoutReminderBaseId;
      final day = today.add(Duration(days: offset));
      final expected =
          DateTime(day.year, day.month, day.day, 12, 10).subtract(
        const Duration(minutes: 15),
      );
      final actual = DateTime.parse(a['scheduledDateTimeISO8601'] as String);
      expect(
        actual.toUtc().isAtSameMomentAs(expected.toUtc()),
        isTrue,
        reason: 'توقيت إشعار انصراف الفترة الأولى يجب أن يكون قبل الانصراف بـ15 '
            'دقيقة (المتوقع $expected، الفعلي $actual)',
      );
    }

    // التأكد من استخدام الجدولة الدقيقة (لتفادي وصول الإشعار بعد الموعد).
    for (final a in scheduled) {
      final specifics = (a['platformSpecifics'] as Map).cast<Object?, Object?>();
      expect(
        specifics['scheduleMode'],
        'exactAllowWhileIdle',
        reason: 'يجب استخدام الجدولة الدقيقة للالتزام بالوقت',
      );
    }
  });

  test('وردية بفترة واحدة: تُجدول إشعارَي الفترة الأولى فقط', () async {
    final workDays = <Map<String, dynamic>>[
      for (int d = 1; d <= 7; d++)
        {'dayNumber': d, 'startTime': '08:00', 'endTime': '16:00'},
    ];

    SharedPreferences.setMockInitialValues({
      'attendance_reminder_checkin_enabled': true,
      'attendance_reminder_checkout_enabled': true,
      'attendance_reminder_checkin_lead': 10,
      'attendance_reminder_checkout_lead': 10,
      'attendance_reminder_spec': jsonEncode({
        'startTime': '08:00',
        'endTime': '16:00',
        'secondStartTime': '',
        'secondEndTime': '',
        'workDays': workDays,
        'lang': 'ar',
      }),
    });

    await AttendanceReminderService.rescheduleFromStored();

    final ids = scheduledCalls().map((a) => a['id'] as int).toSet();

    expect(
      hasRange(ids, NotificationService.attendanceReminderBaseId),
      isTrue,
      reason: 'يجب جدولة تذكير حضور الفترة الأولى',
    );
    expect(
      hasRange(ids, NotificationService.attendanceCheckoutReminderBaseId),
      isTrue,
      reason: 'يجب جدولة تذكير انصراف الفترة الأولى',
    );
    expect(
      hasRange(ids, NotificationService.attendanceSecondReminderBaseId),
      isFalse,
      reason: 'لا يجب جدولة تذكير الفترة الثانية لوردية بفترة واحدة',
    );
    expect(
      hasRange(
        ids,
        NotificationService.attendanceCheckoutSecondReminderBaseId,
      ),
      isFalse,
      reason: 'لا يجب جدولة تذكير انصراف الفترة الثانية لوردية بفترة واحدة',
    );
  });
}
