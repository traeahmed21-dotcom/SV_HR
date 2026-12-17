import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

class NotificationService {
  static const int walkieNotificationId = 41021;

  /// أساس معرفات إشعارات تذكير موعد البصمة (بصمة الحضور) - يُحجز نطاق ثابت لها
  static const int attendanceReminderBaseId = 9200;

  /// أساس معرفات إشعارات تذكير موعد الانصراف (بصمة الانصراف) - نطاق مستقل
  static const int attendanceCheckoutReminderBaseId = 9300;

  /// أساس معرفات تذكير حضور الفترة الثانية (للورديات ذات الفترتين)
  static const int attendanceSecondReminderBaseId = 9400;

  /// أساس معرفات تذكير انصراف الفترة الثانية (للورديات ذات الفترتين)
  static const int attendanceCheckoutSecondReminderBaseId = 9500;

  /// عدد الأيام التي يتم جدولة تذكيراتها مقدماً
  static const int attendanceReminderDays = 7;

  /// نافذة سماح (بالدقائق) للتذكيرات التي مضى وقتها قليلاً: نُبقيها بدل
  /// إلغائها لاحتمال أن نظام أندرويد لم يُسلّمها بعد (توفير الطاقة/التأخير).
  static const int _reminderGraceMinutes = 30;

  /// أيقونة الإشعار الصغيرة (Small Icon): يجب أن تكون أحادية اللون على خلفية
  /// شفافة لأن نظام أندرويد يحولها إلى قناع ألفا (أبيض/شفاف). استخدام الشعار
  /// الملون هنا يجعلها غير واضحة؛ لذا نستخدم أيقونة مخصصة أحادية اللون.
  static const String _androidNotificationIcon = '@drawable/ic_notification';

  /// أيقونة التطبيق الكبيرة (Large Icon) تُظهر ضمن بطاقة الإشعار باللون الكامل.
  static const String _androidNotificationLargeIcon = '@mipmap/launcher_icon';
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();

  // دالة تسجيل الأحداث للتطوير
  void _log(String message) {
    if (kDebugMode) {
      print('🔔 [NotificationService] $message');
    }
  }

