import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:http/retry.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../services/api_service.dart';
import '../services/language_service.dart';
import '../services/translations.dart';
import '../theme/app_semantic_colors.dart';
import '../widgets/responsive_center.dart';

/// خريطة بصمات الموظفين — تحاكي صفحة الموقع AttendanceMap.aspx
/// تعرض مواقع المقرات (مع دائرة نطاقها) وأماكن البصمات الفعلية للموظفين.
class AttendanceMapScreen extends StatefulWidget {
  final int clientId;

  const AttendanceMapScreen({
    super.key,
    required this.clientId,
  });

  @override
  State<AttendanceMapScreen> createState() => _AttendanceMapScreenState();
}

class _AttendanceMapScreenState extends State<AttendanceMapScreen> {
  final MapController _mapController = MapController();

  /// مزوّد مربعات الخريطة مع إعادة المحاولة عند فشل الاتصال.
  ///
  /// مزوّد flutter_map الافتراضي يعيد المحاولة فقط عند رمز الحالة 503، ولا
  /// يعيد المحاولة عند أخطاء الشبكة (ClientException/SocketException) — وهي
  /// السبب الشائع لظهور الخريطة بخلفية رمادية عند أول تحميل. لذلك نمرّر عميلاً
  /// يعيد المحاولة عند أي خطأ اتصال.
  final NetworkTileProvider _tileProvider = NetworkTileProvider(
    httpClient: RetryClient(
      http.Client(),
      retries: 3,
      whenError: (_, __) => true,
      delay: (attempt) => Duration(milliseconds: 300 * (attempt + 1)),
    ),
  );

  bool _loading = false;
  String? _errorMessage;

  DateTime _fromDate = DateTime.now();
  DateTime _toDate = DateTime.now();

  List<Map<String, dynamic>> _sites = [];
  List<Map<String, dynamic>> _punches = [];
  List<Map<String, dynamic>> _present = [];
  Map<String, dynamic> _summary = {};

  bool _hasFittedOnce = false;
  bool _mapReady = false;
  CameraFit? _cameraFit;
  LatLng? _focusedPoint;
  bool _showSiteRadius = false;
  bool _showFocusRing = true;

  /// الحد الأقصى لتكبير طبقة الخرائط (OpenStreetMap حتى 19).
  /// أي تكبير أعلى من ذلك يمنع flutter_map من رسم مربعات الخريطة فتظهر خلفية رمادية.
  static const double _tileMaxZoom = 19;

  /// سقف تكبير «ضبط العرض» حتى لا يتم التركيز المفرط على نطاق صغير جداً،
  /// ولتبقى الشوارع والمعالم واضحة عند فتح الخريطة.
  static const double _fitMaxZoom = 17;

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

