import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/cache/offline_cache.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/wayfinder/astar_router.dart';
import '../../core/wayfinder/wayfinder_models.dart';
import 'qr_matrix_widget.dart';

/// Interactive multi-floor Wayfinder kiosk panel with accessible PMR filter and QR PWA handoff.
class WayfinderView extends StatefulWidget {
  final WayfinderBuilding building;
  final String kioskNodeId;
  final String? initialDestinationId;
  final String pwaBaseUrl;
  final String locale;
  final OfflineCache? cache;
  final VoidCallback? onClose;
  final ValueChanged<String>? onLocaleChanged;
  final int sessionResetVersion;
  final void Function(
    WayfinderBuilding building,
    WayfinderPoi poi,
    WayfinderRouteResult? route,
  )? onRouteSelected;
  final VoidCallback? onInteraction;

  const WayfinderView({
    super.key,
    required this.building,
    required this.kioskNodeId,
    this.initialDestinationId,
    this.pwaBaseUrl = 'https://signage.local',
    this.locale = 'it',
    this.cache,
    this.onClose,
    this.onLocaleChanged,
    this.sessionResetVersion = 0,
    this.onRouteSelected,
    this.onInteraction,
  });

  @override
  State<WayfinderView> createState() => _WayfinderViewState();
}

class _WayfinderViewState extends State<WayfinderView> {
  static const Map<String, Map<String, String>> _labels = {
    'it': {
      'accessible': 'Percorso Accessibile PMR',
      'search': 'Cerca destinazione...',
      'handoff': 'Porta il percorso su Smartphone:',
    },
    'en': {
      'accessible': 'Accessible Route (PMR)',
      'search': 'Search destination...',
      'handoff': 'Open route on Smartphone:',
    },
    'es': {
      'accessible': 'Ruta Accesible (PMR)',
      'search': 'Buscar destino...',
      'handoff': 'Abrir ruta en el móvil:',
    },
    'fr': {
      'accessible': 'Itinéraire Accessible (PMR)',
      'search': 'Rechercher une destination...',
      'handoff': 'Ouvrir sur Smartphone :',
    },
    'de': {
      'accessible': 'Barrierefreie Route',
      'search': 'Ziel suchen...',
      'handoff': 'Route auf Smartphone öffnen:',
    },
    'pt-PT': {
      'accessible': 'Percurso Acessível (PMR)',
      'search': 'Pesquisar destino...',
      'handoff': 'Abrir no Smartphone:',
    },
    'pt-BR': {
      'accessible': 'Rota Acessível (PMR)',
      'search': 'Buscar destino...',
      'handoff': 'Abrir rota no celular:',
    },
    'pl': {
      'accessible': 'Trasa Dostępna',
      'search': 'Szukaj celu...',
      'handoff': 'Otwórz trasę na smartfonie:',
    },
    'ru': {
      'accessible': 'Доступный маршрут',
      'search': 'Поиск пункта назначения...',
      'handoff': 'Открыть на смартфоне:',
    },
    'zh': {
      'accessible': '无障碍路线',
      'search': '搜索目的地...',
      'handoff': '在手机上打开路线：',
    },
    'hi': {
      'accessible': 'सुगम मार्ग',
      'search': 'गंतव्य खोजें...',
      'handoff': 'स्मार्टफ़ोन पर मार्ग खोलें:',
    },
    'ja': {
      'accessible': 'バリアフリー経路',
      'search': '目的地を検索...',
      'handoff': 'スマートフォンで経路を開く：',
    },
    'ar': {
      'accessible': 'مسار ميسر لذوي الهمم',
      'search': 'ابحث عن وجهة...',
      'handoff': 'افتح المسار على الهاتف:',
    },
    'he': {
      'accessible': 'מסלול נגיש (PMR)',
      'search': 'חפש יעד...',
      'handoff': 'פתח מסלול בסמארטפון:',
    },
  };

  late String _activeFloorId;
  late String _activeLocale;
  final TextEditingController _searchCtrl = TextEditingController();
  String? _selectedPoiId;
  bool _accessibleOnly = false;
  String _searchQuery = '';
  WayfinderRouteResult? _route;
  String? _routeError;
  final Map<String, String> _cachedFloorSvg = {};

