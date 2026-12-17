import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'screens/login_screen.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'services/notification_service.dart';
import 'services/api_service.dart';
import 'services/attendance_reminder_service.dart';
import 'services/language_service.dart';
import 'services/translations.dart';
import 'config/api_config.dart';
import 'theme/app_theme.dart';
import 'models/api_models.dart' as api_models;
import 'screens/app_shell.dart';
import 'package:url_strategy/url_strategy.dart';
import 'widgets/app_update_gate.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // ملاحظة مهمة (إصلاح تعطل الإقلاع على أجهزة iPhone):
  // لا نُهيّئ أي خدمة تعتمد على الشبكة أو على أجهزة النظام (الصوت/المكالمات)
  // قبل عرض أول إطار. سابقاً كانت تهيئة محرك الصوت (LiveKit / AudioManager)
  // تُنتظر قبل runApp، وقد "تتعلّق" أحياناً على بعض أجهزة iOS (عندما يحجز
  // تطبيق آخر جلسة الصوت، أو مع بعض أجهزة البلوتوث، أو عند وجود مكالمة)،
  // فلا يُرسم أول إطار خلال مهلة نظام iOS (~20 ثانية)، فيقتل النظام التطبيق
  // ويظهر للمستخدم أنه "يفتح ثم يُغلق فوراً". لذلك نؤجّل كل التهيئة البطيئة
  // إلى _bootstrapServices() بعد عرض أول إطار.

  // في نسخة الإصدار (release) يُخفي Flutter تفاصيل الأخطاء ويُظهر شاشة رمادية
  // فارغة، فيبدو للمستخدم أن التطبيق "لا يفتح". نجعل الخطأ يظهر برسالة واضحة.
  ErrorWidget.builder =
      (FlutterErrorDetails details) => _buildErrorScreen(details);

  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    LaunchDiagnostics.log('FlutterError: ${details.exception}');
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    LaunchDiagnostics.log('Unhandled Dart error: $error\n$stack');
    return false;
  };

  try {
    // تشخيص: سجل الإقلاع يُكتب في مجلد ملفات التطبيق، ويمكن فتحه من تطبيق
    // "الملفات" على الآيفون (On My iPhone → SV HR → flutter_launch_log.txt).
    await LaunchDiagnostics.init();
    await LaunchDiagnostics.log('main(): started');
    await LaunchDiagnostics.log('release=$kReleaseMode debug=$kDebugMode');

    // تحسين تجربة الويب: إزالة # من الروابط
    if (kIsWeb) {
      setPathUrlStrategy();
    }

    // التحقق من وجود جلسة مسجلة مسبقاً (Remember Me) — قراءة محلية سريعة فقط.
    // نغلّفها بـ try/catch حتى لا يمنع أي فشل غير متوقع (نادر) الوصول إلى runApp،
    // لأن أي استثناء قبل runApp يعني عدم ظهور أي إطار إطلاقاً.
    await LaunchDiagnostics.log('reading saved session...');
    api_models.EmployeeData? savedUser;
    try {
      final prefs = await SharedPreferences.getInstance();
      final bool isLoggedIn = prefs.getBool('is_logged_in') ?? false;
      final String? userDataJson = prefs.getString('user_data');
      if (isLoggedIn && userDataJson != null) {
        final Map<String, dynamic> userMap = json.decode(userDataJson);
        savedUser = api_models.EmployeeData.fromJson(userMap);
      }
      await LaunchDiagnostics.log('saved session loaded (loggedIn=$isLoggedIn)');
    } catch (e) {
      await LaunchDiagnostics.log('saved session error: $e');
    }

    // عرض الواجهة فوراً قبل أي عمل شبكي أو انتظار لأذونات النظام.
    // مهم: كان كود سابق يُنتظر فيه الاتصال بالشبكة (ApiConfig + جلب الوردية)
    // ونافذة أذونات الإشعارات قبل runApp، فيتجاوز زمن الإقلاع مهلة نظام iOS
    // (~20 ثانية) فيقتل التطبيق، ويظهر للمستخدم أنه "يفتح ثم يُغلق فوراً".
    await LaunchDiagnostics.log('calling runApp()');
    runApp(MyApp(savedUser: savedUser));
    await LaunchDiagnostics.log('runApp() called');

    // مهام التهيئة البطيئة تُنفّذ بعد عرض أول إطار حتى لا تعطّل الإقلاع
    WidgetsBinding.instance.addPostFrameCallback((_) {
      LaunchDiagnostics.log('first frame rendered');
      _bootstrapServices(savedUser);
    });
  } catch (e, stack) {
    // أي فشل غير متوقع قبل/أثناء runApp: نسجّله ونعرض رسالة واضحة بدل شاشة فارغة.
    await LaunchDiagnostics.log('FATAL error in main(): $e\n$stack');
    runApp(_buildErrorApp('$e'));
  }
}

/// سجل تشخيص الإقلاع: يكتب ملفاً نصياً في مجلد Documents الخاص بالتطبيق حتى
/// يمكن فتحه من تطبيق "الملفات" على الآيفون بدون كمبيوتر أو Xcode.
class LaunchDiagnostics {
  static File? _file;

  static Future<void> init() async {
    try {
      final dir = await getApplicationDocumentsDirectory()
          .timeout(const Duration(seconds: 5));
      final file = File('${dir.path}/flutter_launch_log.txt');
      if (!await file.exists()) {
        await file.create(recursive: true);
      }
      _file = file;
    } catch (_) {
      // التشخيص اختياري: أي فشل هنا يجب ألا يمنع إقلاع التطبيق.
      _file = null;
    }
  }

