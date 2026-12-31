import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../design.dart';
import 'api.dart';

Color nodeColor(String type) => switch (type) {
  'trigger' => const Color(0xff116a48),
  'condition' => const Color(0xff8a5a20),
  'action' => const Color(0xff31618c),
  'wait' || 'collect' || 'delay' => const Color(0xff76548d),
  'end' => const Color(0xff4b5d54),
  _ => muted,
};
IconData nodeIcon(String type) => switch (type) {
  'trigger' => Icons.bolt,
  'condition' => Icons.alt_route,
  'action' => Icons.chat_outlined,
  'wait' => Icons.pause_circle_outline,
  'collect' => Icons.edit_note,
  'delay' => Icons.schedule,
  'end' => Icons.flag_outlined,
  _ => Icons.account_tree_outlined,
};
String handleLabel(String h) => h == 'yes'
    ? 'Sim'
    : h == 'no'
    ? 'Não'
    : h == 'main'
    ? 'Principal'
    : h;

class _Layout {
  _Layout(this.graph) {
    final rank = <String, int>{for (final n in graph.nodes) n.id: 0},
        incoming = <String, int>{for (final n in graph.nodes) n.id: 0};
    for (final e in graph.edges) {
      if (incoming.containsKey(e.to) && rank.containsKey(e.from)) {
        incoming[e.to] = incoming[e.to]! + 1;
      }
    }
    final queue = graph.nodes
        .where((n) => incoming[n.id] == 0)
        .map((n) => n.id)
        .toList();
    var i = 0;
    while (i < queue.length) {
      final a = queue[i++];
      for (final e in graph.edges.where((e) => e.from == a)) {
        if (!rank.containsKey(e.to)) continue;
        rank[e.to] = math.max(rank[e.to]!, rank[a]! + 1);
        incoming[e.to] = incoming[e.to]! - 1;
        if (incoming[e.to] == 0) queue.add(e.to);
      }
    }
    // Cyclic historical graphs are visualized without recursive layout.
    final rows = <int, int>{};
    for (final n in graph.nodes) {
      final r = rank[n.id] ?? 0, idx = rows[r] ?? 0;
      rows[r] = idx + 1;
      rects[n.id] = Rect.fromLTWH(24 + r * 240.0, 24 + idx * 112.0, 182, 80);
    }
    width = math.max(
      280.0,
      rects.values.fold<double>(0, (x, r) => math.max(x, r.right)) + 38,
    );
    height = math.max(
      220.0,
      rects.values.fold<double>(0, (x, r) => math.max(x, r.bottom)) + 38,
    );
  }
  final FlowGraph graph;
  final rects = <String, Rect>{};
  late final double width, height;
}

