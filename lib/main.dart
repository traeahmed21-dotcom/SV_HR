import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'screens/login_screen.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart';
import 'services/notification_service.dart';
import 'services/attendance_reminder_service.dart';
import 'services/language_service.dart';
import 'services/translations.dart';
import 'config/api_config.dart';
import 'theme/app_theme.dart';
import 'models/api_models.dart' as api_models;
import 'screens/app_shell.dart';
import 'package:url_strategy/url_strategy.dart';
import 'widgets/app_update_gate.dart';

const AudioSessionOptions _walkieAudioSessionOptions =
    AudioSessionOptions.communication(
  android: AndroidAudioSessionConfiguration(
    audioMode: AndroidAudioMode.inCommunication,
    manageAudioFocus: true,
    focusMode: AndroidAudioFocusMode.gain,
    streamType: AndroidAudioStreamType.voiceCall,
    usageType: AndroidAudioAttributesUsageType.voiceCommunication,
    contentType: AndroidAudioAttributesContentType.speech,
    forceAudioRouting: true,
  ),
);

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

  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    if (kDebugMode) print('❌ خطأ غير معالج: $error');
    return false;
  };

  // تحسين تجربة الويب: إزالة # من الروابط
  if (kIsWeb) {
    setPathUrlStrategy();
  }

  // التحقق من وجود جلسة مسجلة مسبقاً (Remember Me) — قراءة محلية سريعة فقط.
  // نغلّفها بـ try/catch حتى لا يمنع أي فشل غير متوقع (نادر) الوصول إلى runApp،
  // لأن أي استثناء قبل runApp يعني عدم ظهور أي إطار إطلاقاً.
  api_models.EmployeeData? savedUser;
  try {
    final prefs = await SharedPreferences.getInstance();
    final bool isLoggedIn = prefs.getBool('is_logged_in') ?? false;
    final String? userDataJson = prefs.getString('user_data');
    if (isLoggedIn && userDataJson != null) {
      final Map<String, dynamic> userMap = json.decode(userDataJson);
      savedUser = api_models.EmployeeData.fromJson(userMap);
    }
  } catch (e) {
    if (kDebugMode) print('❌ خطأ في تحميل بيانات المستخدم المحفوظة: $e');
  }

  // عرض الواجهة فوراً قبل أي عمل شبكي أو انتظار لأذونات النظام.
  // مهم: كان كود سابق يُنتظر فيه الاتصال بالشبكة (ApiConfig + جلب الوردية)
  // ونافذة أذونات الإشعارات قبل runApp، فيتجاوز زمن الإقلاع مهلة نظام iOS
  // (~20 ثانية) فيقتل التطبيق، ويظهر للمستخدم أنه "يفتح ثم يُغلق فوراً".
  runApp(MyApp(savedUser: savedUser));

  // مهام التهيئة البطيئة تُنفّذ بعد عرض أول إطار حتى لا تعطّل الإقلاع
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _bootstrapServices();
  });
}

/// تهيئة الخدمات التي تعتمد على الشبكة أو تنتظر رد المستخدم على نافذة الأذونات.
/// تُنفّذ بعد عرض أول إطار حتى لا تُعطّل الإقلاع أو تتجاوز مهلة نظام iOS.
Future<void> _bootstrapServices() async {
  // تهيئة محرك الصوت/المكالمات — مع مهلة أمان حتى لا تتعلّق أبداً
  try {
    await LiveKitClient.initialize(
      initialAudioSessionOptions: _walkieAudioSessionOptions,
    ).timeout(const Duration(seconds: 5));
    await AudioManager.instance
        .setSpeakerOutputPreferred(true, force: true)
        .timeout(const Duration(seconds: 5));
  } catch (e) {
    if (kDebugMode) print('⚠️ فشل تهيئة محرك الصوت: $e');
  }

  // تهيئة خدمة الإشعارات (تنتظر موافقة المستخدم على نافذة الأذونات على iOS)
  try {
    await NotificationService().initialize();
  } catch (_) {}

  // تهيئة ApiConfig وجلب الرابط المحول
  try {
    await ApiConfig.initialize();
  } catch (_) {}

  // إعادة جدولة تذكيرات موعد البصمة (تتصل بالشبكة لجلب الوردية النشطة)
  try {
    await AttendanceReminderService.rescheduleFromStored();
  } catch (_) {}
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
