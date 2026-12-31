import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../design.dart';

typedef MetricMap = Map<String, dynamic>;

class InstagramPerformanceData {
  InstagramPerformanceData.from(MetricMap data, String brand, int days)
    : rows = (data['metrics'] as List)
          .map((m) => Map<String, dynamic>.from(m as Map))
          .toList(),
      ranking = (data['ranking'] as List)
          .map((m) => Map<String, dynamic>.from(m as Map))
          .toList(),
      published = data['published_count'] as int?,
      metricsAvailable = data['metrics_available'] == true,
      postsAvailable = data['posts_available'] == true {
    if (data['success'] != true ||
        data['brand_id'] != brand ||
        data['days'] != days ||
        data['source'] != 'recorded' ||
        rows.length > days ||
        ranking.length > 20 ||
        rows.map((x) => x['day']).toSet().length != rows.length ||
        rows.any(
          (r) => r['day'] is! String || DateTime.tryParse(r['day']) == null,
        ))
      throw const ApiFailure('Indicadores não confirmados.');
  }
  final List<MetricMap> rows, ranking;
  final int? published;
  final bool metricsAvailable, postsAvailable;
}

abstract interface class InstagramPerformanceBackend {
  Future<InstagramPerformanceData> load(Session s, String brand, int days);
}

class HttpInstagramPerformanceBackend implements InstagramPerformanceBackend {
  HttpInstagramPerformanceBackend({
    http.Client? client,
    String origin = apiOrigin,
  }) : client = client ?? http.Client(),
       origin = Uri.parse(origin) {
    if (this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path) ||
        !(this.origin.scheme == 'https' ||
            this.origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(this.origin.host)))
      throw ArgumentError('Origem inválida');
  }
  final http.Client client;
  final Uri origin;
  @override
  Future<InstagramPerformanceData> load(Session s, String b, int days) async {
    final r =
        http.Request(
            'GET',
            origin.resolve(
              '/api/instagram-studio-native/performance?days=$days',
            ),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${s.token}',
            'X-Brand-Id': b,
            'Cache-Control': 'no-store',
          });
    final response = await http.Response.fromStream(
      await client.send(r).timeout(const Duration(seconds: 12)),
    ).timeout(const Duration(seconds: 12));
    if (response.statusCode != 200 || response.bodyBytes.length > 500000)
      throw const ApiFailure('Performance não disponível.');
    return InstagramPerformanceData.from(
      Map<String, dynamic>.from(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map,
      ),
      b,
      days,
    );
  }
}

class InstagramPerformancePanel extends StatefulWidget {
  const InstagramPerformancePanel({
    super.key,
    required this.backend,
    required this.session,
    required this.brand,
    required this.back,
  });
  final InstagramPerformanceBackend backend;
  final Session session;
  final String brand;
  final VoidCallback back;
  @override
  State<InstagramPerformancePanel> createState() =>
      _InstagramPerformancePanelState();
}

class _InstagramPerformancePanelState extends State<InstagramPerformancePanel> {
  int days = 30, epoch = 0;
  bool loading = true;
  String? error;
  InstagramPerformanceData? data;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load([int? d]) async {
    final n = ++epoch;
    setState(() {
      days = d ?? days;
      loading = true;
      data = null;
      error = null;
    });
    try {
      final next = await widget.backend.load(
        widget.session,
        widget.brand,
        days,
      );
      if (mounted && epoch == n) setState(() => data = next);
    } catch (e) {
      if (mounted && epoch == n)
        setState(
          () => error = e is ApiFailure
              ? e.message
              : 'Performance não disponível.',
        );
    } finally {
      if (mounted && epoch == n) setState(() => loading = false);
    }
  }