  double _asDouble(dynamic v) {
    if (v == null) return 0;
    if (v is double) return v;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  String _formatDate(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _mapController.dispose();
    _tileProvider.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    final resp = await ApiService.getAttendanceMap(
      widget.clientId,
      from: _formatDate(_fromDate),
      to: _formatDate(_toDate),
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
      _sites = toList(resp['Sites']);
      _punches = toList(resp['Punches']);
      _present = toList(resp['Present']);
      _summary = resp;
      _loading = false;
      _hasFittedOnce = false;
      _focusedPoint = null;
    });

    // إطار العرض المحسوب من البيانات الجديدة (يُمرَّر كضبط ابتدائي للخريطة).
    _cameraFit = _buildCameraFit();

    // الضبط الابتدائي عند فتح الصفحة يتم عبر MapOptions.initialCameraFit وليس
    // هنا: استدعاء fitCamera داخل post-frame قبل أول تصميم يتعارض مع حدث تغيّر
    // المقاس (nonRotatedSizeChange) الذي يُبثّ في post-frame أيضاً بكاميرا قديمة
    // فيُهجر/يُلغي المربعات المحمّلة فتبقى الخلفية رمادية حتى التحريك.
    // أما عند تحديث البيانات بعد أن صارت الخريطة مهيّأة، نُعيد الضبط يدوياً.
    if (_mapReady) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _fitBoundsIfPossible();
      });
    }
  }

  /// يُستدعى عند جاهزية الخريطة لأول مرة.
  ///
  /// الضبط الأول يتم عبر [MapOptions.initialCameraFit]، لذلك نكتفي هنا بتعليم
  /// أن الخريطة صارت مهيّأة لاستخدام الضبط اليدوي عند تحديث البيانات لاحقاً.
  void _handleMapReady() {
    _mapReady = true;
  }

  /// كل النقاط القابلة للعرض (المواقع + البصمات).
  List<LatLng> _collectPoints() {
    final points = <LatLng>[];
    for (final s in _sites) {
      final lat = _asDouble(s['Lat']);
      final lng = _asDouble(s['Lng']);
      if (lat != 0 || lng != 0) points.add(LatLng(lat, lng));
    }
    for (final p in _punches) {
      final lat = _asDouble(p['Lat']);
      final lng = _asDouble(p['Lng']);
      if (lat != 0 || lng != 0) points.add(LatLng(lat, lng));
    }
    return points;
  }

  /// إطار عرض يضم كل النقاط مع سقف تكبير آمن.
  CameraFit? _buildCameraFit() {
    final points = _collectPoints();
    if (points.isEmpty) return null;
    return CameraFit.coordinates(
      coordinates: points,
      padding: const EdgeInsets.all(48),
      maxZoom: _fitMaxZoom,
    );
  }

  /// يضبط الكاميرا لتعرض كل المواقع والبصمات.
  ///
  /// يتم تنفيذ الضبط مباشرة إن كانت الخريطة جاهزة، وإلا يُعاد المحاولة بعد
  /// اكتمال الإطار التالي (لأن الكاميرا لا تكون مهيأة إلا بعد بناء الخريطة).
  void _fitBoundsIfPossible({bool force = false}) {
    if (_hasFittedOnce && !force) return;

    final fit = _buildCameraFit();
    if (fit == null) return;

    if (_applyFit(fit)) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _applyFit(fit);
    });
  }

  bool _applyFit(CameraFit fit) {
    try {
      _mapController.fitCamera(fit);
      // إجبار تحميل المربعات: في flutter_map 7 لا يُصدر fitCamera حدث تحميل
      // إذا لم يتغيّر الموضع فعلياً (center+zoom متطابقان مع الحالي)، فتبقى
      // الخلفية رمادية حتى يحدث تحريك يدوي. لذا نُزحزح التكبير بمقدار ضئيل
      // جداً لتوليد حدث تحميل، ثم نعيد الضبط للحالة الصحيحة.
      final cam = _mapController.camera;
      _mapController.move(cam.center, cam.zoom + 0.0001);
      _hasFittedOnce = true;
      return true;
    } catch (_) {
      // الخريطة غير مهيأة بعد
      return false;
    }
  }

  Future<void> _pickDate(bool isFrom) async {
    final initial = isFrom ? _fromDate : _toDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() {
      if (isFrom) {
        _fromDate = picked;
        if (_toDate.isBefore(_fromDate)) _toDate = _fromDate;
      } else {
        _toDate = picked;
        if (_toDate.isBefore(_fromDate)) _fromDate = _toDate;
      }
    });
  }

  Color _siteColor() => Theme.of(context).colorScheme.primary;

  Color _insideColor() =>
      Theme.of(context).extension<AppSemanticColors>()?.success ??
      const Color(0xFF16A34A);

  Color _outsideColor() => Theme.of(context).colorScheme.error;

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<LanguageService>().currentLocale.languageCode;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          Translations.getText('attendance_map_title', lang),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: _t('refresh'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ResponsiveCenter(
        child: Column(
          children: [
            _buildFilterBar(scheme),
            _buildStatsRow(scheme),
            Expanded(child: _buildMapArea(scheme)),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterBar(ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Expanded(
            child: _dateField(
              label: _t('from_date'),
              date: _fromDate,
              onTap: () => _pickDate(true),
              scheme: scheme,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _dateField(
              label: _t('to_date'),
              date: _toDate,
              onTap: () => _pickDate(false),
              scheme: scheme,
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            height: 52,
            child: FilledButton(
              onPressed: _loading ? null : _load,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(Icons.search_rounded),
            ),
          ),
        ],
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
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          border: const OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
          suffixIcon: const Icon(Icons.calendar_today_outlined, size: 18),
          suffixIconConstraints:
              const BoxConstraints(minWidth: 34, minHeight: 34),
        ),
        child: Text(
          _formatDate(date),
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _buildStatsRow(ColorScheme scheme) {
    final locations = _asInt(_summary['LocationsCount']);
    final present = _asInt(_summary['PresentCount']);
    final inside = _asInt(_summary['InsideCount']);
    final outside = _asInt(_summary['OutsideCount']);

    final chips = <Widget>[
      _statChip(_t('map_locations_count'), locations, scheme.primary,
          Icons.location_city_rounded),
      _statChip(_t('map_present_count'), present, scheme.secondary,
          Icons.groups_2_rounded),
      _statChip(_t('map_inside_count'), inside, _insideColor(),
          Icons.check_circle_rounded),
      _statChip(_t('map_outside_count'), outside, _outsideColor(),
          Icons.error_rounded),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: chips,
      ),
    );
  }

  Widget _statChip(String label, int value, Color color, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            '$value',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w900,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMapArea(ColorScheme scheme) {
    if (_errorMessage != null) {
      return _buildErrorState();
    }

    if (_loading && _sites.isEmpty && _punches.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_sites.isEmpty && _punches.isEmpty) {
      return _buildEmptyState();
    }

    return Stack(
      children: [
        Positioned.fill(child: _buildMap(scheme)),
        Positioned(
          left: 16,
          right: 16,
          bottom: 12,
          child: _buildMapLegend(scheme),
        ),
        Positioned(
          right: 12,
          top: 12,
          child: Column(
            children: [
              _mapButton(
                icon: Icons.my_location_rounded,
                onTap: () => _fitBoundsIfPossible(force: true),
                tooltip: _t('map_fit_bounds'),
              ),
              const SizedBox(height: 8),
              _mapButton(
                icon: Icons.people_alt_rounded,
                onTap: _openPresentSheet,
                tooltip: _t('map_present_employees'),
              ),
            ],
          ),
        ),
        Positioned(
          left: 12,
          top: 12,
          child: _mapOverlayToggles(scheme),
        ),
      ],
    );
  }

  /// مفاتيح إظهار/إخفاء طبقات الخريطة (نطاق المقر وحلقة تركيز الموظف).
  Widget _mapOverlayToggles(ColorScheme scheme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _mapToggleChip(
          icon: Icons.radar_rounded,
          label: _t('map_site_radius'),
          value: _showSiteRadius,
          onChanged: (v) => setState(() => _showSiteRadius = v),
          scheme: scheme,
        ),
        const SizedBox(height: 8),
        _mapToggleChip(
          icon: Icons.center_focus_strong_rounded,
          label: _t('map_focus_ring'),
          value: _showFocusRing,
          onChanged: (v) => setState(() => _showFocusRing = v),
          scheme: scheme,
        ),
      ],
    );
  }

  Widget _mapToggleChip({
    required IconData icon,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
    required ColorScheme scheme,
  }) {
    return Material(
      color: scheme.surface,
      elevation: 2,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: _siteColor()),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(width: 4),
            Switch(
              value: value,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }

  Widget _mapButton({
    required IconData icon,
    required VoidCallback onTap,
    required String tooltip,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      elevation: 2,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Tooltip(
          message: tooltip,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Icon(icon, size: 20, color: scheme.primary),
          ),
        ),
      ),
    );
  }

  Widget _buildMap(ColorScheme scheme) {
    final siteColor = _siteColor();
    final insideColor = _insideColor();
    final outsideColor = _outsideColor();

    final circles = <CircleMarker>[];
    if (_showSiteRadius) {
      for (final s in _sites) {
        final lat = _asDouble(s['Lat']);
        final lng = _asDouble(s['Lng']);
        final radius = _asDouble(s['Radius']);
        if (lat == 0 && lng == 0) continue;
        circles.add(
          CircleMarker(
            point: LatLng(lat, lng),
            radius: radius <= 0 ? 100 : radius,
            useRadiusInMeter: true,
            color: siteColor.withValues(alpha: 0.12),
            borderColor: siteColor.withValues(alpha: 0.6),
            borderStrokeWidth: 1.5,
          ),
        );
      }
    }

    final markers = <Marker>[];

    // markers المواقع
    for (final s in _sites) {
      final lat = _asDouble(s['Lat']);
      final lng = _asDouble(s['Lng']);
      if (lat == 0 && lng == 0) continue;
      final name = (s['Name'] ?? '').toString();
      final count = _asInt(s['Count']);
      markers.add(
        Marker(
          point: LatLng(lat, lng),
          width: 44,
          height: 44,
          alignment: Alignment.center,
          child: GestureDetector(
            onTap: () => _showSiteInfo(name, count),
            child: Tooltip(
              message: count > 0 ? '$name ($count)' : name,
              child: Container(
                decoration: BoxDecoration(
                  color: scheme.surface,
                  shape: BoxShape.circle,
                  border: Border.all(color: siteColor, width: 2),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.2),
                      blurRadius: 4,
                    ),
                  ],
                ),
                child: Icon(
                  Icons.business_rounded,
                  color: siteColor,
                  size: 22,
                ),
              ),
            ),
          ),
        ),
      );
    }

    // markers البصمات
    for (final p in _punches) {
      final lat = _asDouble(p['Lat']);
      final lng = _asDouble(p['Lng']);
      if (lat == 0 && lng == 0) continue;
      final outside = p['Outside'] == true;
      final color = outside ? outsideColor : insideColor;
      final name = (p['Name'] ?? '').toString();
      final time = (p['Time'] ?? '').toString();
      final siteName = (p['SiteName'] ?? '').toString();
      markers.add(
        Marker(
          point: LatLng(lat, lng),
          width: 26,
          height: 26,
          alignment: Alignment.center,
          child: GestureDetector(
            onTap: () => _showPunchInfo(name, time, outside, siteName),
            child: Container(
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 3,
                  ),
                ],
              ),
              child: Icon(
                outside ? Icons.close_rounded : Icons.check_rounded,
                color: Colors.white,
                size: 13,
              ),
            ),
          ),
        ),
      );
    }

    final initialCenter = _sites.isNotEmpty
        ? LatLng(_asDouble(_sites.first['Lat']), _asDouble(_sites.first['Lng']))
        : (_punches.isNotEmpty
            ? LatLng(_asDouble(_punches.first['Lat']),
                _asDouble(_punches.first['Lng']))
            : const LatLng(24.7136, 46.6753));

    return FlutterMap(
      mapController: _mapController,
      options: MapOptions(
        initialCenter: initialCenter,
        initialZoom: 12,
        minZoom: 3,
        // يجب ألا يتجاوز تكبير الكاميرا تكبير طبقة المربعات، وإلا تظهر خلفية رمادية.
        maxZoom: _tileMaxZoom,
        // الضبط الابتدائي عبر initialCameraFit لتفادي مشكلة عدم تحميل المربعات
        // عند أول بناء للخريطة (استدعاء fitCamera في post-frame يتعارض مع حدث
        // تغيّر المقاس nonRotatedSizeChange فيُلغي المربعات المحمّلة).
        initialCameraFit: _cameraFit,
        onMapReady: _handleMapReady,
      ),
      children: [
        TileLayer(
          // المسار الموحّد لخدمة OpenStreetMap. استخدام النطاقات الفرعية ({s})
          // أصبح مهملاً لدى OSM وقد يعيد أخطاءً فيفشل تحميل المربعات وتظهر
          // خلفية رمادية، لذلك نعتمد النطاق الرئيسي مباشرة.
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          // يجب أن يطابق معرّف الحزمة الفعلي للتطبيق (applicationId).
          userAgentPackageName: 'com.perfectsolutions.mtzhr',
          tileProvider: _tileProvider,
          maxZoom: _tileMaxZoom,
          // تشخيص أي فشل في تحميل مربعات الخريطة (شبكة/سياسة الخادم).
          errorTileCallback: (tile, error, stackTrace) {
            debugPrint(
              '[AttendanceMap] tile ${tile.coordinates.z}/${tile.coordinates.x}'
              '/${tile.coordinates.y} failed: $error',
            );
          },
        ),
        if (circles.isNotEmpty) CircleLayer(circles: circles),
        MarkerLayer(markers: markers),
        if (_focusedPoint != null && _showFocusRing)
          MarkerLayer(markers: [_buildFocusedMarker(_focusedPoint!)]),
      ],
    );
  }

  /// حلقة تركيز ثابتة تُظهر الموضع الذي رُكّز عليه المستخدم.
  Marker _buildFocusedMarker(LatLng point) {
    final scheme = Theme.of(context).colorScheme;
    return Marker(
      point: point,
      width: 60,
      height: 60,
      alignment: Alignment.center,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: scheme.primary,
                width: 3,
              ),
              color: scheme.primary.withValues(alpha: 0.15),
            ),
          ),
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: scheme.primary,
              boxShadow: [
                BoxShadow(
                  color: scheme.primary.withValues(alpha: 0.5),
                  blurRadius: 6,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMapLegend(ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 6,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _legendItem(_siteColor(), _t('map_legend_site')),
          const SizedBox(width: 14),
          _legendItem(_insideColor(), _t('map_legend_inside')),
          const SizedBox(width: 14),
          _legendItem(_outsideColor(), _t('map_legend_outside')),
        ],
      ),
    );
  }

  Widget _legendItem(Color color, String label) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
        ),
      ],
    );
  }

  void _showSiteInfo(String name, int count) {
    _showInfoSheet(
      icon: Icons.business_rounded,
      color: _siteColor(),
      title: name,
      lines: ['${_t('map_present_count')}: $count'],
    );
  }

  void _showPunchInfo(
      String name, String time, bool outside, String siteName) {
    final color = outside ? _outsideColor() : _insideColor();
    final lines = <String>[];
    if (time.isNotEmpty) lines.add(time);
    if (outside) {
      lines.add(_t('map_outside_site'));
    } else if (siteName.isNotEmpty) {
      lines.add(siteName);
    } else {
      lines.add(_t('map_inside_site'));
    }
    _showInfoSheet(
      icon: outside ? Icons.close_rounded : Icons.check_rounded,
      color: color,
      title: name,
      lines: lines,
    );
  }

  void _showInfoSheet({
    required IconData icon,
    required Color color,
    required String title,
    required List<String> lines,
  }) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title.isEmpty ? _t('employee') : title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    ...lines.map(
                      (l) => Text(
                        l,
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// إرجاع إحداثيات بصمة الموظف الحاضر إن وُجدت.
  /// يتم أولاً محاولة قراءة الإحداثيات مباشرة من عنصر الحاضر،
  /// وإن لم تكن متوفرة يتم البحث عنها في قائمة البصمات مطابقةً بالاسم/الرقم.
  LatLng? _pointForPresent(Map<String, dynamic> item) {
    final lat = _asDouble(item['Lat'] ?? item['Latitude']);
    final lng = _asDouble(item['Lng'] ?? item['Longitude']);
    if (lat != 0 || lng != 0) {
      return LatLng(lat, lng);
    }

    final name = (item['Name'] ?? '').toString().trim().toLowerCase();
    final number = (item['Number'] ?? '').toString().trim().toLowerCase();

    for (final p in _punches) {
      final pName = (p['Name'] ?? '').toString().trim().toLowerCase();
      final pNumber = (p['Number'] ?? '').toString().trim().toLowerCase();
      final match = (name.isNotEmpty && pName == name) ||
          (number.isNotEmpty && pNumber == number);
      if (!match) continue;
      final pLat = _asDouble(p['Lat']);
      final pLng = _asDouble(p['Lng']);
      if (pLat != 0 || pLng != 0) {
        return LatLng(pLat, pLng);
      }
    }
    return null;
  }

  /// تركيز الخريطة على مكان بصمة الموظف المختار من قائمة الحاضرين.
  void _focusOnPresent(Map<String, dynamic> item) {
    final point = _pointForPresent(item);
    if (point == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_t('map_no_gps_for_employee'))),
      );
      return;
    }
    Navigator.of(context).pop();
    setState(() => _focusedPoint = point);
    try {
      _mapController.move(point, 16);
    } catch (_) {
      // تجاهل إن لم تكن الخريطة جاهزة
    }
  }

  void _openPresentSheet() {
    final searchController = TextEditingController();
    String query = '';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          minChildSize: 0.35,
          maxChildSize: 0.92,
          builder: (context, scrollController) {
            return StatefulBuilder(
              builder: (context, setSheetState) {
                final q = query.trim().toLowerCase();
                final filtered = q.isEmpty
                    ? _present
                    : _present.where((e) {
                        final name =
                            (e['Name'] ?? '').toString().toLowerCase();
                        final number =
                            (e['Number'] ?? '').toString().toLowerCase();
                        return name.contains(q) || number.contains(q);
                      }).toList();

                return Container(
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(22)),
                  ),
                  child: Column(
                    children: [
                      const SizedBox(height: 10),
                      Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color:
                              scheme.onSurfaceVariant.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                        child: Row(
                          children: [
                            Icon(Icons.people_alt_rounded,
                                color: scheme.primary, size: 22),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _t('map_present_employees'),
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w900,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: scheme.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${filtered.length}',
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        child: TextField(
                          controller: searchController,
                          onChanged: (v) => setSheetState(() => query = v),
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            hintText: _t('map_search_employee'),
                            isDense: true,
                            prefixIcon: const Icon(Icons.search_rounded),
                            suffixIcon: query.isEmpty
                                ? null
                                : IconButton(
                                    icon: const Icon(Icons.clear_rounded),
                                    onPressed: () {
                                      searchController.clear();
                                      setSheetState(() => query = '');
                                    },
                                  ),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 12),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: filtered.isEmpty
                            ? Center(
                                child: Text(
                                  _t('map_no_punches'),
                                  style: TextStyle(
                                    color: scheme.onSurfaceVariant,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              )
                            : ListView.separated(
                                controller: scrollController,
                                padding:
                                    const EdgeInsets.fromLTRB(16, 12, 16, 24),
                                itemCount: filtered.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 10),
                                itemBuilder: (context, index) =>
                                    _presentTile(filtered[index], scheme),
                              ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _presentTile(Map<String, dynamic> item, ColorScheme scheme) {
    final name = (item['Name'] ?? '').toString().trim();
    final number = (item['Number'] ?? '').toString().trim();
    final date = (item['PunchDate'] ?? '').toString();
    final time = (item['PunchTime'] ?? '').toString();
    final hasGps = item['HasGps'] == true;
    final outside = item['Outside'] == true;
    final siteName = (item['SiteName'] ?? '').toString();

    Color badgeColor;
    String badgeText;
    IconData badgeIcon;
    if (!hasGps) {
      badgeColor = scheme.onSurfaceVariant;
      badgeText = _t('map_no_gps');
      badgeIcon = Icons.location_off_rounded;
    } else if (outside) {
      badgeColor = _outsideColor();
      badgeText = _t('map_outside_site');
      badgeIcon = Icons.error_rounded;
    } else {
      badgeColor = _insideColor();
      badgeText = siteName.isNotEmpty ? siteName : _t('map_inside_site');
      badgeIcon = Icons.check_circle_rounded;
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _focusOnPresent(item),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: badgeColor.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(badgeIcon, color: badgeColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name.isEmpty ? _t('employee') : name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (number.isNotEmpty)
                          '${_t('employee_number_short')}: $number',
                        if (date.isNotEmpty) date,
                        if (time.isNotEmpty) time,
                      ].join(' • '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.location_on_rounded,
                  color: scheme.primary, size: 20),
              const SizedBox(width: 4),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 60),
        Icon(Icons.map_outlined, size: 56, color: scheme.onSurfaceVariant),
        const SizedBox(height: 16),
        Text(
          _t('map_no_punches'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: scheme.onSurfaceVariant,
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
}
