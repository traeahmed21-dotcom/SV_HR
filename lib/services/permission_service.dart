import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:provider/provider.dart';
import 'language_service.dart';
import 'translations.dart';

class PermissionService {
  // هل يحتاج النظام إلى إذن تخزين للوصول إلى المرفقات؟
  // أندرويد 10 (API 29) وما بعده لا يحتاج أي إذن تخزين، لأن اختيار المرفقات
  // يتم عبر منتقي النظام (Storage Access Framework) الذي يمنح الوصول للملف
  // المختار فقط، والحفظ والفتح يتمان داخل مجلدات التطبيق الخاصة عبر
  // FileProvider. لذلك لا نطلب READ_MEDIA_IMAGES / READ_MEDIA_VIDEO ولا
  // MANAGE_EXTERNAL_STORAGE، التزاماً بسياسة جوجل بلاي.
  static Future<bool> _isStoragePermissionNeeded() async {
    try {
      if (!Platform.isAndroid) {
        return false;
      }
      final androidInfo = await DeviceInfoPlugin().androidInfo;
      return androidInfo.version.sdkInt < 29;
    } catch (e) {
      print('خطأ في تحديد إصدار أندرويد: $e');
      return false;
    }
  }

  // طلب أذونات التخزين
  static Future<bool> requestStoragePermission(BuildContext context) async {
    try {
      // أندرويد 10+ لا يحتاج أي إذن تخزين (منتقي النظام + مجلدات التطبيق)
      if (!await _isStoragePermissionNeeded()) {
        return true;
      }

      // طلب إذن التخزين على أندرويد 9 وأقدم
      final storageStatus = await ph.Permission.storage.request();

      if (storageStatus.isGranted) {
        return true;
      }

      // إذا لم يتم منح الإذن، عرض رسالة للمستخدم
      if (context.mounted) {
        final lang = Provider.of<LanguageService>(context, listen: false)
            .currentLocale
            .languageCode;
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return AlertDialog(
              title: Text(Translations.getText('permission_required_title', lang)),
              content: Text(
                Translations.getText('permission_storage_content', lang),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(Translations.getText('cancel', lang)),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    ph.openAppSettings();
                  },
                  child: Text(Translations.getText('app_settings', lang)),
                ),
              ],
            );
          },
        );
      }

      return false;
    } catch (e) {
      print('خطأ في طلب إذن التخزين: $e');
      return false;
    }
  }

  // طلب جميع الأذونات المطلوبة لفتح وتنزيل المرفقات
  static Future<bool> requestAllPermissions(BuildContext context) async {
    try {
      return await requestStoragePermission(context);
    } catch (e) {
      print('خطأ في طلب الأذونات: $e');
      return false;
    }
  }

  // عرض رسالة خطأ للأذونات
  static void showPermissionError(BuildContext context, String message) {
    final lang = Provider.of<LanguageService>(context, listen: false)
        .currentLocale
        .languageCode;
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text(Translations.getText('permission_error_title', lang)),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(Translations.getText('cancel', lang)),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                ph.openAppSettings();
              },
              child: Text(Translations.getText('app_settings', lang)),
            ),
          ],
        );
      },
    );
  }
}