  static Future<void> log(String message) async {
    final line = '[${DateTime.now().toIso8601String()}] $message\n';
    if (kDebugMode) {
      // ignore: avoid_print
      print('[Launch] $message');
    }
    try {
      await _file?.writeAsString(line, mode: FileMode.append, flush: true);
    } catch (_) {}
  }
}

/// شاشة خطأ واضحة تظهر حتى في نسخة الإصدار بدل الشاشة الرمادية الفارغة.
Widget _buildErrorScreen(FlutterErrorDetails details) {
  return Directionality(
    textDirection: TextDirection.rtl,
    child: Material(
      color: const Color(0xFF7F1D1D),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'حدث خطأ في التطبيق',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'سبب المشكلة (أرسل هذه الرسالة للدعم):',
                  style: TextStyle(color: Colors.white70, fontSize: 14),
                ),
                const SizedBox(height: 8),
                SelectableText(
                  details.exceptionAsString(),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _buildErrorApp(String message) {
  return Directionality(
    textDirection: TextDirection.rtl,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFF7F1D1D),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              child: Text(
                'تعذّر تشغيل التطبيق:\n\n$message',
                style: const TextStyle(color: Colors.white, fontSize: 15),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// تهيئة الخدمات التي تعتمد على الشبكة أو تنتظر رد المستخدم على نافذة الأذونات.
/// تُنفّذ بعد عرض أول إطار حتى لا تُعطّل الإقلاع أو تتجاوز مهلة نظام iOS.
Future<void> _bootstrapServices(api_models.EmployeeData? savedUser) async {
  // تهيئة خدمة الإشعارات (تنتظر موافقة المستخدم على نافذة الأذونات على iOS)
  try {
    await LaunchDiagnostics.log('bootstrap: notifications...');
    await NotificationService().initialize();
    await LaunchDiagnostics.log('bootstrap: notifications OK');
  } catch (e) {
    await LaunchDiagnostics.log('bootstrap: notifications FAILED: $e');
  }

  // تهيئة ApiConfig وجلب الرابط المحول
  try {
    await LaunchDiagnostics.log('bootstrap: api config...');
    await ApiConfig.initialize();
    await LaunchDiagnostics.log('bootstrap: api config OK');
  } catch (e) {
    await LaunchDiagnostics.log('bootstrap: api config FAILED: $e');
  }

  // عند فتح التطبيق بجلسة محفوظة ("تذكرني") لا تحدث عملية تسجيل دخول جديدة،
  // لذلك نُبلّغ السيرفر بها هنا حتى يزيد عدد مرات الدخول ويحدّث آخر دخول للجهاز.
  if (savedUser != null) {
    try {
      await LaunchDiagnostics.log('bootstrap: record device login...');
      final prefs = await SharedPreferences.getInstance();
      final deviceUUID = prefs.getString('device_uuid');
      if (deviceUUID != null && deviceUUID.trim().isNotEmpty) {
        await ApiService.recordEmployeeMobileDeviceLogin(
          savedUser.clientID,
          employeeId: savedUser.employeeID,
          macAddress: deviceUUID,
        );
        await LaunchDiagnostics.log('bootstrap: record device login OK');
      } else {
        await LaunchDiagnostics.log('bootstrap: no device_uuid, skipped');
      }
    } catch (e) {
      await LaunchDiagnostics.log('bootstrap: record device login FAILED: $e');
    }
  }

  // إعادة جدولة تذكيرات موعد البصمة (تتصل بالشبكة لجلب الوردية النشطة)
  try {
    await LaunchDiagnostics.log('bootstrap: attendance reminders...');
    await AttendanceReminderService.rescheduleFromStored();
    await LaunchDiagnostics.log('bootstrap: attendance reminders OK');
  } catch (e) {
    await LaunchDiagnostics.log('bootstrap: attendance reminders FAILED: $e');
  }
}

class MyApp extends StatelessWidget {
  final api_models.EmployeeData? savedUser;

  const MyApp({super.key, this.savedUser});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (context) => LanguageService(),
      child: Consumer<LanguageService>(
        builder: (context, languageService, child) {
          return MaterialApp(
            title: Translations.getText(
              'app_name',
              languageService.currentLocale.languageCode,
            ),
            debugShowCheckedModeBanner: false,

            // دعم اللغات المحلية
            localizationsDelegates: [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: const [
              Locale('ar', 'SA'), // العربية - السعودية
              Locale('en', 'US'), // الإنجليزية - الولايات المتحدة
            ],
            locale: languageService.currentLocale,

            // دعم الاتجاه من اليمين إلى اليسار
            builder: (context, child) {
              final media = MediaQuery.of(context);
              final currentScale = media.textScaler.scale(1.0);
              final clamped = currentScale.clamp(1.0, 1.15);
              return MediaQuery(
                data: media.copyWith(textScaler: TextScaler.linear(clamped)),
                child: Directionality(
                  textDirection: languageService.currentDirection,
                  child: child!,
                ),
              );
            },

            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: ThemeMode.system,

            home: AppUpdateGate(
              child: savedUser != null
                  ? AppShell(
                      employeeNumber: savedUser!.employeeNumber,
                      employeeData: savedUser!,
                    )
                  : const LoginScreen(),
            ),
          );
        },
      ),
    );
  }
}
