import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/shift.dart';
import 'api_service.dart';
import 'notification_service.dart';
import 'translations.dart';

/// خدمة تذكير موعد البصمة:
/// تُدير تفضيلات التفعيل ووقت الإشعار (كم دقيقة قبل الموعد) بشكل مستقل
/// لإشعار الحضور وإشعار الانصراف، وتجلب وقت الوردية النشطة، وتجدول إشعارات
/// محلية تعمل حتى لو كان التطبيق مغلقاً أو بعد إعادة تشغيل الجهاز.
class AttendanceReminderService {
  static const String _specKey = 'attendance_reminder_spec';
  static const String _nextAtKey = 'attendance_reminder_next_at';
  static const String _checkinEnabledKey =
      'attendance_reminder_checkin_enabled';
  static const String _checkoutEnabledKey =
      'attendance_reminder_checkout_enabled';
  static const String _checkinLeadKey = 'attendance_reminder_checkin_lead';
  static const String _checkoutLeadKey = 'attendance_reminder_checkout_lead';

  /// مفتاح قديم (قبل فصل الحضور والانصراف) — يُستخدم للترحيل مرة واحدة فقط
  static const String _legacyEnabledKey = 'attendance_reminder_enabled';

  /// المدة الافتراضية (بالدقائق) قبل الموعد
  static const int defaultLeadMinutes = 15;

  /// حدود مدة الإشعار المسموح بها (بالدقائق)
  static const int minLeadMinutes = 1;
  static const int maxLeadMinutes = 720;

  /// الخيارات الجاهزة المعروضة للمستخدم (بالدقائق)
  static const List<int> leadPresetMinutes = [5, 10, 15, 20, 30, 45, 60];

  /// آخر رسالة توضيحية (تُستخدم لعرض سبب فشل التفعيل)
  static String? lastMessage;

  // ===== قراءة الحالة =====