  void _ensureFloorSvgLoaded(WayfinderFloor? floor) {
    if (floor == null) return;
    if (floor.svgData != null && floor.svgData!.trim().isNotEmpty) return;
    final sha = (floor.svgAssetSha256 ?? '').trim().toLowerCase();
    final cache = widget.cache;
    if (sha.isEmpty || cache == null || _cachedFloorSvg.containsKey(sha)) return;
    _cachedFloorSvg[sha] = '';
    final file = cache.blobFileFor(sha);
    file.exists().then((exists) async {
      if (!exists || !mounted) return;
      final raw = await file.readAsString();
      if (!mounted || raw.trim().isEmpty) return;
      setState(() {
        _cachedFloorSvg[sha] = raw;
      });
    }).catchError((_) {});
  }

  WayfinderPoi? _resolveInitialPoi(String? destId) {
    final pois = widget.building.pois;
    if (pois.isEmpty) return null;
    final trimmed = destId?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      final lower = trimmed.toLowerCase();
      for (final p in pois) {
        if (p.id == trimmed || p.nodeId == trimmed) {
          return p;
        }
      }
      for (final p in pois) {
        if (p.name.toLowerCase() == lower ||
            p.i18nNames.values.any((v) => v.toLowerCase() == lower)) {
          return p;
        }
      }
    }
    return pois.first;
  }

  @override
  void initState() {
    super.initState();
    _activeLocale = AppLocalizations.normalize(widget.locale);
    _activeFloorId = widget.building.floors.isNotEmpty
        ? widget.building.floors.first.id
        : '';
    final initialPoi = _resolveInitialPoi(widget.initialDestinationId);
    if (initialPoi != null) {
      _selectPoi(initialPoi, notify: false);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant WayfinderView oldWidget) {
    super.didUpdateWidget(oldWidget);
    var changed = false;
    if (oldWidget.sessionResetVersion != widget.sessionResetVersion) {
      _activeLocale = AppLocalizations.normalize(widget.locale);
      _searchQuery = '';
      _searchCtrl.clear();
      _accessibleOnly = false;
      final poi = _resolveInitialPoi(widget.initialDestinationId);
      if (poi != null) {
        _selectedPoiId = poi.id;
        _activeFloorId = poi.floorId;
      } else if (widget.building.floors.isNotEmpty) {
        _activeFloorId = widget.building.floors.first.id;
      }
      changed = true;
    } else {
      final normalizedNext = AppLocalizations.normalize(widget.locale);
      if (oldWidget.locale != widget.locale && _activeLocale != normalizedNext) {
        _activeLocale = normalizedNext;
        changed = true;
      }
      if (oldWidget.initialDestinationId != widget.initialDestinationId ||
          oldWidget.building.id != widget.building.id) {
        final poi = _resolveInitialPoi(widget.initialDestinationId);
        if (poi != null) {
          _selectedPoiId = poi.id;
          _activeFloorId = poi.floorId;
          changed = true;
        }
      }
    }
    if (changed) {
      setState(() {
        _recompute();
      });
    }
  }

  void _selectPoi(WayfinderPoi poi, {bool notify = true}) {
    setState(() {
      _selectedPoiId = poi.id;
      _activeFloorId = poi.floorId;
      _recompute();
    });
    if (notify) {
      widget.onRouteSelected?.call(widget.building, poi, _route);
    }
  }

  void _recompute() {
    if (_selectedPoiId == null) return;
    try {
      _route = WayfinderRouter.findRoute(
        widget.building,
        fromNodeId: widget.kioskNodeId,
        toPoiId: _selectedPoiId,
        accessibleOnly: _accessibleOnly,
        locale: _activeLocale,
      );
      _routeError = null;
    } catch (e) {
      _route = null;
      _routeError = e.toString();
    }
  }

  static const double _wideLayoutMinWidth = 800;

  Widget _buildAccessibleChip(Map<String, String> ui) {
    return FilterChip(
      selected: _accessibleOnly,
      label: Text(
        ui['accessible']!,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onSelected: (v) {
        setState(() {
          _accessibleOnly = v;
          _recompute();
        });
        widget.onInteraction?.call();
      },
    );
  }

  Widget _buildLocaleChips() {
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final code in AppLocalizations.supportedLocales)
          ChoiceChip(
            label: Text(code.toUpperCase()),
            selected: _activeLocale == code,
            onSelected: (_) {
              setState(() {
                _activeLocale = code;
                _recompute();
              });
              widget.onLocaleChanged?.call(code);
            },
          ),
      ],
    );
  }

  Widget _buildSearchField(Map<String, String> ui) {
    return TextField(
      controller: _searchCtrl,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        hintText: ui['search'],
        hintStyle: const TextStyle(color: Colors.white54),
        prefixIcon: const Icon(Icons.search, color: Colors.white54),
      ),
      onChanged: (q) {
        setState(() => _searchQuery = q);
        widget.onInteraction?.call();
      },
    );
  }

  Widget _buildPoiTile(WayfinderPoi p) {
    final selected = p.id == _selectedPoiId;
    return ListTile(
      selected: selected,
      tileColor: selected ? const Color(0xFF1E3A8A) : const Color(0xFF1E293B),
      title: Text(
        p.localizedName(_activeLocale),
        style: const TextStyle(color: Colors.white),
      ),
      subtitle: Text(
        p.category,
        style: const TextStyle(color: Colors.white60),
      ),
      onTap: () => _selectPoi(p),
    );
  }

  Widget _buildFloorChips(
    List<WayfinderFloor> floors,
    WayfinderFloor? activeFloor,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: floors
          .map(
            (f) => ChoiceChip(
              label: Text(f.label),
              selected: activeFloor != null && f.id == activeFloor.id,
              onSelected: (_) {
                setState(() => _activeFloorId = f.id);
                widget.onInteraction?.call();
              },
            ),
          )
          .toList(),
    );
  }

  Widget _buildFloorMapContainer(WayfinderFloor? activeFloor) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF020617),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Builder(
        builder: (_) {
          if (activeFloor == null) {
            return const Center(
              child: Text(
                'Nessun piano configurato',
                style: TextStyle(color: Colors.white60),
              ),
            );
          }
          _ensureFloorSvgLoaded(activeFloor);
          final sha = (activeFloor.svgAssetSha256 ?? '').trim().toLowerCase();
          final svgSource =
              (activeFloor.svgData != null && activeFloor.svgData!.trim().isNotEmpty)
                  ? activeFloor.svgData
                  : _cachedFloorSvg[sha];
          final svgXml = decodeFloorSvgXml(svgSource);
          return InteractiveViewer(
            minScale: 0.8,
            maxScale: 4.0,
            boundaryMargin: const EdgeInsets.all(24),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (svgXml != null)
                  Positioned.fill(
                    child: Opacity(
                      opacity: 0.72,
                      child: SvgPicture.string(
                        svgXml,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                CustomPaint(
                  painter: _FloorGraphPainter(
                    building: widget.building,
                    floor: activeFloor,
                    routeNodeIds: _route?.nodeIds ?? const [],
                    locale: _activeLocale,
                    selectedPoiId: _selectedPoiId,
                  ),
                  child: const SizedBox.expand(),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<Widget> _buildQrHandoffWidgets(
    Map<String, String> ui,
    String handoffUri, {
    double qrSize = 124,
  }) {
    return [
      const Divider(color: Colors.white24),
      Text(
        ui['handoff']!,
        style: const TextStyle(color: Colors.white70, fontSize: 12),
      ),
      const SizedBox(height: 8),
      Center(child: QrMatrixWidget(data: handoffUri, size: qrSize)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final floors = widget.building.floors;
    final activeFloor = floors.isEmpty
        ? null
        : floors.firstWhere(
            (f) => f.id == _activeFloorId,
            orElse: () => floors.first,
          );
    final filteredPois = widget.building.pois.where((p) {
      final q = _searchQuery.trim().toLowerCase();
      if (q.isEmpty) return true;
      return p.localizedName(_activeLocale).toLowerCase().contains(q) ||
          p.name.toLowerCase().contains(q) ||
          p.category.toLowerCase().contains(q) ||
          (p.description ?? '').toLowerCase().contains(q) ||
          p.i18nNames.values.any((v) => v.toLowerCase().contains(q));
    }).toList();
    final ui = _labels[_activeLocale] ?? _labels['it']!;

    final handoffUri =
        '${widget.pwaBaseUrl}/wayfinder/pwa/${widget.building.id}?from=${widget.kioskNodeId}&to=${_route?.toNodeId ?? ''}&accessible=$_accessibleOnly&locale=$_activeLocale';

    return Directionality(
      textDirection:
          (_activeLocale == 'ar' || _activeLocale == 'he')
              ? TextDirection.rtl
              : TextDirection.ltr,
      child: Material(
        color: const Color(0xFF0F172A),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= _wideLayoutMinWidth;
            if (!isWide) {
              final mapHeight = constraints.maxHeight.isFinite
                  ? (constraints.maxHeight * 0.30).clamp(180.0, 260.0)
                  : 220.0;
              final qrSize = constraints.maxWidth.isFinite
                  ? (constraints.maxWidth - 48).clamp(72.0, 124.0)
                  : 124.0;
              final narrowContent = Material(
                type: MaterialType.transparency,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.explore, color: Color(0xFF38BDF8)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.building.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (widget.onClose != null) ...[
                          const SizedBox(width: 8),
                          IconButton(
                            onPressed: widget.onClose,
                            icon: const Icon(Icons.close, color: Colors.white),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _buildAccessibleChip(ui),
                    ),
                    const SizedBox(height: 8),
                    _buildLocaleChips(),
                    const SizedBox(height: 12),
                    _buildSearchField(ui),
                    if (filteredPois.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      for (final p in filteredPois) _buildPoiTile(p),
                    ],
                    if (floors.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _buildFloorChips(floors, activeFloor),
                      const SizedBox(height: 8),
                    ] else
                      const SizedBox(height: 12),
                    SizedBox(
                      height: mapHeight,
                      child: _buildFloorMapContainer(activeFloor),
                    ),
                    const SizedBox(height: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_routeError != null)
                          Text(
                            _routeError!,
                            style: const TextStyle(color: Colors.redAccent),
                          ),
                        if (_route != null) ...[
                          Text(
                            '${_route!.totalDistanceM}m (~${_route!.estimatedWalkSec}s)',
                            style: const TextStyle(
                              color: Color(0xFF38BDF8),
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          if (_route!.steps.isNotEmpty) const SizedBox(height: 8),
                          for (final s in _route!.steps)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                '• ${s.instruction}',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                        ],
                        ..._buildQrHandoffWidgets(
                          ui,
                          handoffUri,
                          qrSize: qrSize,
                        ),
                      ],
                    ),
                  ],
                ),
              );
              if (!constraints.maxHeight.isFinite) {
                return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: narrowContent,
                );
              }
              return SingleChildScrollView(
                key: const ValueKey<String>('wayfinder_narrow_scroll'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: narrowContent,
              );
            }

            return Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.explore, color: Color(0xFF38BDF8)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.building.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _buildAccessibleChip(ui),
                      if (widget.onClose != null) ...[
                        const SizedBox(width: 8),
                        IconButton(
                          onPressed: widget.onClose,
                          icon: const Icon(Icons.close, color: Colors.white),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  _buildLocaleChips(),
                  const SizedBox(height: 12),
                  Expanded(
                    child: Row(
                      children: [
                        SizedBox(
                          width: 260,
                          child: Column(
                            children: [
                              _buildSearchField(ui),
                              const SizedBox(height: 8),
                              Expanded(
                                child: ListView.builder(
                                  itemCount: filteredPois.length,
                                  itemBuilder: (_, idx) =>
                                      _buildPoiTile(filteredPois[idx]),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            children: [
                              _buildFloorChips(floors, activeFloor),
                              const SizedBox(height: 8),
                              Expanded(
                                child: _buildFloorMapContainer(activeFloor),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        SizedBox(
                          width: 260,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_routeError != null)
                                Text(
                                  _routeError!,
                                  style:
                                      const TextStyle(color: Colors.redAccent),
                                ),
                              if (_route != null) ...[
                                Text(
                                  '${_route!.totalDistanceM}m (~${_route!.estimatedWalkSec}s)',
                                  style: const TextStyle(
                                    color: Color(0xFF38BDF8),
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Expanded(
                                  child: ListView(
                                    children: _route!.steps
                                        .map(
                                          (s) => Padding(
                                            padding: const EdgeInsets.only(
                                                bottom: 6),
                                            child: Text(
                                              '• ${s.instruction}',
                                              style: const TextStyle(
                                                color: Colors.white70,
                                                fontSize: 13,
                                              ),
                                            ),
                                          ),
                                        )
                                        .toList(),
                                  ),
                                ),
                              ] else
                                const Spacer(),
                              ..._buildQrHandoffWidgets(ui, handoffUri),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _FloorGraphPainter extends CustomPainter {
  final WayfinderBuilding building;
  final WayfinderFloor floor;
  final List<String> routeNodeIds;
  final String locale;
  final String? selectedPoiId;

  _FloorGraphPainter({
    required this.building,
    required this.floor,
    required this.routeNodeIds,
    this.locale = 'it',
    this.selectedPoiId,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final floorAspect = floor.widthM / floor.heightM;
    final boxAspect = size.width / (size.height > 0 ? size.height : 1);
    double drawW = size.width;
    double drawH = size.height;
    double offX = 0;
    double offY = 0;
    if (floorAspect > 0 && size.width > 0 && size.height > 0) {
      if (boxAspect > floorAspect) {
        drawH = size.height;
        drawW = drawH * floorAspect;
        offX = (size.width - drawW) / 2.0;
      } else {
        drawW = size.width;
        drawH = drawW / floorAspect;
        offY = (size.height - drawH) / 2.0;
      }
    }
    final sx = drawW / floor.widthM;
    final sy = drawH / floor.heightM;
    final nodes = {for (final n in building.nodes) n.id: n};

    final edgePaint = Paint()
      ..color = const Color(0xFF475569)
      ..strokeWidth = 2;
    final routePaint = Paint()
      ..color = const Color(0xFF38BDF8)
      ..strokeWidth = 4;

    bool isConsecutiveRouteEdge(String a, String b) {
      for (var i = 0; i + 1 < routeNodeIds.length; i++) {
        final p = routeNodeIds[i];
        final q = routeNodeIds[i + 1];
        if ((p == a && q == b) || (p == b && q == a)) {
          return true;
        }
      }
      return false;
    }

    for (final e in building.edges) {
      final u = nodes[e.fromNodeId];
      final v = nodes[e.toNodeId];
      if (u == null || v == null) continue;
      if (u.floorId != floor.id || v.floorId != floor.id) continue;
      final onRoute = isConsecutiveRouteEdge(u.id, v.id);
      canvas.drawLine(
        Offset(offX + u.x * sx, offY + u.y * sy),
        Offset(offX + v.x * sx, offY + v.y * sy),
        onRoute ? routePaint : edgePaint,
      );
    }

    for (final n in building.nodes.where((n) => n.floorId == floor.id)) {
      final isOrigin = routeNodeIds.isNotEmpty && routeNodeIds.first == n.id;
      final isDest = routeNodeIds.isNotEmpty && routeNodeIds.last == n.id;
      final p = Paint()
        ..color = isOrigin
            ? const Color(0xFF22C55E)
            : (isDest
                ? const Color(0xFFF59E0B)
                : (n.kind == 'elevator'
                    ? const Color(0xFFA855F7)
                    : const Color(0xFF38BDF8)));
      canvas.drawCircle(Offset(offX + n.x * sx, offY + n.y * sy), isOrigin || isDest ? 7 : 6, p);
    }

    for (final poi in building.pois.where((p) => p.floorId == floor.id)) {
      final node = nodes[poi.nodeId];
      if (node == null || node.floorId != floor.id) continue;
      final pos = Offset(offX + node.x * sx, offY + node.y * sy);
      final isSel = poi.id == selectedPoiId;
      final label = poi.localizedName(locale);
      if (label.isEmpty) continue;
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: isSel ? const Color(0xFFFDE047) : Colors.white,
            fontSize: isSel ? 12 : 10.5,
            fontWeight: isSel ? FontWeight.bold : FontWeight.w500,
            backgroundColor: const Color(0xCC0F172A),
          ),
        ),
        textDirection: (locale == 'ar' || locale == 'he')
            ? TextDirection.rtl
            : TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: 140);
      tp.paint(canvas, Offset(pos.dx + 8, pos.dy - tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _FloorGraphPainter oldDelegate) =>
      oldDelegate.floor.id != floor.id ||
      oldDelegate.routeNodeIds != routeNodeIds ||
      oldDelegate.locale != locale ||
      oldDelegate.selectedPoiId != selectedPoiId;
}