  String value(dynamic v) => v is int && v >= 0
      ? v.toString().replaceAllMapped(
          RegExp(r'\B(?=(\d{3})+(?!\d))'),
          (_) => '.',
        )
      : '—';
  Widget box(Widget child) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xffdfe7df)),
    ),
    child: child,
  );
  Widget metric(String label, dynamic val, String note) => box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: muted, fontSize: 12)),
        const SizedBox(height: 8),
        Text(
          value(val),
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
        ),
        Text(note, style: const TextStyle(color: muted, fontSize: 10)),
      ],
    ),
  );
  Widget followerTrend(List<MetricMap> rows) {
    final values = rows.map((r) => r['followers']).whereType<int>().toList();
    final low = values.isEmpty ? 0 : values.reduce((a, b) => a < b ? a : b),
        high = values.isEmpty ? 0 : values.reduce((a, b) => a > b ? a : b);
    return box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Evolução de seguidores',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const Text(
            'Escala do histórico registrado',
            style: TextStyle(color: muted, fontSize: 11),
          ),
          const SizedBox(height: 12),
          if (values.isEmpty)
            const SizedBox(
              height: 110,
              child: Center(child: Text('Sem histórico registrado.')),
            )
          else ...[
            Text(
              value(high),
              style: const TextStyle(fontSize: 10, color: muted),
            ),
            SizedBox(
              height: 110,
              width: double.infinity,
              child: CustomPaint(
                painter: _FollowerTrendPainter(
                  rows.map((r) => r['followers'] as int?).toList(),
                  low,
                  high,
                ),
              ),
            ),
            Text(
              value(low),
              style: const TextStyle(fontSize: 10, color: muted),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  rows.first['day'].toString(),
                  style: const TextStyle(fontSize: 10, color: muted),
                ),
                Text(
                  rows.last['day'].toString(),
                  style: const TextStyle(fontSize: 10, color: muted),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget series(
    String title,
    String subtitle,
    List<MetricMap> rows,
    String key, {
    String? second,
  }) {
    final points = rows.map((r) => r[key]).whereType<int>().toList();
    final points2 = second == null
        ? <int>[]
        : rows.map((r) => r[second]).whereType<int>().toList();
    final max = [1, ...points, ...points2].reduce((a, b) => a > b ? a : b);
    return box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          Text(subtitle, style: const TextStyle(fontSize: 11, color: muted)),
          const SizedBox(height: 16),
          if (points.isEmpty && points2.isEmpty)
            const SizedBox(
              height: 110,
              child: Center(child: Text('Sem histórico registrado.')),
            )
          else
            SizedBox(
              height: 130,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final r in rows)
                    Expanded(
                      child: Tooltip(
                        message:
                            '${r['day']}: ${value(r[key])}${second == null ? '' : ' / ${value(r[second])}'}',
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 1),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: Container(
                                  height: r[key] is int
                                      ? ((r[key] as int) / max * 122).clamp(
                                          1.0,
                                          122.0,
                                        )
                                      : 0,
                                  color: const Color(0xff247c5a),
                                ),
                              ),
                              if (second != null)
                                Expanded(
                                  child: Container(
                                    height: r[second] is int
                                        ? ((r[second] as int) / max * 122)
                                              .clamp(1.0, 122.0)
                                        : 0,
                                    color: const Color(0xffa6c8b5),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (rows.isNotEmpty)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  rows.first['day'].toString(),
                  style: const TextStyle(fontSize: 10, color: muted),
                ),
                Text(
                  rows.last['day'].toString(),
                  style: const TextStyle(fontSize: 10, color: muted),
                ),
              ],
            ),
          if (second != null)
            const Text(
              'Verde: visualizações • Claro: alcance',
              style: TextStyle(fontSize: 11, color: muted),
            ),
        ],
      ),
    );
  }

  void detail(MetricMap p) => showDialog(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Desempenho do conteúdo'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(p['caption'].toString()),
          const SizedBox(height: 14),
          for (final m in [
            ('Curtidas', 'likes'),
            ('Comentários', 'comments'),
            ('Salvos', 'saved'),
            ('Alcance', 'reach'),
            ('Visualizações', 'impressions'),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Text('${m.$1}: ${value(p[m.$2])}'),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('Fechar'),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final d = data,
        last = d != null && d.rows.isNotEmpty
            ? d.rows.last
            : const <String, dynamic>{};
    final first = d != null && d.rows.isNotEmpty
        ? d.rows.first
        : const <String, dynamic>{};
    final delta =
        last['followers'] is int &&
            first['followers'] is int &&
            d!.rows.length > 1
        ? (last['followers'] as int) - (first['followers'] as int)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Voltar à visão geral',
              onPressed: widget.back,
              icon: const Icon(Icons.arrow_back),
            ),
            const Expanded(
              child: Text(
                'Performance',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              tooltip: 'Recarregar dados registrados',
              onPressed: loading ? null : () => load(),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        const Text(
          'Indicadores registrados • sem estimar alcance ou coletar dados externos',
          style: TextStyle(color: muted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            for (final period in [7, 30, 90])
              ChoiceChip(
                label: Text('$period dias'),
                selected: days == period,
                showCheckmark: false,
                selectedColor: const Color(0xffe5f4ea),
                onSelected: (_) => load(period),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (loading)
          for (var i = 0; i < 3; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: box(const SizedBox(height: 70)),
            )
        else if (error != null)
          box(
            Column(
              children: [
                Text(error!),
                TextButton(
                  onPressed: () => load(),
                  child: const Text('Tentar novamente'),
                ),
              ],
            ),
          )
        else if (d != null) ...[
          LayoutBuilder(
            builder: (_, b) {
              final n = b.maxWidth >= 650 ? 3 : 2,
                  cell = (b.maxWidth - (n - 1) * 10) / n;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final m in [
                    (
                      'Seguidores',
                      last['followers'],
                      delta == null
                          ? 'Último registro'
                          : 'Variação ${delta >= 0 ? '+' : ''}$delta',
                    ),
                    ('Publicados', d.published, 'Publicações no período'),
                    ('Alcance', last['reach'], 'Último registro, não somado'),
                    (
                      'Visualizações',
                      last['impressions'],
                      'Último registro, não somado',
                    ),
                    (
                      'Visitas ao perfil',
                      last['profile_views'],
                      'Último registro',
                    ),
                    (
                      'Contas engajadas',
                      last['accounts_engaged'],
                      'Último registro',
                    ),
                  ])
                    SizedBox(width: cell, child: metric(m.$1, m.$2, m.$3)),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (_, b) {
              final chart1 = followerTrend(d.rows),
                  chart2 = series(
                    'Visualizações e alcance',
                    'Valores de cada registro, não acumulados',
                    d.rows,
                    'impressions',
                    second: 'reach',
                  );
              return b.maxWidth > 700
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: chart1),
                        const SizedBox(width: 12),
                        Expanded(child: chart2),
                      ],
                    )
                  : Column(
                      children: [chart1, const SizedBox(height: 12), chart2],
                    );
            },
          ),
          const SizedBox(height: 12),
          box(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Ranking de publicações',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const Text(
                  'Conteúdos publicados no período • interações registradas por conteúdo',
                  style: TextStyle(color: muted, fontSize: 11),
                ),
                if (d.ranking.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Sem publicações registradas neste período.'),
                  )
                else
                  for (final p in d.ranking)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.insights_outlined,
                        color: emerald,
                      ),
                      title: Text(
                        p['caption'].toString(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${value(p['likes'])} curtidas · ${value(p['comments'])} comentários',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => detail(p),
                    ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Último dia registrado: ${last['day'] ?? 'não disponível'}. A coleta ao vivo depende da conexão Meta homologada.',
            style: const TextStyle(color: muted, fontSize: 11),
          ),
        ],
      ],
    );
  }
}

class _FollowerTrendPainter extends CustomPainter {
  const _FollowerTrendPainter(this.values, this.low, this.high);
  final List<int?> values;
  final int low, high;
  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = const Color(0xff247c5a)
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    final grid = Paint()
      ..color = const Color(0xffdfe7df)
      ..strokeWidth = 1;
    for (var i = 0; i < 4; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    Offset? previous;
    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      if (v == null) {
        previous = null;
        continue;
      }
      final x = values.length == 1
              ? size.width / 2
              : i * size.width / (values.length - 1),
          y = (high == low ? 0.5 : 1 - (v - low) / (high - low)) * size.height;
      final point = Offset(x, y);
      if (previous != null) canvas.drawLine(previous, point, line);
      canvas.drawCircle(point, 3, line);
      previous = point;
    }
  }

  @override
  bool shouldRepaint(covariant _FollowerTrendPainter old) =>
      old.values != values || old.low != low || old.high != high;
}