  /// هل إشعار الحضور مُفعّل؟
  static Future<bool> isCheckinEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_checkinEnabledKey) ?? false;
  }

  /// هل إشعار الانصراف مُفعّل؟
  static Future<bool> isCheckoutEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_checkoutEnabledKey) ?? false;
  }

  /// مدة إشعار الحضور (بالدقائق)
  static Future<int> checkinLeadMinutes() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_checkinLeadKey) ?? defaultLeadMinutes;
  }

  /// مدة إشعار الانصراف (بالدقائق)
  static Future<int> checkoutLeadMinutes() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_checkoutLeadKey) ?? defaultLeadMinutes;
  }

  /// وقت التذكير القادم المجدول (بالتوقيت المحلي)، أو null إن لم يوجد.
  static Future<DateTime?> nextScheduledAt() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_nextAtKey);
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  // ===== تعديل الإعدادات + الجدولة =====

  /// يحدّث الإعدادات المطلوبة (التفعيل و/أو مدة الإشعار لأي من النوعين)
  /// ثم يعيد جدولة الإشعارات. القيم التي تُترك null تبقى كما هي.
  /// تُرجع true إذا نجح التطبيق (بما في ذلك الإيقاف).
  static Future<bool> updateSettings({
    required int clientId,
    required String employeeNumber,
    required String lang,
    bool? checkinEnabled,
    bool? checkoutEnabled,
    int? checkinLead,
    int? checkoutLead,
  }) async {
    lastMessage = null;
    try {
      final prefs = await SharedPreferences.getInstance();

      final prevCheckinEnabled = prefs.getBool(_checkinEnabledKey) ?? false;
      final prevCheckoutEnabled = prefs.getBool(_checkoutEnabledKey) ?? false;
      final newCheckinEnabled = checkinEnabled ?? prevCheckinEnabled;
      final newCheckoutEnabled = checkoutEnabled ?? prevCheckoutEnabled;

      // إن كنا سنُفعّل أي إشعار، نتأكد من توفر بيانات الوردية قبل حفظ أي تغيير
      if ((newCheckinEnabled || newCheckoutEnabled) &&
          !await _ensureSpec(prefs, clientId, employeeNumber, lang)) {
        if (!_isTransientShiftFailure(ApiService.lastEmployeeShiftMessage)) {
          await NotificationService().cancelAttendanceReminders();
          await prefs.remove(_nextAtKey);
        }
        return false;
      }

      // حفظ الإعدادات
      if (checkinLead != null) {
        await prefs.setInt(_checkinLeadKey, _clampLead(checkinLead));
      }
      if (checkoutLead != null) {
        await prefs.setInt(_checkoutLeadKey, _clampLead(checkoutLead));
      }
      if (checkinEnabled != null) {
        await prefs.setBool(_checkinEnabledKey, checkinEnabled);
      }
      if (checkoutEnabled != null) {
        await prefs.setBool(_checkoutEnabledKey, checkoutEnabled);
      }

      // إذا لم يبق أي إشعار مُفعّل نكتفي بالإلغاء
      if (!newCheckinEnabled && !newCheckoutEnabled) {
        await NotificationService().cancelAttendanceReminders();
        await prefs.remove(_nextAtKey);
        return true;
      }

      final next = await _scheduleFromPrefs(prefs, lang);
      if (next == null) {
        // لم نتمكن من جدولة أي تذكير: نُرجع حالة التفعيل السابقة لتفادي عدم التناسق
        await prefs.setBool(_checkinEnabledKey, prevCheckinEnabled);
        await prefs.setBool(_checkoutEnabledKey, prevCheckoutEnabled);
        lastMessage =
            Translations.getText('attendance_reminder_none_scheduled', lang);
        return false;
      }
      await prefs.setString(_nextAtKey, next.toIso8601String());
      return true;
    } catch (e) {
      lastMessage = Translations.getText('attendance_reminder_failed', lang);
      return false;
    }
  }

  /// إعادة الجدولة اعتماداً على الإعدادات المحفوظة (تُستدعى عند بدء التطبيق).
  /// لا تحتاج شبكة، لذا تعمل حتى دون فتح صفحة الملف الشخصي.
  static Future<void> rescheduleFromStored() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await _migrateLegacy(prefs);

      final checkin = prefs.getBool(_checkinEnabledKey) ?? false;
      final checkout = prefs.getBool(_checkoutEnabledKey) ?? false;
      if (!checkin && !checkout) return;

      final spec = _readSpec(prefs);
      if (spec == null) return;
      final lang = (spec['lang'] ?? 'ar').toString();

      var clientId = int.tryParse('${spec['clientId'] ?? ''}');
      var employeeNumber = (spec['employeeNumber'] ?? '').toString();
      if (clientId == null || employeeNumber.isEmpty) {
        final userData = prefs.getString('user_data');
        if (userData != null) {
          try {
            final user = jsonDecode(userData);
            if (user is Map) {
              clientId ??= int.tryParse(
                '${user['clientID'] ?? user['ClientID'] ?? ''}',
              );
              if (employeeNumber.isEmpty) {
                employeeNumber =
                    (user['employeeNumber'] ?? user['EmployeeNumber'] ?? '')
                        .toString();
              }
            }
          } catch (_) {}
        }
      }
      if (clientId != null && employeeNumber.isNotEmpty) {
        final refreshed = await _fetchAndStoreActiveShift(
          prefs,
          clientId,
          employeeNumber,
          lang,
        );
        // Keep the existing schedule if the API is temporarily unavailable.
        if (!refreshed) {
          if (!_isTransientShiftFailure(ApiService.lastEmployeeShiftMessage)) {
            await NotificationService().cancelAttendanceReminders();
            await prefs.remove(_nextAtKey);
          }
          return;
        }
      }

      final next = await _scheduleFromPrefs(prefs, lang);
      if (next != null) {
        await prefs.setString(_nextAtKey, next.toIso8601String());
      }
    } catch (_) {
      // تجاهل الأخطاء أثناء إعادة الجدولة الصامتة
    }
  }

  // ===== داخلي =====

  static int _clampLead(int minutes) =>
      minutes.clamp(minLeadMinutes, maxLeadMinutes);

  static bool _isTransientShiftFailure(String? message) {
    final value = (message ?? '').toLowerCase();
    return value.contains('خطأ') ||
        value.contains('الاتصال') ||
        value.contains('timeout') ||
        value.contains('failed');
  }

  /// ترحيل مفتاح التفعيل القديم إلى مفتاحي الحضور والانصراف (مرة واحدة).
  static Future<void> _migrateLegacy(SharedPreferences prefs) async {
    if (!prefs.containsKey(_legacyEnabledKey)) return;
    final legacy = prefs.getBool(_legacyEnabledKey) ?? false;
    if (!prefs.containsKey(_checkinEnabledKey) &&
        !prefs.containsKey(_checkoutEnabledKey)) {
      await prefs.setBool(_checkinEnabledKey, legacy);
      await prefs.setBool(_checkoutEnabledKey, legacy);
    }
    await prefs.remove(_legacyEnabledKey);
  }

  /// يضمن وجود بيانات الوردية المحفوظة، ويجلبها إن لم تكن موجودة.
  static Future<bool> _ensureSpec(
    SharedPreferences prefs,
    int clientId,
    String employeeNumber,
    String lang,
  ) async {
    return _fetchAndStoreActiveShift(
      prefs,
      clientId,
      employeeNumber,
      lang,
    );
  }

  static Future<bool> _fetchAndStoreActiveShift(
    SharedPreferences prefs,
    int clientId,
    String employeeNumber,
    String lang,
  ) async {
    final shifts = await ApiService.getEmployeeShift(clientId, employeeNumber);
    final shift = _activeShift(shifts);
    final startTime = shift == null ? '' : _startTimeOf(shift);
    if (shift == null || startTime.isEmpty) {
      final apiMessage = ApiService.lastEmployeeShiftMessage;
      lastMessage = _isTransientShiftFailure(apiMessage)
          ? apiMessage
          : Translations.getText('attendance_reminder_no_shift', lang);
      return false;
    }

    final endTime = _endTimeOf(shift);
    final workDays = shift.workDays
        .where((d) => d.isWorkDay && d.dayNumber >= 1 && d.dayNumber <= 7)
        .map((d) {
      return {
        'dayNumber': d.dayNumber,
        'startTime': _firstNonEmpty([d.workStartTime, startTime]),
        'endTime': _firstNonEmpty([d.workEndTime, endTime]),
      };
    }).toList();

    await prefs.setString(
      _specKey,
      jsonEncode({
        'clientId': clientId,
        'employeeNumber': employeeNumber,
        'startTime': startTime,
        'endTime': endTime,
        // الفترة الثانية تُترك فارغة في الورديات ذات الفترة الواحدة
        'secondStartTime': shift.secondStartTime.trim(),
        'secondEndTime': shift.secondEndTime.trim(),
        'workDays': workDays,
        'lang': lang,
      }),
    );
    return true;
  }

  /// يجدول الإشعارات المطلوبة بناءً على الإعدادات المحفوظة.
  /// تُرجع وقت أول تذكير تم جدولته (الأقرب)، أو null.
  static Future<DateTime?> _scheduleFromPrefs(
    SharedPreferences prefs,
    String lang,
  ) async {
    final spec = _readSpec(prefs);
    if (spec == null) return null;

    final startTime = (spec['startTime'] ?? '').toString();
    final endTime = (spec['endTime'] ?? '').toString();
    // الفترة الثانية (اختيارية): توجد فقط في الورديات ذات الفترتين
    final secondStartTime = (spec['secondStartTime'] ?? '').toString().trim();
    final secondEndTime = (spec['secondEndTime'] ?? '').toString().trim();
    final rawWorkDays = spec['workDays'] as List? ?? const [];
    final workDaySpecs = <Map<String, dynamic>>[];
    final legacyWorkDays = <int>[];
    for (final item in rawWorkDays) {
      if (item is Map) {
        workDaySpecs.add(Map<String, dynamic>.from(item));
      } else {
        final dayNumber = int.tryParse('$item');
        if (dayNumber != null) legacyWorkDays.add(dayNumber);
      }
    }
    final workDays = workDaySpecs
        .map((day) => int.tryParse('${day['dayNumber'] ?? ''}'))
        .whereType<int>()
        .where((d) => d >= 1 && d <= 7)
        .toList();
    if (workDays.isEmpty) {
      workDays.addAll(legacyWorkDays.where((d) => d >= 1 && d <= 7));
    }

    final checkin = prefs.getBool(_checkinEnabledKey) ?? false;
    final checkout = prefs.getBool(_checkoutEnabledKey) ?? false;
    final checkinLead = prefs.getInt(_checkinLeadKey) ?? defaultLeadMinutes;
    final checkoutLead = prefs.getInt(_checkoutLeadKey) ?? defaultLeadMinutes;

    // لا نُلغي كل التذكيرات دفعة واحدة؛ فذلك كان يمحو تذكيراً آن وقته أو
    // تأخّر تسليمه من نظام أندرويد قبل ظهوره. بدلاً من ذلك نُلغي فقط النطاقات
    // المعطّلة/التي لا وقت لها، أمّا النطاقات المفعّلة فتُدير إلغاءها بنفسها
    // داخل scheduleAttendanceReminders مع الاحتفاظ بالتذكيرات القريبة جداً.
    final notifier = NotificationService();
    if (!(checkin && startTime.isNotEmpty)) {
      await notifier.cancelReminderRange(
        NotificationService.attendanceReminderBaseId,
      );
    }
    if (!(checkout && endTime.isNotEmpty)) {
      await notifier.cancelReminderRange(
        NotificationService.attendanceCheckoutReminderBaseId,
      );
    }
    if (!(checkin && secondStartTime.isNotEmpty)) {
      await notifier.cancelReminderRange(
        NotificationService.attendanceSecondReminderBaseId,
      );
    }
    if (!(checkout && secondEndTime.isNotEmpty)) {
      await notifier.cancelReminderRange(
        NotificationService.attendanceCheckoutSecondReminderBaseId,
      );
    }

    DateTime? earliest;

    // الفترة الأولى: تذكير بصمة الحضور (قبل بدء الوردية)
    if (checkin && startTime.isNotEmpty) {
      earliest = _earlier(
        earliest,
        await _scheduleOne(
          shiftTime: startTime,
          workDays: workDays,
          workDaySpecs: workDaySpecs,
          perDayTimeKey: 'startTime',
          lead: checkinLead,
          titleKey: 'attendance_reminder_title',
          bodyKey: 'attendance_reminder_body',
          lang: lang,
          baseId: NotificationService.attendanceReminderBaseId,
        ),
      );
    }

    // الفترة الأولى: تذكير بصمة الانصراف (قبل انتهاء الوردية)
    if (checkout && endTime.isNotEmpty) {
      earliest = _earlier(
        earliest,
        await _scheduleOne(
          shiftTime: endTime,
          workDays: workDays,
          workDaySpecs: workDaySpecs,
          perDayTimeKey: 'endTime',
          lead: checkoutLead,
          titleKey: 'attendance_reminder_checkout_title',
          bodyKey: 'attendance_reminder_checkout_body',
          lang: lang,
          baseId: NotificationService.attendanceCheckoutReminderBaseId,
        ),
      );
    }

    // الفترة الثانية (للورديات ذات الفترتين): لا تتوفر أوقات يومية مستقلة
    // لها من الخدمة، لذا تُستخدم أوقات الفترة الثانية على مستوى الوردية.
    if (checkin && secondStartTime.isNotEmpty) {
      earliest = _earlier(
        earliest,
        await _scheduleOne(
          shiftTime: secondStartTime,
          workDays: workDays,
          workDaySpecs: workDaySpecs,
          perDayTimeKey: null,
          lead: checkinLead,
          titleKey: 'attendance_reminder_title',
          bodyKey: 'attendance_reminder_body',
          lang: lang,
          baseId: NotificationService.attendanceSecondReminderBaseId,
        ),
      );
    }

    if (checkout && secondEndTime.isNotEmpty) {
      earliest = _earlier(
        earliest,
        await _scheduleOne(
          shiftTime: secondEndTime,
          workDays: workDays,
          workDaySpecs: workDaySpecs,
          perDayTimeKey: null,
          lead: checkoutLead,
          titleKey: 'attendance_reminder_checkout_title',
          bodyKey: 'attendance_reminder_checkout_body',
          lang: lang,
          baseId: NotificationService.attendanceCheckoutSecondReminderBaseId,
        ),
      );
    }

    return earliest;
  }

  /// يجدول تذكيرات نطاق واحد (حضور/انصراف لفترة واحدة) ويعيد أقرب وقت مجدول.
  ///
  /// [perDayTimeKey] مفتاح وقت اليوم داخل بيانات أيام العمل (`startTime` أو
  /// `endTime`) للفترة الأولى، أو null إن لم تكن هناك أوقات يومية مستقلة.
  static Future<DateTime?> _scheduleOne({
    required String shiftTime,
    required List<int> workDays,
    required List<Map<String, dynamic>> workDaySpecs,
    required String? perDayTimeKey,
    required int lead,
    required String titleKey,
    required String bodyKey,
    required String lang,
    required int baseId,
  }) {
    final title = Translations.getText(titleKey, lang);
    final body = Translations.getText(bodyKey, lang)
        .replaceAll('{minutes}', lead.toString())
        .replaceAll('{time}', _formatTime(shiftTime));

    if (perDayTimeKey == null) {
      return NotificationService().scheduleAttendanceReminders(
        shiftTime: shiftTime,
        workDays: workDays,
        leadMinutes: lead,
        title: title,
        body: body,
        baseId: baseId,
      );
    }

    final timesByDay = <int, String>{};
    final bodiesByDay = <int, String>{};
    for (final day in workDaySpecs) {
      final number = int.tryParse('${day['dayNumber'] ?? ''}');
      if (number == null) continue;
      final dayTime = (day[perDayTimeKey] ?? shiftTime).toString();
      timesByDay[number] = dayTime;
      bodiesByDay[number] = Translations.getText(bodyKey, lang)
          .replaceAll('{minutes}', lead.toString())
          .replaceAll('{time}', _formatTime(dayTime));
    }

    return NotificationService().scheduleAttendanceReminders(
      shiftTime: shiftTime,
      workDays: workDays,
      shiftTimesByDay: timesByDay,
      bodiesByDay: bodiesByDay,
      leadMinutes: lead,
      title: title,
      body: body,
      baseId: baseId,
    );
  }

  static Map<String, dynamic>? _readSpec(SharedPreferences prefs) {
    final raw = prefs.getString(_specKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  /// تُرجع الأقرب زمنياً بين قيمتين (تتجاهل null).
  static DateTime? _earlier(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.isBefore(b) ? a : b;
  }

  static ShiftData? _activeShift(List<ShiftData> shifts) {
    for (final shift in shifts) {
      if (shift.isActive) return shift;
    }
    return null;
  }

  static String _firstNonEmpty(List<String?> values) {
    for (final value in values) {
      final normalized = (value ?? '').trim();
      if (normalized.isNotEmpty) return normalized;
    }
    return '';
  }

  static String _startTimeOf(ShiftData shift) {
    for (final candidate in [shift.defaultStartTime, shift.startTimeLabel]) {
      final value = (candidate ?? '').trim();
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static String _endTimeOf(ShiftData shift) {
    for (final candidate in [shift.defaultEndTime, shift.endTimeLabel]) {
      final value = (candidate ?? '').trim();
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static String _formatTime(String raw) {
    final normalized = _toLatinDigits(raw);
    final match = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(normalized);
    if (match != null) {
      final h = int.parse(match.group(1)!);
      final m = match.group(2)!;
      return '${h.toString().padLeft(2, '0')}:$m';
    }
    return normalized.trim();
  }

  /// تحويل الأرقام العربية-الهندية إلى إنجليزية (للتحليل والعرض)
  static String _toLatinDigits(String input) {
    const arabicDigits = '٠١٢٣٤٥٦٧٨٩';
    const englishDigits = '0123456789';
    var value = input;
    for (int i = 0; i < arabicDigits.length; i++) {
      value = value.replaceAll(arabicDigits[i], englishDigits[i]);
    }
    return value;
  }
}
