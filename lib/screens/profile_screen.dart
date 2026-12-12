import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/employee.dart';
import '../services/attendance_reminder_service.dart';
import '../services/language_service.dart';
import '../services/notification_service.dart';
import '../services/translations.dart';
import '../widgets/custom_card.dart';
import 'about_us_screen.dart';
import 'contact_us_screen.dart';
import 'privacy_policy_screen.dart';
import 'terms_conditions_screen.dart';
import 'login_screen.dart';
import 'employee_full_info_screen.dart';
import 'change_password_screen.dart';

class ProfileScreen extends StatefulWidget {
  final Employee employee;
  final int clientId;

  const ProfileScreen({
    super.key,
    required this.employee,
    required this.clientId,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with WidgetsBindingObserver {
  bool _reminderBusy = false;
  bool _loadingReminderState = false;
  bool _checkinEnabled = false;
  bool _checkoutEnabled = false;
  int _checkinLead = AttendanceReminderService.defaultLeadMinutes;
  int _checkoutLead = AttendanceReminderService.defaultLeadMinutes;
  DateTime? _reminderNextAt;
  String? _reminderStatusMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadReminderState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadReminderState();
    }
  }

  Future<void> _loadReminderState() async {
    if (_loadingReminderState) return;
    _loadingReminderState = true;
    try {
      final lang = Provider.of<LanguageService>(context, listen: false)
          .currentLocale
          .languageCode;
      final checkin = await AttendanceReminderService.isCheckinEnabled();
      final checkout = await AttendanceReminderService.isCheckoutEnabled();
      final checkinLead = await AttendanceReminderService.checkinLeadMinutes();
      final checkoutLead =
          await AttendanceReminderService.checkoutLeadMinutes();
      DateTime? nextAt;
      String? statusMessage;
      if (checkin || checkout) {
        final refreshed = await AttendanceReminderService.updateSettings(
          clientId: widget.clientId,
          employeeNumber: widget.employee.employeeNumber,
          lang: lang,
        );
        if (refreshed) {
          nextAt = await AttendanceReminderService.nextScheduledAt();
        } else {
          statusMessage = AttendanceReminderService.lastMessage;
        }
      }
      if (!mounted) return;
      setState(() {
        _checkinEnabled = checkin;
        _checkoutEnabled = checkout;
        _checkinLead = checkinLead;
        _checkoutLead = checkoutLead;
        _reminderNextAt = nextAt;
        _reminderStatusMessage = statusMessage;
      });
    } finally {
      _loadingReminderState = false;
    }
  }

  /// تفعيل/إيقاف إشعار الحضور أو الانصراف (مفتاحان منفصلان).
  Future<void> _toggleReminder({
    required bool isCheckin,
    required bool value,
  }) async {
    if (_reminderBusy) return;
    final languageService =
        Provider.of<LanguageService>(context, listen: false);
    final lang = languageService.isArabic ? 'ar' : 'en';
    setState(() => _reminderBusy = true);

    if (value) {
      final granted =
          await NotificationService().requestNotificationPermissions();
      if (!granted) {
        if (!mounted) return;
        setState(() => _reminderBusy = false);
        _showSnack(
          Translations.getText('attendance_reminder_permission_denied', lang),
          isError: true,
        );
        return;
      }
    }

    final ok = await AttendanceReminderService.updateSettings(
      clientId: widget.clientId,
      employeeNumber: widget.employee.employeeNumber,
      lang: lang,
      checkinEnabled: isCheckin ? value : null,
      checkoutEnabled: isCheckin ? null : value,
    );
    final nextAt =
        ok ? await AttendanceReminderService.nextScheduledAt() : null;

    if (!mounted) return;
    setState(() {
      if (ok) {
        if (isCheckin) {
          _checkinEnabled = value;
        } else {
          _checkoutEnabled = value;
        }
      }
      _reminderBusy = false;
      _reminderNextAt = nextAt;
      _reminderStatusMessage =
          ok ? null : AttendanceReminderService.lastMessage;
    });

    _showSnack(
      ok
          ? Translations.getText(
              value
                  ? 'attendance_reminder_enabled_success'
                  : 'attendance_reminder_disabled_success',
              lang,
            )
          : (AttendanceReminderService.lastMessage ??
              Translations.getText('attendance_reminder_failed', lang)),
      isError: !ok,
    );
  }

  /// تغيير مدة ظهور الإشعار (بالدقائق) للحضور أو الانصراف ثم إعادة الجدولة.
  Future<void> _changeLeadMinutes({
    required bool isCheckin,
    required int minutes,
  }) async {
    if (_reminderBusy) return;
    final languageService =
        Provider.of<LanguageService>(context, listen: false);
    final lang = languageService.isArabic ? 'ar' : 'en';
    setState(() => _reminderBusy = true);

    final ok = await AttendanceReminderService.updateSettings(
      clientId: widget.clientId,
      employeeNumber: widget.employee.employeeNumber,
      lang: lang,
      checkinLead: isCheckin ? minutes : null,
      checkoutLead: isCheckin ? null : minutes,
    );
    final nextAt =
        ok ? await AttendanceReminderService.nextScheduledAt() : null;

    if (!mounted) return;
    setState(() {
      if (ok) {
        if (isCheckin) {
          _checkinLead = minutes;
        } else {
          _checkoutLead = minutes;
        }
      }
      _reminderBusy = false;
      _reminderNextAt = nextAt;
      _reminderStatusMessage =
          ok ? null : AttendanceReminderService.lastMessage;
    });

    if (!ok) {
      _showSnack(
        AttendanceReminderService.lastMessage ??
            Translations.getText('attendance_reminder_failed', lang),
        isError: true,
      );
    }
  }

  /// فتح نافذة اختيار مدة الإشعار: قائمة جاهزة أو رقم مخصص.
  Future<void> _pickLeadMinutes({required bool isCheckin}) async {
    final languageService =
        Provider.of<LanguageService>(context, listen: false);
    final lang = languageService.isArabic ? 'ar' : 'en';
    final current = isCheckin ? _checkinLead : _checkoutLead;

    final result = await showModalBottomSheet<Object>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    Translations.getText(
                        'attendance_reminder_lead_picker_title', lang),
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    ...AttendanceReminderService.leadPresetMinutes.map(
                      (m) => ListTile(
                        title: Text(Translations.getText(
                                'attendance_reminder_before_minutes', lang)
                            .replaceAll('{minutes}', m.toString())),
                        trailing: m == current
                            ? Icon(Icons.check, color: scheme.primary)
                            : null,
                        onTap: () => Navigator.pop(ctx, m),
                      ),
                    ),
                    ListTile(
                      title: Text(Translations.getText(
                          'attendance_reminder_lead_custom', lang)),
                      trailing: !AttendanceReminderService.leadPresetMinutes
                              .contains(current)
                          ? Icon(Icons.check, color: scheme.primary)
                          : null,
                      onTap: () => Navigator.pop(ctx, 'custom'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );

    if (result == null) return;

    int? minutes;
    if (result is int) {
      minutes = result;
    } else if (result == 'custom') {
      minutes = await _promptCustomLead(lang, current);
    }
    if (minutes == null) return;

    await _changeLeadMinutes(isCheckin: isCheckin, minutes: minutes);
  }

  /// نافذة إدخال عدد دقائق مخصص مع التحقق من الصحة.
  ///
  /// يملك عنصر الحالة [_CustomLeadDialog] متحكم النص الخاص به ويُتلفه في
  /// [State.dispose] أي بعد إزالة النافذة بالكامل. أما إتلاف المتحكم مباشرة
  /// بعد إغلاق النافذة فيسبّب استخدامه بعد إتلافه، لأن الإغلاق يبدأ حركة
  /// الخروج بينما لا يزال [TextField] موجوداً في الشجرة.
  Future<int?> _promptCustomLead(String lang, int current) {
    return showDialog<int>(
      context: context,
      builder: (_) => _CustomLeadDialog(lang: lang, initialMinutes: current),
    );
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? scheme.error : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final languageService = Provider.of<LanguageService>(context);
    final isRTL = languageService.isArabic;
    final lang = languageService.isArabic ? 'ar' : 'en';
    return Directionality(
      textDirection: isRTL ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        appBar: AppBar(
          title: Text(Translations.getText('profile', lang)),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              // Profile Header
              _buildProfileHeader(context),
              const SizedBox(height: 24),

              // Profile Details
              _buildProfileDetails(context),
              const SizedBox(height: 24),

              // Actions
              _buildActions(context),
              const SizedBox(height: 24),
              _buildAppInfo(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfileHeader(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [scheme.primary, scheme.secondary],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 10,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 30,
            backgroundColor: scheme.onPrimary.withValues(alpha: 0.2),
            child: Icon(
              Icons.person,
              size: 35,
              color: scheme.onPrimary,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.employee.name,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.employee.position,
                  style: TextStyle(
                    fontSize: 16,
                    color: Colors.white.withValues(alpha: 0.8),
                  ),
                ),
                const SizedBox(height: 4),
                if (widget.employee.department.isNotEmpty)
                  Text(
                    widget.employee.department,
                    style: TextStyle(
                      fontSize: 14,
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProfileDetails(BuildContext context) {
    final languageService =
        Provider.of<LanguageService>(context, listen: false);
    final lang = languageService.isArabic ? 'ar' : 'en';

    return CustomCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            Translations.getText('personal_information', lang),
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 20),
          _buildDetailRow(Translations.getText('employee_number', lang),
              widget.employee.employeeNumber, Icons.badge),
          _buildDetailRow(Translations.getText('email', lang),
              widget.employee.email, Icons.email),
          _buildDetailRow(Translations.getText('phone_number', lang),
              widget.employee.phone, Icons.phone),
          _buildDetailRow(
              Translations.getText('hire_date', lang),
              widget.employee.hireDate.toString().substring(0, 10),
              Icons.calendar_today),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              icon,
              color: scheme.onPrimaryContainer,
              size: 20,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style:
                      TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActions(BuildContext context) {
    final languageService =
        Provider.of<LanguageService>(context, listen: false);
    final lang = languageService.isArabic ? 'ar' : 'en';

    return CustomCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            Translations.getText('settings', lang),
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 20),
          _buildActionTile(
            Translations.getText('language', lang),
            Icons.language,
            () {
              _showLanguagePicker(context);
            },
          ),
          _buildReminderSection(context),
          _buildActionTile(
            Translations.getText('user_information', lang),
            Icons.person,
            () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => EmployeeFullInfoScreen(
                    clientId: widget.clientId,
                    email: widget.employee.email,
                  ),
                ),
              );
            },
          ),
          _buildActionTile(
            Translations.getText('change_password', lang),
            Icons.lock,
            () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => ChangePasswordScreen(
                    email: widget.employee.email,
                    clientId: widget.clientId,
                  ),
                ),
              );
            },
          ),
          _buildActionTile(
            Translations.getText('logout', lang),
            Icons.logout,
            () {
              _handleLogout(context);
            },
            isDestructive: true,
          ),
        ],
      ),
    );
  }

  Widget _buildAppInfo(BuildContext context) {
    final languageService =
        Provider.of<LanguageService>(context, listen: false);
    final lang = languageService.isArabic ? 'ar' : 'en';
    final scheme = Theme.of(context).colorScheme;

    return CustomCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            Translations.getText('app_info', lang),
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 20),
          _buildActionTile(
            Translations.getText('about_us', lang),
            Icons.info_outline,
            () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AboutUsScreen()),
              );
            },
          ),
          _buildActionTile(
            Translations.getText('privacy_policy', lang),
            Icons.privacy_tip_outlined,
            () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PrivacyPolicyScreen()),
              );
            },
          ),
          _buildActionTile(
            Translations.getText('terms_conditions', lang),
            Icons.description_outlined,
            () {
              Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const TermsConditionsScreen()),
              );
            },
          ),
          _buildActionTile(
            Translations.getText('contact_us', lang),
            Icons.support_agent_outlined,
            () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ContactUsScreen()),
              );
            },
          ),
          const SizedBox(height: 8),
          FutureBuilder<PackageInfo>(
            future: PackageInfo.fromPlatform(),
            builder: (context, snapshot) {
              final version = snapshot.hasData
                  ? (() {
                      final v = snapshot.data!.version;
                      final b = snapshot.data!.buildNumber.trim();
                      return b.isEmpty ? v : '$v+$b';
                    })()
                  : '-';
              return Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.system_update_alt,
                        color: scheme.onPrimaryContainer,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        Translations.getText('app_version', lang),
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                    Text(
                      version,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildActionTile(String title, IconData icon, VoidCallback onTap,
      {bool isDestructive = false}) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color:
              isDestructive ? scheme.errorContainer : scheme.primaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(
          icon,
          color: isDestructive
              ? scheme.onErrorContainer
              : scheme.onPrimaryContainer,
          size: 20,
        ),
      ),
      title: Text(
        title,
        style: TextStyle(
          color: isDestructive ? scheme.error : scheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
      ),
      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
      onTap: onTap,
    );
  }

  Widget _buildReminderSection(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lang = Provider.of<LanguageService>(context, listen: false).isArabic
        ? 'ar'
        : 'en';
    final nextAt = _reminderNextAt;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.notifications_active_outlined,
                  color: scheme.onPrimaryContainer,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  Translations.getText('attendance_reminder_setting', lang),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _buildReminderRow(
            context,
            label: Translations.getText(
                'attendance_reminder_checkin_setting', lang),
            icon: Icons.login,
            enabled: _checkinEnabled,
            minutes: _checkinLead,
            onToggle: (v) => _toggleReminder(isCheckin: true, value: v),
            onEditLead: () => _pickLeadMinutes(isCheckin: true),
          ),
          _buildReminderRow(
            context,
            label: Translations.getText(
                'attendance_reminder_checkout_setting', lang),
            icon: Icons.logout,
            enabled: _checkoutEnabled,
            minutes: _checkoutLead,
            onToggle: (v) => _toggleReminder(isCheckin: false, value: v),
            onEditLead: () => _pickLeadMinutes(isCheckin: false),
          ),
          if (nextAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
              child: Text(
                Translations.getText('attendance_reminder_next_at', lang)
                    .replaceAll('{time}', _formatNextAt(nextAt)),
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              ),
            ),
          if (nextAt == null && _reminderStatusMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
              child: Text(
                _reminderStatusMessage!,
                style: TextStyle(fontSize: 13, color: scheme.error),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildReminderRow(
    BuildContext context, {
    required String label,
    required IconData icon,
    required bool enabled,
    required int minutes,
    required ValueChanged<bool> onToggle,
    required VoidCallback onEditLead,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final lang = Provider.of<LanguageService>(context, listen: false).isArabic
        ? 'ar'
        : 'en';
    return Row(
      children: [
        Icon(icon, size: 18, color: scheme.onSurfaceVariant),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w500),
          ),
        ),
        TextButton(
          onPressed: _reminderBusy ? null : onEditLead,
          child: Text(
            Translations.getText('attendance_reminder_before_minutes', lang)
                .replaceAll('{minutes}', minutes.toString()),
            style: TextStyle(
              color: scheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Switch(
          value: enabled,
          activeThumbColor: scheme.primary,
          onChanged: _reminderBusy ? null : onToggle,
        ),
      ],
    );
  }

  String _formatNextAt(DateTime nextAt) {
    final local = nextAt.toLocal();
    final lang = Provider.of<LanguageService>(context, listen: false)
        .currentLocale
        .languageCode;
    final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final meridiem = lang == 'ar'
        ? (local.hour < 12 ? 'ص' : 'م')
        : (local.hour < 12 ? 'AM' : 'PM');
    return '${local.year}/${local.month.toString().padLeft(2, '0')}/'
        '${local.day.toString().padLeft(2, '0')} '
        '$hour12:${local.minute.toString().padLeft(2, '0')} $meridiem';
  }

  void _showLanguagePicker(BuildContext context) {
    final languageService =
        Provider.of<LanguageService>(context, listen: false);
    final langCode = languageService.currentLocale.languageCode;
    final lang = languageService.isArabic ? 'ar' : 'en';

    showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(Translations.getText('select_language', lang)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: LanguageService.supportedLanguages.map((l) {
              final code = l['code'] as String;
              final country = l['country'] as String;
              final nativeName = l['nativeName'] as String;

              return RadioListTile<String>(
                value: code,
                groupValue: langCode,
                title: Text(nativeName),
                onChanged: (value) async {
                  if (value == null) return;
                  await languageService.changeLanguage(code, country);
                  if (context.mounted) {
                    Navigator.of(context).pop();
                  }
                },
              );
            }).toList(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(Translations.getText('cancel', lang)),
            ),
          ],
        );
      },
    );
  }

  void _handleLogout(BuildContext context) {
    final languageService =
        Provider.of<LanguageService>(context, listen: false);
    final lang = languageService.isArabic ? 'ar' : 'en';

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(Translations.getText('logout_confirmation', lang)),
        content: Text(Translations.getText('logout_confirm_message', lang)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(Translations.getText('cancel', lang)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(context);

              // مسح الجلسة والتوجيه إلى صفحة تسجيل الدخول
              final prefs = await SharedPreferences.getInstance();
              await prefs.remove('user_data');
              await prefs.setBool('is_logged_in', false);

              if (context.mounted) {
                Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
                  MaterialPageRoute(builder: (context) => const LoginScreen()),
                  (route) => false,
                );
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: Text(Translations.getText('logout', lang)),
          ),
        ],
      ),
    );
  }
}

