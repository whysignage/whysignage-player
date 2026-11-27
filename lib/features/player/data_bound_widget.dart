import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/models/manifest.dart';

/// Offline-first native renderer for Data-Bound dynamic widgets (`table`, `menu`, `cards`, `ticker`)
/// backed by signed manifest snapshots.
class DataBoundWidget extends StatefulWidget {
  final DataSourceSnapshotSpec? source;
  final String layout;
  final String title;
  final Color accentColor;

  const DataBoundWidget({
    super.key,
    required this.source,
    this.layout = 'table',
    this.title = '',
    this.accentColor = const Color(0xFF2563EB),
  });

  @override
  State<DataBoundWidget> createState() => _DataBoundWidgetState();
}

class _DataBoundWidgetState extends State<DataBoundWidget> {
  static const int _pageSize = 6;
  Timer? _pageTimer;
  Timer? _marqueeTimer;
  final ScrollController _marqueeController = ScrollController();
  int _pageIndex = 0;

  @override
  void initState() {
    super.initState();
    _configureTimers();
  }

  @override
  void didUpdateWidget(covariant DataBoundWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.layout != widget.layout ||
        oldWidget.source?.cachedRows.length != widget.source?.cachedRows.length) {
      _pageIndex = 0;
      _configureTimers();
    }
  }

  void _configureTimers() {
    _pageTimer?.cancel();
    _pageTimer = null;
    _marqueeTimer?.cancel();
    _marqueeTimer = null;

    final rows = widget.source?.cachedRows ?? const [];
    if (widget.layout == 'ticker' && rows.isNotEmpty) {
      _marqueeTimer = Timer.periodic(const Duration(milliseconds: 32), (_) {
        if (!_marqueeController.hasClients) return;
        final pos = _marqueeController.position;
        if (pos.maxScrollExtent <= 0) return;
        final next = _marqueeController.offset + 1.4;
        if (next >= pos.maxScrollExtent) {
          _marqueeController.jumpTo(0);
        } else {
          _marqueeController.jumpTo(next);
        }
      });
    } else if (rows.length > _pageSize) {
      final pageCount = (rows.length / _pageSize).ceil();
      _pageTimer = Timer.periodic(const Duration(seconds: 6), (_) {
        if (!mounted) return;
        setState(() {
          _pageIndex = (_pageIndex + 1) % pageCount;
        });
      });
    }
  }

  @override
  void dispose() {
    _pageTimer?.cancel();
    _marqueeTimer?.cancel();
    _marqueeController.dispose();
    super.dispose();
  }

  String _effectiveTitle() {
    if (widget.title.trim().isNotEmpty) return widget.title.trim();
    if (widget.source != null && widget.source!.name.trim().isNotEmpty) {
      return widget.source!.name.trim();
    }
    return 'Data-Bound Widget';
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.source?.cachedRows ?? const [];
    final title = _effectiveTitle();

    if (rows.isEmpty) {
      return Container(
        color: const Color(0xFF0A0C10),
        padding: const EdgeInsets.all(20),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.table_chart_outlined, color: widget.accentColor, size: 36),
              const SizedBox(height: 10),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'In attesa di dati sincronizzati',
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
              ),
            ],
          ),
        ),
      );
    }

    switch (widget.layout.trim().toLowerCase()) {
      case 'ticker':
        return _buildTicker(title, rows);
      case 'menu':
        return _buildMenu(title, rows);
      case 'cards':
        return _buildCards(title, rows);
      case 'table':
      default:
        return _buildTable(title, rows);
    }
  }

  Widget _buildTicker(String title, List<Map<String, dynamic>> rows) {
    final segments = rows
        .map((r) => r.entries
            .where((e) => e.value != null && e.value.toString().trim().isNotEmpty)
            .map((e) => e.value.toString().trim())
            .join(' — '))
        .where((s) => s.isNotEmpty)
        .toList();
    final line = segments.join('   •   ');

    return Container(
      color: const Color(0xFF0A0C10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: widget.accentColor,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: SingleChildScrollView(
              controller: _marqueeController,
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              child: Text(
                '$line   •   $line',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> _currentPageRows(List<Map<String, dynamic>> rows) {
    if (rows.length <= _pageSize) return rows;
    final start = (_pageIndex * _pageSize) % rows.length;
    final end = (start + _pageSize).clamp(0, rows.length);
    return rows.sublist(start, end);
  }

  Widget _buildHeader(String title, int totalRows) {
    final synced = widget.source?.syncedAt ?? '';
    return Row(
      children: [
        Container(
          width: 4,
          height: 22,
          decoration: BoxDecoration(
            color: widget.accentColor,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (synced.isNotEmpty)
          Text(
            synced.length >= 16 ? synced.substring(11, 16) : synced,
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
          ),
        if (totalRows > _pageSize) ...[
          const SizedBox(width: 10),
          Text(
            'Pag. ${_pageIndex + 1}/${(totalRows / _pageSize).ceil()}',
            style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 12),
          ),
        ],
      ],
    );
  }

  Widget _buildTable(String title, List<Map<String, dynamic>> rows) {
    final cols = rows.first.keys.toList();
    final visible = _currentPageRows(rows);
    return Container(
      color: const Color(0xFF0A0C10),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(title, rows.length),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF131821),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: cols
                  .map(
                    (c) => Expanded(
                      child: Text(
                        c.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF93C5FD),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ListView.separated(
              physics: const NeverScrollableScrollPhysics(),
              itemCount: visible.length,
              separatorBuilder: (_, __) =>
                  const Divider(height: 1, color: Color(0xFF222938)),
              itemBuilder: (_, idx) {
                final row = visible[idx];
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: cols
                        .map(
                          (c) => Expanded(
                            child: Text(
                              '${row[c] ?? ''}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMenu(String title, List<Map<String, dynamic>> rows) {
    final cols = rows.first.keys.toList();
    final nameKey = cols.firstWhere(
      (k) => RegExp(r'prod|name|nome|item|titl|serv', caseSensitive: false).hasMatch(k),
      orElse: () => cols.first,
    );
    final priceKey = cols.firstWhere(
      (k) => RegExp(r'pric|prez|cost|tariff|eur', caseSensitive: false).hasMatch(k),
      orElse: () => cols.last,
    );
    final descKey = cols.firstWhere(
      (k) => k != nameKey && k != priceKey,
      orElse: () => '',
    );
    final visible = _currentPageRows(rows);

    return Container(
      color: const Color(0xFF0A0C10),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(title, rows.length),
          const SizedBox(height: 14),
          Expanded(
            child: ListView.separated(
              physics: const NeverScrollableScrollPhysics(),
              itemCount: visible.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, idx) {
                final row = visible[idx];
                final itemName = '${row[nameKey] ?? ''}';
                final itemPrice = priceKey == nameKey ? '' : '${row[priceKey] ?? ''}';
                final itemDesc = descKey.isNotEmpty ? '${row[descKey] ?? ''}' : '';
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF131821),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF222938)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              itemName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (itemDesc.isNotEmpty)
                              Text(
                                itemDesc,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFFA4B0C2),
                                  fontSize: 13,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (itemPrice.isNotEmpty) ...[
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: widget.accentColor.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: widget.accentColor),
                          ),
                          child: Text(
                            itemPrice,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCards(String title, List<Map<String, dynamic>> rows) {
    final visible = _currentPageRows(rows);
    return Container(
      color: const Color(0xFF0A0C10),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(title, rows.length),
          const SizedBox(height: 14),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final crossAxisCount = constraints.maxWidth >= 680 ? 3 : 2;
                return GridView.builder(
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossAxisCount,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    childAspectRatio: 1.75,
                  ),
                  itemCount: visible.length,
                  itemBuilder: (_, idx) {
                    final row = visible[idx];
                    final entries = row.entries.toList();
                    final primary = entries.isNotEmpty ? '${entries.first.value ?? ''}' : '';
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF131821),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF222938)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            primary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(height: 6),
                          for (final e in entries.skip(1).take(3))
                            Text(
                              '${e.key}: ${e.value ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFA4B0C2),
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