class _Edges extends CustomPainter {
  _Edges(this.layout, this.highlight);
  final _Layout layout;
  final Set<String> highlight;
  @override
  void paint(Canvas canvas, Size size) {
    final dot = Paint()..color = const Color(0xffdce5dd);
    for (double x = 12; x < size.width; x += 22) {
      for (double y = 12; y < size.height; y += 22) {
        canvas.drawCircle(Offset(x, y), .8, dot);
      }
    }
    for (final e in layout.graph.edges) {
      final a = layout.rects[e.from], b = layout.rects[e.to];
      if (a == null || b == null) continue;
      final color = e.handle == 'yes'
          ? emerald
          : e.handle == 'no'
          ? const Color(0xffb77536)
          : const Color(0xff7b9086);
      final onPath = highlight.contains(e.from) && highlight.contains(e.to);
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = onPath ? 3 : 1.6
        ..strokeCap = StrokeCap.round;
      final from = Offset(
            a.right,
            a.center.dy +
                (e.handle == 'yes'
                    ? -10
                    : e.handle == 'no'
                    ? 10
                    : 0),
          ),
          to = Offset(b.left, b.center.dy);
      final middle = (from.dx + to.dx) / 2;
      final path = Path()
        ..moveTo(from.dx, from.dy)
        ..cubicTo(middle, from.dy, middle, to.dy, to.dx, to.dy);
      canvas.drawPath(path, paint);
      final arrow = Paint()
        ..color = color
        ..style = PaintingStyle.fill;
      canvas.drawPath(
        Path()
          ..moveTo(to.dx, to.dy)
          ..lineTo(to.dx - 8, to.dy - 5)
          ..lineTo(to.dx - 8, to.dy + 5)
          ..close(),
        arrow,
      );
      if (e.handle != 'main') {
        final text = TextPainter(
          text: TextSpan(
            text: handleLabel(e.handle),
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              backgroundColor: const Color(0xfff4f7f4),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        text.paint(
          canvas,
          Offset(middle - text.width / 2, (from.dy + to.dy) / 2 - 16),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Edges old) => true;
}

class FlowGraphView extends StatefulWidget {
  const FlowGraphView({
    super.key,
    required this.graph,
    this.selected,
    this.onSelect,
    this.highlight = const {},
    this.height = 310,
    this.compact = false,
  });
  final FlowGraph graph;
  final String? selected;
  final ValueChanged<String>? onSelect;
  final Set<String> highlight;
  final double height;
  final bool compact;
  @override
  State<FlowGraphView> createState() => _FlowGraphViewState();
}

class _FlowGraphViewState extends State<FlowGraphView> {
  final transform = TransformationController();
  FlowGraph get graph => widget.graph;
  String? get selected => widget.selected;
  ValueChanged<String>? get onSelect => widget.onSelect;
  Set<String> get highlight => widget.highlight;
  double get height => widget.height;
  bool get compact => widget.compact;
  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  void fit(_Layout layout) {
    final size = context.size;
    if (size == null) return;
    final scale = math
        .min(
          1.0,
          math.min(
            (size.width - 20) / layout.width,
            (size.height - 20) / layout.height,
          ),
        )
        .clamp(.16, 1.0)
        .toDouble();
    final m = Matrix4.diagonal3Values(scale, scale, 1);
    m.setTranslationRaw(
      math.max(10.0, (size.width - layout.width * scale) / 2),
      math.max(10.0, (size.height - layout.height * scale) / 2),
      0,
    );
    transform.value = m;
  }

  @override
  Widget build(BuildContext context) {
    if (graph.nodes.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Text('Nenhum bloco disponível.'),
      );
    }
    final layout = _Layout(graph);
    if (compact) {
      final ordered = [...graph.nodes]
        ..sort((a, b) {
          final x = layout.rects[a.id]!, y = layout.rects[b.id]!;
          final rank = x.left.compareTo(y.left);
          return rank == 0 ? x.top.compareTo(y.top) : rank;
        });
      return Column(
        children: [
          for (final n in ordered) ...[
            Material(
              color: selected == n.id ? const Color(0xffe4f4e9) : Colors.white,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: onSelect == null ? null : () => onSelect!(n.id),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: highlight.contains(n.id)
                          ? emerald
                          : const Color(0xffdce5dd),
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(nodeIcon(n.type), color: nodeColor(n.type)),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  n.label,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  flowTypeLabels[n.type] ?? n.type,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (onSelect != null)
                            Icon(
                              selected == n.id
                                  ? Icons.check_circle
                                  : Icons.chevron_right,
                              color: emerald,
                              size: 18,
                            ),
                        ],
                      ),
                      for (final e in graph.edges.where((e) => e.from == n.id))
                        Padding(
                          padding: const EdgeInsets.only(top: 5, left: 32),
                          child: Text(
                            '↳ ${handleLabel(e.handle)} · ${graph.node(e.to)?.label ?? 'Destino indisponível'}',
                            style: TextStyle(
                              fontSize: 11,
                              color: e.handle == 'no'
                                  ? const Color(0xffb77536)
                                  : emerald,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 7),
          ],
        ],
      );
    }
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xfff5f8f5),
        border: Border.all(color: const Color(0xffdce5dd)),
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: InteractiveViewer(
              constrained: false,
              minScale: .16,
              transformationController: transform,
              maxScale: 1.65,
              boundaryMargin: const EdgeInsets.all(70),
              child: SizedBox(
                width: layout.width,
                height: layout.height,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: CustomPaint(painter: _Edges(layout, highlight)),
                    ),
                    for (final n in graph.nodes)
                      Positioned.fromRect(
                        rect: layout.rects[n.id]!,
                        child: Material(
                          color: selected == n.id
                              ? const Color(0xffe4f4e9)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: onSelect == null
                                ? null
                                : () => onSelect!(n.id),
                            child: Container(
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color:
                                      selected == n.id ||
                                          highlight.contains(n.id)
                                      ? emerald
                                      : const Color(0xffbccdc2),
                                  width: selected == n.id ? 2 : 1,
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              padding: const EdgeInsets.all(9),
                              child: Row(
                                children: [
                                  Container(
                                    width: 30,
                                    height: 30,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: nodeColor(
                                        n.type,
                                      ).withValues(alpha: .12),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Icon(
                                      nodeIcon(n.type),
                                      color: nodeColor(n.type),
                                      size: 19,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          flowTypeLabels[n.type] ??
                                              n.type.toUpperCase(),
                                          style: TextStyle(
                                            color: nodeColor(n.type),
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        Text(
                                          n.label,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            height: 1.2,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            right: 9,
            top: 9,
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              elevation: 1,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Ajustar grafo à tela',
                    onPressed: () => fit(layout),
                    icon: const Icon(Icons.fit_screen_outlined, size: 19),
                  ),
                  IconButton(
                    tooltip: 'Zoom original',
                    onPressed: () => transform.value = Matrix4.identity(),
                    icon: const Icon(Icons.restart_alt, size: 19),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            right: 9,
            bottom: 9,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'Arraste e amplie o grafo',
                  style: TextStyle(fontSize: 10, color: muted),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
