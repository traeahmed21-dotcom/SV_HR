import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/api_service.dart';
import '../services/language_service.dart';
import '../services/translations.dart';
import '../theme/app_semantic_colors.dart';
import '../widgets/responsive_center.dart';
import '../widgets/custom_card.dart';
import '../widgets/scale_down_text.dart';

class AdminDashboardScreen extends StatefulWidget {
  final int clientId;

  const AdminDashboardScreen({
    super.key,
    required this.clientId,
  });

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen>
    with SingleTickerProviderStateMixin {
  bool _loading = false;
  String? _errorMessage;

  int _days = 30;
  int _residencyDays = 30;
  int _contractDays = 30;
  int _documentDays = 30;
  List<Map<String, dynamic>> _identities = [];
  List<Map<String, dynamic>> _contracts = [];
  List<Map<String, dynamic>> _documents = [];
  Map<String, dynamic> _summary = {};

  late TabController _tabController;
  int _activeTabIndex = 0;

  String _t(String key) {
    final lang = context.read<LanguageService>().currentLocale.languageCode;
    return Translations.getText(key, lang);
  }

  int _asInt(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString()) ?? 0;
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        setState(() => _activeTabIndex = _tabController.index);
      }
    });
    _load();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    final resp = await ApiService.getAdminDashboardOverview(
      widget.clientId,
      days: _days,
    );
    if (!mounted) return;

    final ok = resp['Success'] == true;
    if (!ok) {
      setState(() {
        _loading = false;
        _errorMessage = resp['Message']?.toString().trim().isNotEmpty == true
            ? resp['Message'].toString()
            : _t('unexpected_error');
      });
      return;
    }

    final data = resp['Data'];
    final map = data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};

    List<Map<String, dynamic>> toList(dynamic v) {
      if (v is List) {
        return v
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
      return <Map<String, dynamic>>[];
    }

    setState(() {
      _days = _asInt(resp['Days']) > 0 ? _asInt(resp['Days']) : _days;
      _residencyDays = _asInt(resp['ResidencyDays']) > 0
          ? _asInt(resp['ResidencyDays'])
          : _days;
      _contractDays = _asInt(resp['ContractDays']) > 0
          ? _asInt(resp['ContractDays'])
          : _days;
      _documentDays = _asInt(resp['DocumentDays']) > 0
          ? _asInt(resp['DocumentDays'])
          : _days;
      _identities = toList(map['Identities']);
      _contracts = toList(map['Contracts']);
      _documents = toList(map['Documents']);
      _summary = resp['Summary'] is Map
          ? Map<String, dynamic>.from(resp['Summary'])
          : {};
      _loading = false;
    });
  }

  Color _statusColor(String status) {
    final scheme = Theme.of(context).colorScheme;
    final semantic = Theme.of(context).extension<AppSemanticColors>();
    switch (status) {
      case 'expired':
        return scheme.error;
      case 'urgent':
        return semantic?.warning ?? scheme.tertiary;
      default:
        return semantic?.info ?? scheme.primary;
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'expired':
        return _t('expired');
      case 'urgent':
        return _t('status_urgent');
      default:
        return _t('expiring_soon');
    }
  }

  /// عتبة التنبيه الخاصة بالتبويب النشط (تُقرأ من إعدادات العميل).
  int _daysForActiveTab() {
    switch (_activeTabIndex) {
      case 1:
        return _contractDays;
      case 2:
        return _documentDays;
      default:
        return _residencyDays;
    }
  }

  String _docTypeLabel(Map<String, dynamic> item) {
    final type = (item['DocumentType'] ?? '').toString();
    switch (type) {
      case 'national_id':
        return _t('national_id_expiry');
      case 'passport':
        return _t('passport_expiry');
      case 'health_card':
        return _t('health_card_expiry');
      case 'contract':
        return _t('contract_end_date');
      default:
        final name = (item['DocumentName'] ?? '').toString().trim();
        if (name.isNotEmpty) return name;
        if (type.trim().isEmpty) return _t('documents');
        return type;
    }
  }

  String _daysLabel(int remaining) {
    final lang = _lang;
    if (remaining < 0) {
      return Translations.getTextWithParams(
          'expired_days_ago', lang, {'days': remaining.abs().toString()});
    }
    return Translations.getTextWithParams(
        'days_remaining_fmt', lang, {'days': remaining.toString()});
  }

  String get _lang =>
      context.read<LanguageService>().currentLocale.languageCode;

  void _onKpiTap(int tabIndex) {
    _tabController.animateTo(tabIndex);
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<LanguageService>().currentLocale.languageCode;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          Translations.getText('admin_dashboard_title', lang),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        bottom: TabBar(
          controller: _tabController,
          labelColor: scheme.onPrimary,
          unselectedLabelColor: scheme.onPrimary.withValues(alpha: 0.6),
          labelStyle:
              const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          unselectedLabelStyle:
              const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          indicatorColor: scheme.onPrimary,
          indicatorSize: TabBarIndicatorSize.tab,
          indicatorWeight: 3,
          tabs: [
            Tab(text: Translations.getText('tab_identities', lang)),
            Tab(text: Translations.getText('tab_contracts', lang)),
            Tab(text: Translations.getText('tab_documents', lang)),
          ],
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ResponsiveCenter(
          child: _buildBody(lang),
        ),
      ),
    );
  }

  Widget _buildBody(String lang) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_errorMessage != null) {
      return _buildErrorState();
    }

    return Column(
      children: [
        _buildSummaryCard(lang),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildList(_identities, lang),
              _buildList(_contracts, lang),
              _buildList(_documents, lang),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildErrorState() {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 60),
        Icon(Icons.cloud_off_rounded, size: 56, color: scheme.error),
        const SizedBox(height: 16),
        Text(
          _errorMessage ?? _t('unexpected_error'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 16),
        Center(
          child: FilledButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(_t('retry')),
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryCard(String lang) {
    final scheme = Theme.of(context).colorScheme;

    final expiredIdentities = _asInt(_summary['ExpiredIdentities']);
    final totalIdentities = _asInt(_summary['TotalIdentities']);
    final expiredContracts = _asInt(_summary['ExpiredContracts']);
    final totalContracts = _asInt(_summary['TotalContracts']);
    final expiredDocuments = _asInt(_summary['ExpiredDocuments']);
    final totalDocuments = _asInt(_summary['TotalDocuments']);

    final tiles = <Widget>[
      _KpiTile(
        label: Translations.getText('kpi_identities', lang),
        value: totalIdentities,
        expired: expiredIdentities,
        icon: Icons.badge_outlined,
        tone: scheme.primary,
        selected: _activeTabIndex == 0,
        onTap: () => _onKpiTap(0),
      ),
      _KpiTile(
        label: Translations.getText('kpi_contracts', lang),
        value: totalContracts,
        expired: expiredContracts,
        icon: Icons.description_outlined,
        tone: scheme.tertiary,
        selected: _activeTabIndex == 1,
        onTap: () => _onKpiTap(1),
      ),
      _KpiTile(
        label: Translations.getText('kpi_documents', lang),
        value: totalDocuments,
        expired: expiredDocuments,
        icon: Icons.folder_copy_outlined,
        tone: scheme.secondary,
        selected: _activeTabIndex == 2,
        onTap: () => _onKpiTap(2),
      ),
      _KpiTile(
        label: Translations.getText('kpi_expired', lang),
        value: expiredIdentities + expiredContracts + expiredDocuments,
        expired: 0,
        icon: Icons.report_gmailerrorred_outlined,
        tone: scheme.error,
        selected: false,
        onTap: null,
      ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  Translations.getText('admin_dashboard_subtitle', lang),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  Translations.getTextWithParams(
                      'within_days', lang, {'days': _daysForActiveTab().toString()}),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: scheme.onSurfaceVariant,
                      ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final columns = w < 420 ? 2 : 4;
              return GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: columns,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: columns == 2 ? 1.55 : 1.05,
                children: tiles,
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildList(List<Map<String, dynamic>> items, String lang) {
    if (items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 40),
          Icon(
            Icons.verified_outlined,
            size: 56,
            color: Theme.of(context).extension<AppSemanticColors>()?.success ??
                Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 16),
          Text(
            Translations.getText('none_expiring_items', lang),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ],
      );
    }

    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, index) => _buildItemCard(items[index]),
    );
  }

  Widget _buildItemCard(Map<String, dynamic> item) {
    final scheme = Theme.of(context).colorScheme;
    final status = (item['Status'] ?? 'soon').toString();
    final statusColor = _statusColor(status);
    final remaining = _asInt(item['DaysRemaining']);

    final title = (item['EmployeeName'] ?? '').toString().trim();
    final isDocument = title.isEmpty;
    final displayTitle = isDocument
        ? ((item['DocumentName'] ?? '').toString().trim().isEmpty
            ? _t('documents')
            : item['DocumentName'].toString())
        : title;

    final subtitleParts = <String>[];
    if (!isDocument) {
      final dept = (item['DepartmentName'] ?? '').toString().trim();
      if (dept.isNotEmpty) subtitleParts.add(dept);
      final empNo = (item['EmployeeNumber'] ?? '').toString().trim();
      if (empNo.isNotEmpty) {
        subtitleParts.add('${_t('employee_number_short')}: $empNo');
      }
    }
    final subtitle = subtitleParts.join(' • ');

    final startDate = (item['StartDate'] ?? '').toString().trim();
    final expiryDate = (item['ExpiryDate'] ?? '').toString().trim();

    return CustomCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      borderRadius: 18,
      enableHover: false,
      gloss: false,
      boxShadow: const [],
      color: scheme.surfaceContainerLow,
      border: BorderSide(
        color: statusColor.withValues(alpha: 0.35),
        width: 1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  isDocument
                      ? Icons.folder_copy_outlined
                      : Icons.person_outline_rounded,
                  color: statusColor,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: scheme.onSurface,
                            height: 1.2,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _docTypeLabel(item),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _statusPill(status, statusColor),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 32,
                    child: IconButton.filledTonal(
                      onPressed: () => _openRenewDialog(item),
                      iconSize: 18,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      style: IconButton.styleFrom(
                        backgroundColor: statusColor.withValues(alpha: 0.14),
                        foregroundColor: statusColor,
                      ),
                      icon: const Icon(Icons.autorenew_rounded),
                      tooltip: _t('renew'),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (startDate.isNotEmpty)
                _metaChip(
                  icon: Icons.play_circle_outline_rounded,
                  label: '${_t('start_date')}: $startDate',
                  color: scheme.onSurfaceVariant,
                ),
              if (expiryDate.isNotEmpty)
                _metaChip(
                  icon: Icons.event_busy_outlined,
                  label: '${_t('end_date')}: $expiryDate',
                  color: statusColor,
                ),
              _metaChip(
                icon: remaining < 0
                    ? Icons.timer_off_outlined
                    : Icons.timer_outlined,
                label: _daysLabel(remaining),
                color: statusColor,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openRenewDialog(Map<String, dynamic> item) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _RenewDialog(
        item: item,
        t: _t,
        lang: _lang,
        clientId: widget.clientId,
      ),
    );

    if (result == true && mounted) {
      _load();
    }
  }

  Widget _statusPill(String status, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        _statusLabel(status),
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _metaChip({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: scheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

class _KpiTile extends StatelessWidget {
  final String label;
  final int value;
  final int expired;
  final IconData icon;
  final Color tone;
  final bool selected;
  final VoidCallback? onTap;

  const _KpiTile({
    required this.label,
    required this.value,
    required this.expired,
    required this.icon,
    required this.tone,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selectedBg = selected
        ? (isDark
            ? scheme.primaryContainer.withValues(alpha: 0.35)
            : scheme.primary.withValues(alpha: 0.10))
        : scheme.surfaceContainerLow;
    final selectedBorder =
        selected ? scheme.primary : tone.withValues(alpha: 0.28);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: selectedBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selectedBorder,
              width: selected ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: tone.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, size: 18, color: tone),
                  ),
                  const Spacer(),
                  if (expired > 0)
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: scheme.error.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$expired',
                        style: TextStyle(
                          color: scheme.error,
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '$value',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: scheme.onSurface,
                    ),
              ),
              const SizedBox(height: 2),
              ScaleDownText(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RenewDialog extends StatefulWidget {
  final Map<String, dynamic> item;
  final String Function(String) t;
  final String lang;
  final int clientId;

  const _RenewDialog({
    required this.item,
    required this.t,
    required this.lang,
    required this.clientId,
  });

  @override
  State<_RenewDialog> createState() => _RenewDialogState();
}

class _RenewDialogState extends State<_RenewDialog> {
  late DateTime _startDate;
  late DateTime _endDate;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    final expiryStr = (widget.item['ExpiryDate'] ?? '').toString();
    DateTime parsed;
    if (expiryStr.isNotEmpty) {
      final tryParse = DateTime.tryParse(expiryStr);
      parsed = tryParse ?? DateTime.now();
    } else {
      parsed = DateTime.now();
    }
    _startDate = parsed;
    _endDate = parsed.add(const Duration(days: 365));
  }

  String _formatDate(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  Future<void> _pickDate(bool isStart) async {
    final initial = isStart ? _startDate : _endDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        _startDate = picked;
        if (_endDate.isBefore(_startDate)) {
          _endDate = _startDate.add(const Duration(days: 365));
        }
      } else {
        _endDate = picked;
      }
    });
  }

  void _applyDuration(int days) {
    setState(() {
      _endDate = _startDate.add(Duration(days: days));
    });
  }

  Future<void> _submit() async {
    if (_endDate.isBefore(_startDate)) {
      _showMessage(widget.t('renewal_error'));
      return;
    }

    setState(() => _submitting = true);

    final title = (widget.item['EmployeeName'] ?? '').toString().trim();
    final isDocument = title.isEmpty;
    final type = (widget.item['DocumentType'] ?? '').toString();
    final id = widget.item['Id'] is int
        ? widget.item['Id'] as int
        : int.tryParse((widget.item['Id'] ?? '0').toString()) ?? 0;

    final resp = await ApiService.renewExpiryItem(
      widget.clientId,
      type: isDocument ? 'document' : type,
      id: id,
      startDate: _formatDate(_startDate),
      endDate: _formatDate(_endDate),
    );

    if (!mounted) return;
    setState(() => _submitting = false);

    if (resp['Success'] == true) {
      Navigator.of(context).pop(true);
    } else {
      _showMessage(resp['Message']?.toString() ?? widget.t('renewal_error'));
    }
  }

  void _showMessage(String msg) {
    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: scheme.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = (widget.item['EmployeeName'] ?? '').toString().trim();
    final isDocument = title.isEmpty;
    final displayTitle = isDocument
        ? ((widget.item['DocumentName'] ?? '').toString().trim().isEmpty
            ? widget.t('documents')
            : widget.item['DocumentName'].toString())
        : title;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.autorenew_rounded, color: scheme.primary, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.t('renew'),
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              displayTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 16),
            _dateField(
              label: widget.t('start_date'),
              date: _startDate,
              onTap: () => _pickDate(true),
              scheme: scheme,
            ),
            const SizedBox(height: 12),
            _dateField(
              label: widget.t('end_date'),
              date: _endDate,
              onTap: () => _pickDate(false),
              scheme: scheme,
            ),
            const SizedBox(height: 16),
            Text(
              widget.t('select_duration'),
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: scheme.onSurface,
                  ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _durationChip(90),
                _durationChip(180),
                _durationChip(270),
                _durationChip(365),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: _submitting
                        ? null
                        : () => Navigator.of(context).pop(false),
                    child: Text(widget.t('cancel')),
                  ),
                ),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _submitting ? null : _submit,
                    icon: _submitting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_rounded),
                    label: Text(widget.t('confirm_renewal')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _dateField({
    required String label,
    required DateTime date,
    required VoidCallback onTap,
    required ColorScheme scheme,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
          suffixIcon: const Icon(Icons.calendar_today_outlined),
        ),
        child: Text(
          _formatDate(date),
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _durationChip(int days) {
    final scheme = Theme.of(context).colorScheme;
    final isSelected = _endDate.difference(_startDate).inDays == days;
    final textKey = days == 90
        ? 'days_90'
        : days == 180
            ? 'days_180'
            : days == 270
                ? 'days_270'
                : 'days_365';
    return ChoiceChip(
      label: Text(widget.t(textKey)),
      selected: isSelected,
      onSelected: (_) => _applyDuration(days),
      selectedColor: scheme.primary.withValues(alpha: 0.18),
      labelStyle: TextStyle(
        fontWeight: FontWeight.w800,
        color: isSelected ? scheme.primary : scheme.onSurfaceVariant,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    );
  }
}