/// نافذة إدخال عدد الدقائق قبل الموعد (قيمة مخصصة).
///
/// متحكم النص يُنشأ ويُتلف داخل هذا العنصر حتى لا يُستخدم بعد إتلافه أثناء
/// حركة خروج النافذة.
class _CustomLeadDialog extends StatefulWidget {
  const _CustomLeadDialog({required this.lang, required this.initialMinutes});

  final String lang;
  final int initialMinutes;

  @override
  State<_CustomLeadDialog> createState() => _CustomLeadDialogState();
}

class _CustomLeadDialogState extends State<_CustomLeadDialog> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialMinutes.toString());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = int.tryParse(_toLatinDigits(_controller.text.trim()));
    if (parsed == null ||
        parsed < AttendanceReminderService.minLeadMinutes ||
        parsed > AttendanceReminderService.maxLeadMinutes) {
      setState(() {
        _error = Translations.getText(
                'attendance_reminder_lead_invalid', widget.lang)
            .replaceAll(
                '{min}', AttendanceReminderService.minLeadMinutes.toString())
            .replaceAll(
                '{max}', AttendanceReminderService.maxLeadMinutes.toString());
      });
      return;
    }
    Navigator.pop(context, parsed);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(Translations.getText(
          'attendance_reminder_lead_custom_title', widget.lang)),
      content: TextField(
        controller: _controller,
        keyboardType: TextInputType.number,
        autofocus: true,
        decoration: InputDecoration(
          hintText:
              '${AttendanceReminderService.minLeadMinutes} - ${AttendanceReminderService.maxLeadMinutes}',
          errorText: _error,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(Translations.getText('cancel', widget.lang)),
        ),
        ElevatedButton(
          onPressed: _submit,
          child: Text(Translations.getText('ok', widget.lang)),
        ),
      ],
    );
  }
}

/// تحويل الأرقام العربية-الهندية إلى إنجليزية (لدعم الإدخال العربي)
String _toLatinDigits(String input) {
  const arabicDigits = '٠١٢٣٤٥٦٧٨٩';
  const englishDigits = '0123456789';
  var value = input;
  for (int i = 0; i < arabicDigits.length; i++) {
    value = value.replaceAll(arabicDigits[i], englishDigits[i]);
  }
  return value;
}