  /// تهيئة خدمة الإشعارات
  Future<void> initialize() async {
    if (kIsWeb) return;
    try {
      _log('🔄 جاري تهيئة خدمة الإشعارات...');

      // إعدادات Android
      const AndroidInitializationSettings initializationSettingsAndroid =
          AndroidInitializationSettings(_androidNotificationIcon);

      // إعدادات iOS
      const DarwinInitializationSettings initializationSettingsIOS =
          DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );

      // إعدادات التهيئة العامة
      const InitializationSettings initializationSettings =
          InitializationSettings(
        android: initializationSettingsAndroid,
        iOS: initializationSettingsIOS,
      );

      // تهيئة الإشعارات
      await _notifications.initialize(
        initializationSettings,
        onDidReceiveNotificationResponse: _onNotificationTapped,
      );

      _log('✅ تم تهيئة خدمة الإشعارات بنجاح');
    } catch (e) {
      _log('❌ خطأ في تهيئة خدمة الإشعارات: $e');
    }
  }

  /// معالج النقر على الإشعار
  void _onNotificationTapped(NotificationResponse response) {
    _log('👆 تم النقر على الإشعار: ${response.payload}');
    // يمكن إضافة منطق إضافي هنا للتعامل مع النقر على الإشعار
  }

  /// إرسال إشعار نجاح تسجيل الحضور
  Future<void> showCheckInSuccessNotification({
    required String employeeName,
    required String time,
    required String location,
  }) async {
    if (kIsWeb) return;
    try {
      _log('🔔 إرسال إشعار نجاح تسجيل الحضور');

      const AndroidNotificationDetails androidPlatformChannelSpecifics =
          AndroidNotificationDetails(
        'attendance_channel',
        'إشعارات الحضور والانصراف',
        channelDescription: 'إشعارات خاصة بتسجيل الحضور والانصراف',
        importance: Importance.high,
        priority: Priority.high,
        showWhen: true,
        enableVibration: true,
        enableLights: true,
        color: Color(0xFF0EA5E9),
        icon: _androidNotificationIcon,
        largeIcon: DrawableResourceAndroidBitmap(_androidNotificationLargeIcon),
        styleInformation: BigTextStyleInformation(''),
      );

      const DarwinNotificationDetails iOSPlatformChannelSpecifics =
          DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        sound: 'default',
      );

      const NotificationDetails platformChannelSpecifics = NotificationDetails(
        android: androidPlatformChannelSpecifics,
        iOS: iOSPlatformChannelSpecifics,
      );

      await _notifications.show(
        1, // معرف فريد للإشعار
        '✅ تم تسجيل الحضور بنجاح',
        'تم تسجيل حضور $employeeName في الساعة $time\nالموقع: $location',
        platformChannelSpecifics,
        payload: 'checkin_success',
      );

      _log('✅ تم إرسال إشعار نجاح تسجيل الحضور');
    } catch (e) {
      _log('❌ خطأ في إرسال إشعار نجاح تسجيل الحضور: $e');
    }
  }

  /// إرسال إشعار نجاح تسجيل الإنصراف
  Future<void> showCheckOutSuccessNotification({
    required String employeeName,
    required String time,
    required String location,
  }) async {
    if (kIsWeb) return;
    try {
      _log('🔔 إرسال إشعار نجاح تسجيل الإنصراف');

      const AndroidNotificationDetails androidPlatformChannelSpecifics =
          AndroidNotificationDetails(
        'attendance_channel',
        'إشعارات الحضور والانصراف',
        channelDescription: 'إشعارات خاصة بتسجيل الحضور والانصراف',
        importance: Importance.high,
        priority: Priority.high,
        showWhen: true,
        enableVibration: true,
        enableLights: true,
        color: Color(0xFF0EA5E9),
        icon: _androidNotificationIcon,
        largeIcon: DrawableResourceAndroidBitmap(_androidNotificationLargeIcon),
        styleInformation: BigTextStyleInformation(''),
      );

      const DarwinNotificationDetails iOSPlatformChannelSpecifics =
          DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        sound: 'default',
      );

      const NotificationDetails platformChannelSpecifics = NotificationDetails(
        android: androidPlatformChannelSpecifics,
        iOS: iOSPlatformChannelSpecifics,
      );

      await _notifications.show(
        2, // معرف فريد للإشعار
        '✅ تم تسجيل الإنصراف بنجاح',
        'تم تسجيل انصراف $employeeName في الساعة $time\nالموقع: $location',
        platformChannelSpecifics,
        payload: 'checkout_success',
      );

      _log('✅ تم إرسال إشعار نجاح تسجيل الإنصراف');
    } catch (e) {
      _log('❌ خطأ في إرسال إشعار نجاح تسجيل الإنصراف: $e');
    }
  }

  /// إرسال إشعار خطأ
  Future<void> showErrorNotification({
    required String title,
    required String message,
  }) async {
    if (kIsWeb) return;
    try {
      _log('🔔 إرسال إشعار خطأ');

      const AndroidNotificationDetails androidPlatformChannelSpecifics =
          AndroidNotificationDetails(
        'attendance_channel',
        'إشعارات الحضور والانصراف',
        channelDescription: 'إشعارات خاصة بتسجيل الحضور والانصراف',
        importance: Importance.high,
        priority: Priority.high,
        showWhen: true,
        enableVibration: true,
        enableLights: true,
        color: Color(0xFFEF4444),
        icon: _androidNotificationIcon,
        largeIcon: DrawableResourceAndroidBitmap(_androidNotificationLargeIcon),
        styleInformation: BigTextStyleInformation(''),
      );

      const DarwinNotificationDetails iOSPlatformChannelSpecifics =
          DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        sound: 'default',
      );

      const NotificationDetails platformChannelSpecifics = NotificationDetails(
        android: androidPlatformChannelSpecifics,
        iOS: iOSPlatformChannelSpecifics,
      );

      await _notifications.show(
        3, // معرف فريد للإشعار
        title,
        message,
        platformChannelSpecifics,
        payload: 'error',
      );

      _log('✅ تم إرسال إشعار الخطأ');
    } catch (e) {
      _log('❌ خطأ في إرسال إشعار الخطأ: $e');
    }
  }

  /// أساس معرفات إشعارات رسائل الدردشة (يُضاف إليه معرف المحادثة)
  static const int chatNotificationBaseId = 7000;

  /// إرسال إشعار محلي لرسائل الدردشة أثناء فتح التطبيق
  ///
  /// [id] معرف ثابت للإشعار (عادةً معرف المحادثة). عند تمرير نفس المعرف
  /// يتم تحديث الإشعار الموجود بدلاً من إنشاء إشعار جديد، مما يمنع تراكم
  /// إشعارات متعددة لنفس المحادثة.
  Future<void> showChatMessageNotification({
    required String title,
    required String message,
    int? id,
  }) async {
    if (kIsWeb) return;
    try {
      const AndroidNotificationDetails androidPlatformChannelSpecifics =
          AndroidNotificationDetails(
        'chat_channel',
        'إشعارات الدردشة',
        channelDescription: 'إشعارات الرسائل الجديدة داخل النظام',
        importance: Importance.high,
        priority: Priority.high,
        showWhen: true,
        enableVibration: true,
        enableLights: true,
        color: Color(0xFF4F46E5),
        icon: _androidNotificationIcon,
        largeIcon: DrawableResourceAndroidBitmap(_androidNotificationLargeIcon),
        onlyAlertOnce: true,
      );

      const DarwinNotificationDetails iOSPlatformChannelSpecifics =
          DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        sound: 'default',
      );

      const NotificationDetails platformChannelSpecifics = NotificationDetails(
        android: androidPlatformChannelSpecifics,
        iOS: iOSPlatformChannelSpecifics,
      );

      // استخدام معرف ثابت لكل محادثة حتى يتم تحديث الإشعار بدلاً من تراكمه
      final notificationId =
          id ?? DateTime.now().millisecondsSinceEpoch.remainder(100000);

      await _notifications.show(
        notificationId,
        title,
        message,
        platformChannelSpecifics,
        payload: 'chat_message',
      );
    } catch (e) {
      _log('❌ خطأ في إرسال إشعار الدردشة: $e');
    }
  }

  /// إرسال إشعار دائم لحالة الووكي-توكي
  Future<void> showWalkiePersistentNotification({
    required String title,
    required String message,
  }) async {
    if (kIsWeb) return;
    try {
      const AndroidNotificationDetails androidPlatformChannelSpecifics =
          AndroidNotificationDetails(
        'walkie_persistent_channel',
        'إشعارات الووكي-توكي',
        channelDescription: 'إشعار دائم يوضح أن جلسة الووكي-توكي ما زالت متصلة',
        importance: Importance.low,
        priority: Priority.low,
        showWhen: false,
        enableVibration: false,
        playSound: false,
        silent: true,
        ongoing: true,
        autoCancel: false,
        onlyAlertOnce: true,
        category: AndroidNotificationCategory.service,
        visibility: NotificationVisibility.public,
        icon: _androidNotificationIcon,
        largeIcon: DrawableResourceAndroidBitmap(_androidNotificationLargeIcon),
      );

      const DarwinNotificationDetails iOSPlatformChannelSpecifics =
          DarwinNotificationDetails(
        presentAlert: false,
        presentBadge: false,
        presentSound: false,
      );

      const NotificationDetails platformChannelSpecifics = NotificationDetails(
        android: androidPlatformChannelSpecifics,
        iOS: iOSPlatformChannelSpecifics,
      );

      await _notifications.show(
        walkieNotificationId,
        title,
        message,
        platformChannelSpecifics,
        payload: 'walkie_persistent',
      );
    } catch (e) {
      _log('❌ خطأ في إرسال إشعار الووكي-توكي الدائم: $e');
    }
  }

  Future<void> cancelWalkiePersistentNotification() async {
    if (kIsWeb) return;
    try {
      await _notifications.cancel(walkieNotificationId);
    } catch (e) {
      _log('❌ خطأ في إلغاء إشعار الووكي-توكي الدائم: $e');
    }
  }

  /// طلب أذونات الإشعارات (Android 13+ و iOS) وأذونات المنبهات الدقيقة
  Future<bool> requestNotificationPermissions() async {
    if (kIsWeb) return false;
    try {
      final android = _notifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (android != null) {
        final granted = await android.requestNotificationsPermission();
        try {
          await android.requestExactAlarmsPermission();
        } catch (_) {}
        // استثناء التطبيق من تحسين البطارية: بدونه يؤجّل أندرويد الإشعارات
        // المجدولة في الخلفية (Doze/App Standby) فلا تصل إلا عند فتح التطبيق.
        await requestIgnoreBatteryOptimizations();
        // null تعني غالباً أن إصدار Android لا يتطلب إذن POST_NOTIFICATIONS.
        return granted ?? true;
      }

      final ios = _notifications.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      if (ios != null) {
        final granted = await ios.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
        return granted ?? false;
      }
      return true;
    } catch (e) {
      _log('❌ خطأ في طلب أذونات الإشعارات: $e');
      return false;
    }
  }

  /// يطلب استثناء التطبيق من تحسين البطارية (Ignore battery optimizations).
  ///
  /// ضروري لوصول إشعارات تذكير البصمة في وقتها المحدد عندما يكون التطبيق في
  /// الخلفية أو الجهاز في وضع السكون (Doze). إذا لم يُمنح الاستثناء يؤجّل
  /// نظام أندرويد تسليم المنبهات المجدولة إلى أن يُفتح التطبيق.
  Future<bool> requestIgnoreBatteryOptimizations() async {
    if (kIsWeb) return false;
    try {
      final status = await Permission.ignoreBatteryOptimizations.status;
      if (status.isGranted) return true;
      final result = await Permission.ignoreBatteryOptimizations.request();
      _log('🔋 حالة استثناء تحسين البطارية: $result');
      return result.isGranted;
    } catch (e) {
      _log('⚠️ تعذّر طلب استثناء تحسين البطارية: $e');
      return false;
    }
  }

  /// جدولة إشعارات تذكير موعد البصمة لعدة أيام قادمة (تعمل حتى لو كان التطبيق مغلقاً)
  ///
  /// [shiftTime] وقت البصمة (بدء أو نهاية الوردية)، [workDays] أيام العمل (1=الأحد .. 7=السبت)،
  /// [leadMinutes] عدد الدقائق قبل وقت البصمة.
  /// [baseId] أساس نطاق المعرفات (يختلف بين تذكير الحضور وتذكير الانصراف).
  /// تُرجع وقت أول تذكير تم جدولته (بالتوقيت المحلي)، أو null إذا لم يُجدول شيء.
  ///
  /// تُدير هذه الدالة الإلغاء بنفسها: تُلغي التذكيرات القديمة غير المطلوبة (أيام
  /// غير العمل والأوقات التي مضت)، وتُبقي التذكيرات القريبة جداً التي ربما لم
  /// يُسلّمها النظام بعد، وتكتب فوق التذكيرات القادمة بنفس المعرّف. لذلك لا حاجة
  /// لإلغاء كل التذكيرات قبل استدعائها.
  Future<DateTime?> scheduleAttendanceReminders({
    required String shiftTime,
    required List<int> workDays,
    required int leadMinutes,
    required String title,
    required String body,
    Map<int, String>? shiftTimesByDay,
    Map<int, String>? bodiesByDay,
    int baseId = attendanceReminderBaseId,
  }) async {
    if (kIsWeb) return null;
    try {
      tz_data.initializeTimeZones();
      tz.setLocalLocation(tz.UTC);

      if (_parseTimeOfDay(shiftTime) == null) {
        _log('⚠️ تعذر تحليل وقت الوردية: $shiftTime');
        await cancelReminderRange(baseId);
        return null;
      }

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      // نتحقق من صحة ترقيم الأيام (1 = الأحد ... 7 = السبت)؛ فلو جاءت قيم غير
      // صالحة لا نُعطّل كل التذكيرات بل نتعامل معها كـ"كل الأيام".
      final workSet = workDays.where((d) => d >= 1 && d <= 7).toSet();
      // أي وقت أقدم من هذا الحد يُعدّ منتهياً فنُلغيه، وما بينه وبين الآن يُترك
      final graceLimit =
          now.subtract(const Duration(minutes: _reminderGraceMinutes));

      DateTime? firstScheduled;
      int scheduled = 0;
      for (int offset = 0; offset < attendanceReminderDays; offset++) {
        final id = baseId + offset;
        final day = today.add(Duration(days: offset));
        // تحويل يوم الأسبوع في Dart (الاثنين=1) إلى ترقيم الوردية (الأحد=1)
        final dayNumber = day.weekday % 7 + 1;
        if (workSet.isNotEmpty && !workSet.contains(dayNumber)) {
          // يوم غير عمل: نُزيل أي تذكير قديم معلّق لهذا اليوم
          await _notifications.cancel(id);
          continue;
        }

        final dayShiftTime = shiftTimesByDay?[dayNumber] ?? shiftTime;
        final dayTime = _parseTimeOfDay(dayShiftTime);
        if (dayTime == null) {
          _log('⚠️ تعذر تحليل وقت الوردية لليوم $dayNumber: $dayShiftTime');
          await _notifications.cancel(id);
          continue;
        }

        final targetLocal = DateTime(
          day.year,
          day.month,
          day.day,
          dayTime.hour,
          dayTime.minute,
        ).subtract(Duration(minutes: leadMinutes));

        if (!targetLocal.isAfter(now)) {
          // مضى وقت التذكير: نُبقيه إن كان قريباً (ربما تأخر تسليمه من النظام)
          // وإلا نُلغيه لأنه أصبح قديماً وغير مطلوب.
          if (!targetLocal.isAfter(graceLimit)) {
            await _notifications.cancel(id);
          }
          continue;
        }

        // نحسب اللحظة المطلقة بدقة عبر التحويل إلى UTC (يتجنب مشاكل المناطق الزمنية)
        final scheduledDate = tz.TZDateTime.from(targetLocal.toUtc(), tz.UTC);
        try {
          await _scheduleReminderNotification(
            id,
            title,
            bodiesByDay?[dayNumber] ?? body,
            scheduledDate,
          );
          scheduled++;
          firstScheduled ??= targetLocal;
        } catch (e) {
          _log('⚠️ تعذر جدولة تذكير اليوم $offset: $e');
        }
      }
      _log('✅ تمت جدولة $scheduled تذكير لموعد البصمة (baseId: $baseId)');
      return firstScheduled;
    } catch (e) {
      _log('❌ خطأ في جدولة تذكير موعد البصمة: $e');
      return null;
    }
  }

  Future<void> _scheduleReminderNotification(
    int id,
    String title,
    String body,
    tz.TZDateTime scheduledDate,
  ) async {
    const NotificationDetails details = NotificationDetails(
      android: AndroidNotificationDetails(
        'attendance_reminder_channel',
        'تذكير موعد البصمة',
        channelDescription: 'إشعارات تذكير الموظف بقرب موعد البصمة',
        importance: Importance.max,
        priority: Priority.high,
        showWhen: true,
        enableVibration: true,
        enableLights: true,
        color: Color(0xFF0EA5E9),
        icon: _androidNotificationIcon,
        largeIcon: DrawableResourceAndroidBitmap(_androidNotificationLargeIcon),
        styleInformation: BigTextStyleInformation(''),
        category: AndroidNotificationCategory.reminder,
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        sound: 'default',
      ),
    );

    // نستخدم الجدولة الدقيقة إن كانت صلاحية "المنبهات الدقيقة" ممنوحة؛ لأن
    // الجدولة غير الدقيقة قد يؤخّرها نظام أندرويد (توفير الطاقة/Doze) فيصل
    // الإشعار بعد الوقت بدل قبله. عند تعذّر الدقة نتراجع للجدولة غير الدقيقة.
    AndroidScheduleMode scheduleMode = AndroidScheduleMode.exactAllowWhileIdle;
    try {
      final android = _notifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final canExact = await android?.canScheduleExactNotifications();
      if (canExact == false) {
        scheduleMode = AndroidScheduleMode.inexactAllowWhileIdle;
        _log('⚠️ صلاحية المنبهات الدقيقة غير ممنوحة؛ سيُستخدم وضع الجدولة غير الدقيق');
      }
    } catch (e) {
      _log('⚠️ تعذّر التحقق من صلاحية المنبهات الدقيقة: $e');
    }

    try {
      await _notifications.zonedSchedule(
        id,
        title,
        body,
        scheduledDate,
        details,
        androidScheduleMode: scheduleMode,
        payload: 'attendance_reminder',
      );
    } catch (e) {
      // في حال تعذّر الوضع الدقيق لأي سبب نتراجع للجدولة غير الدقيقة
      await _notifications.zonedSchedule(
        id,
        title,
        body,
        scheduledDate,
        details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: 'attendance_reminder',
      );
    }
  }

  /// إرسال إشعار تجريبي فوري (بعد 15 ثانية) للتحقق من سلامة مسار التذكير.
  /// يُستخدم للتشخيص: إن ظهر يعني أن القناة والجدولة والعرض تعمل جميعها.
  Future<bool> scheduleTestReminder({
    required String title,
    required String body,
    int seconds = 15,
  }) async {
    if (kIsWeb) return false;
    try {
      tz_data.initializeTimeZones();
      tz.setLocalLocation(tz.UTC);

      final scheduledDate =
          tz.TZDateTime.now(tz.UTC).add(Duration(seconds: seconds));
      await _scheduleReminderNotification(
        attendanceReminderBaseId + attendanceReminderDays + 1,
        title,
        body,
        scheduledDate,
      );
      _log('✅ تم جدولة إشعار تجريبي خلال $seconds ثانية');
      return true;
    } catch (e) {
      _log('❌ فشل جدولة الإشعار التجريبي: $e');
      return false;
    }
  }

  /// عدد الإشعارات المجدولة حالياً (لأغراض التشخيص)
  Future<int> pendingRemindersCount() async {
    if (kIsWeb) return 0;
    try {
      final pending = await _notifications.pendingNotificationRequests();
      return pending
          .where((p) =>
              p.id >= attendanceReminderBaseId &&
              p.id <
                  attendanceCheckoutSecondReminderBaseId +
                      attendanceReminderDays +
                      2)
          .length;
    } catch (e) {
      _log('❌ خطأ في جلب عدد الإشعارات المجدولة: $e');
      return 0;
    }
  }

  /// إلغاء نطاق تذكيرات موعد واحد فقط (7 أيام) حسب أساس المعرّفات.
  /// يُستخدم عند تعطيل إشعار معيّن أو غياب وقت الوردية الخاص به.
  Future<void> cancelReminderRange(int baseId) async {
    if (kIsWeb) return;
    try {
      for (int i = 0; i < attendanceReminderDays; i++) {
        await _notifications.cancel(baseId + i);
      }
    } catch (e) {
      _log('❌ خطأ في إلغاء نطاق تذكير موعد البصمة ($baseId): $e');
    }
  }

  /// إلغاء جميع تذكيرات موعد البصمة المجدولة
  /// (الحضور والانصراف للفترتين الأولى والثانية + الإشعار التجريبي)
  Future<void> cancelAttendanceReminders() async {
    if (kIsWeb) return;
    try {
      for (int i = 0; i < attendanceReminderDays; i++) {
        await _notifications.cancel(attendanceReminderBaseId + i);
        await _notifications.cancel(attendanceCheckoutReminderBaseId + i);
        await _notifications.cancel(attendanceSecondReminderBaseId + i);
        await _notifications.cancel(attendanceCheckoutSecondReminderBaseId + i);
      }
      await _notifications
          .cancel(attendanceReminderBaseId + attendanceReminderDays + 1);
    } catch (e) {
      _log('❌ خطأ في إلغاء تذكيرات موعد البصمة: $e');
    }
  }

  /// تحليل نص الوقت إلى ساعة ودقيقة (يدعم صيغ مثل 08:00 و 8:00:00 و 8:00 م)
  TimeOfDay? _parseTimeOfDay(String raw) {
    var value = raw.trim().toLowerCase();
    if (value.isEmpty) return null;

    // تحويل الأرقام العربية-الهندية إلى إنجليزية
    const arabicDigits = '٠١٢٣٤٥٦٧٨٩';
    const englishDigits = '0123456789';
    for (int i = 0; i < arabicDigits.length; i++) {
      value = value.replaceAll(arabicDigits[i], englishDigits[i]);
    }

    final bool isPm = value.contains('pm') || value.contains('م');
    final bool isAm = value.contains('am') || value.contains('ص');

    value = value.replaceAll(RegExp(r'[^0-9:]'), '');
    if (value.isEmpty) return null;

    final parts = value.split(':');
    final hour = int.tryParse(parts[0]);
    if (hour == null) return null;
    final minute = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;

    var h = hour;
    if (isPm && h < 12) h += 12;
    if (isAm && h == 12) h = 0;
    if (h < 0 || h > 23 || minute < 0 || minute > 59) return null;
    return TimeOfDay(hour: h, minute: minute);
  }

  /// إلغاء جميع الإشعارات
  Future<void> cancelAllNotifications() async {
    if (kIsWeb) return;
    try {
      await _notifications.cancelAll();
      _log('✅ تم إلغاء جميع الإشعارات');
    } catch (e) {
      _log('❌ خطأ في إلغاء الإشعارات: $e');
    }
  }

  /// إلغاء إشعار محدد
  Future<void> cancelNotification(int id) async {
    try {
      await _notifications.cancel(id);
      _log('✅ تم إلغاء الإشعار رقم $id');
    } catch (e) {
      _log('❌ خطأ في إلغاء الإشعار: $e');
    }
  }
}
