import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:smart_vision/models/employee.dart';
import 'package:smart_vision/screens/profile_screen.dart';
import 'package:smart_vision/services/language_service.dart';

/// تغليف يحاكي بنية التطبيق الحقيقية (LanguageService + MaterialApp + builder).
Widget _wrap(Widget child) {
  return ChangeNotifierProvider<LanguageService>(
    create: (_) => LanguageService(),
    child: Consumer<LanguageService>(
      builder: (context, languageService, _) => MaterialApp(
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('ar', 'SA'), Locale('en', 'US')],
        locale: languageService.currentLocale,
        builder: (context, inner) {
          final media = MediaQuery.of(context);
          final clamped = media.textScaler.scale(1.0).clamp(1.0, 1.15);
          return MediaQuery(
            data: media.copyWith(textScaler: TextScaler.linear(clamped)),
            child: Directionality(
              textDirection: languageService.currentDirection,
              child: inner!,
            ),
          );
        },
        home: child,
      ),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('فتح نافذة الدقائق المخصصة وإغلاقها لا يسبب خطأ إطار العمل',
      (tester) async {
    final employee = Employee(
      id: '1',
      name: 'Test User',
      email: 't@t.com',
      position: 'pos',
      department: '',
      phone: '',
      employeeNumber: '1001',
      hireDate: DateTime(2026, 1, 1),
      salary: 0,
    );

    tester.view.physicalSize = const Size(1200, 4200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrap(ProfileScreen(employee: employee, clientId: 1)),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // فتح قائمة اختيار مدة إشعار الحضور
    final leadButtons = find.byType(TextButton);
    expect(leadButtons, findsWidgets);
    await tester.ensureVisible(leadButtons.first);
    await tester.tap(leadButtons.first);
    await tester.pumpAndSettle();

    // اختيار "مخصص..."
    final tiles = find.byType(ListTile);
    expect(tiles, findsWidgets);
    await tester.tap(tiles.last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(AlertDialog), findsOneWidget,
        reason: 'نافذة إدخال الدقائق المخصصة يجب أن تكون مفتوحة');

    // الإغلاق والتحقق من عدم استخدام متحكم النص بعد إتلافه
    await tester.tap(find.text('موافق'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
