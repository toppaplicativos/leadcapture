import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:file_selector/file_selector.dart' as fs;
import '../backend.dart';
import '../design.dart';
import 'lab_api.dart';

const _forest = Color(0xff143c30);
const _paper = Color(0xfff1f5ed);

class CreativeResultGallery extends StatefulWidget {
  const CreativeResultGallery({
    super.key,
    required this.api,
    required this.session,
    required this.brand,
    required this.job,
    required this.onBack,
  });
  final CreativeLabResultsBackend api;
  final Session session;
  final String brand;
  final LabJob job;
  final VoidCallback onBack;
  @override
  State<CreativeResultGallery> createState() => _CreativeResultGalleryState();
}

class _CreativeResultGalleryState extends State<CreativeResultGallery> {
  LabOutput? selected;
  LabResult? result;
  String? error;
  bool loading = false, saving = false;
  int epoch = 0;
  @override
  void initState() {
    super.initState();
    final first = widget.job.outputs
        .where((o) => o.status == 'completed')
        .firstOrNull;
    if (first != null) load(first);
  }

  @override
  void didUpdateWidget(covariant CreativeResultGallery old) {
    super.didUpdateWidget(old);
    if (old.brand != widget.brand ||
        old.session.token != widget.session.token ||
        old.job.id != widget.job.id) {
      epoch++;
      selected = null;
      result = null;
      error = null;
      loading = false;
      saving = false;
      final first = widget.job.outputs
          .where((o) => o.status == 'completed')
          .firstOrNull;
      if (first != null) load(first);
    }
  }

  Future<void> load(LabOutput o) async {
    if (o.status != 'completed') return;
    final n = ++epoch;
    setState(() {
      selected = o;
      result = null;
      error = null;
      loading = true;
    });
    try {
      final r = await widget.api.labResult(
        widget.session,
        widget.brand,
        widget.job,
        o,
      );
      if (!mounted || epoch != n) return;
      setState(() => result = r);
    } on ApiFailure catch (e) {
      if (mounted && epoch == n) setState(() => error = e.message);
    } catch (_) {
      if (mounted && epoch == n) {
        setState(
          () => error =
              'Não foi possível validar o arquivo. Tente recuperar novamente.',
        );
      }
    } finally {
      if (mounted && epoch == n) setState(() => loading = false);
    }
  }

  bool get canExport =>
      kIsWeb ||
      [
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      ].contains(defaultTargetPlatform);
  Future<void> export() async {
    final r = result;
    if (r == null || saving || !canExport) return;
    final n = epoch;
    setState(() => saving = true);
    try {
      final filename = 'LeadCapture-QA-${r.receipt}-${r.ordinal}.webp';
      final file = fs.XFile.fromData(
        r.bytes,
        name: filename,
        mimeType: 'image/webp',
        length: r.bytes.length,
      );
      if (kIsWeb) {
        await file.saveTo(filename);
      } else {
        final loc = await fs.getSaveLocation(suggestedName: filename);
        if (loc == null || !mounted || n != epoch) return;
        await file.saveTo(loc.path);
      }
      if (mounted && n == epoch) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Arquivo QA entregue ao sistema.')),
        );
      }
    } catch (_) {
      if (mounted && n == epoch) {
        setState(
          () =>
              error = 'Não foi possível exportar o arquivo neste dispositivo.',
        );
      }
    } finally {
      if (mounted && n == epoch) setState(() => saving = false);
    }
  }

  Widget card(Widget child) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(21),
    ),
    padding: const EdgeInsets.all(16),
    child: child,
  );
  String label(LabOutput o) => '${o.format} · V${o.variation}';
  Widget piece(LabOutput o, bool compact) {
    final active = selected?.ordinal == o.ordinal;
    final available = o.status == 'completed';
    return InkWell(
      key: ValueKey('result-piece-${o.ordinal}'),
      onTap: available && !saving ? () => load(o) : null,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: compact ? 132 : null,
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: active ? _paper : Colors.white,
          border: Border.all(
            color: active ? emerald : line,
            width: active ? 1.5 : 1,
          ),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(
              available ? Icons.image_outlined : Icons.hourglass_empty,
              color: available ? _forest : muted,
              size: 22,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label(o),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                    ),
                  ),
                  Text(
                    available
                        ? (o.withText ? 'Com texto' : 'Sem texto')
                        : 'Sem arquivo',
                    style: const TextStyle(color: muted, fontSize: 10),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget selector(bool wide) => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          wide
              ? 'Coleção do lote'
              : 'Peças • ${widget.job.done}/${widget.job.outputs.length}',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 17,
            color: _forest,
          ),
        ),
        if (wide) const SizedBox(height: 4),
        if (wide)
          Text(
            '${widget.job.done} de ${widget.job.outputs.length} peças disponíveis',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
        const SizedBox(height: 12),
        if (wide)
          for (final o in widget.job.outputs)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: piece(o, false),
            )
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final o in widget.job.outputs)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: piece(o, true),
                  ),
              ],
            ),
          ),
      ],
    ),
  );
  Widget preview(bool wide) => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                selected == null ? 'Escolha uma peça' : label(selected!),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: _forest,
                ),
              ),
            ),
            const Chip(
              avatar: Icon(Icons.science_outlined, size: 15),
              label: Text('QA · local', style: TextStyle(fontSize: 11)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          height: wide ? 345 : 250,
          decoration: BoxDecoration(
            color: _paper,
            borderRadius: BorderRadius.circular(16),
          ),
          clipBehavior: Clip.antiAlias,
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : result != null
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: Image.memory(
                    key: const Key("lab-result-image"),
                    result!.bytes,
                    fit: BoxFit.contain,
                    gaplessPlayback: false,
                    frameBuilder: (context, child, frame, synchronous) =>
                        synchronous || frame != null
                        ? child
                        : const Center(
                            child: Icon(
                              Icons.image_outlined,
                              color: muted,
                              size: 38,
                            ),
                          ),
                    errorBuilder: (c, e, s) =>
                        const Center(child: Text('Imagem inválida.')),
                  ),
                )
              : Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.image_not_supported_outlined,
                        size: 36,
                        color: muted,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Arquivo não confirmado',
                        style: TextStyle(color: muted),
                      ),
                      if (selected != null)
                        TextButton(
                          onPressed: () => load(selected!),
                          child: const Text('Recuperar arquivo'),
                        ),
                    ],
                  ),
                ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              error!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          ),
        if (result != null) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(Icons.verified_outlined, color: emerald, size: 20),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'Integridade conferida · ${result!.width} × ${result!.height} · WebP',
                  style: const TextStyle(
                    color: emerald,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Recibo ${result!.receipt}',
            style: const TextStyle(fontSize: 11, color: muted),
          ),
          Text(
            'SHA-256 ${result!.sha.substring(0, 16)}… · ${(result!.bytes.length / 1024).toStringAsFixed(1)} KB',
            style: const TextStyle(fontSize: 11, color: muted),
          ),
          const SizedBox(height: 14),
          if (canExport)
            FilledButton.icon(
              onPressed: saving ? null : export,
              icon: const Icon(Icons.download_outlined),
              label: Text(saving ? 'Exportando…' : 'Exportar arquivo QA'),
            )
          else
            const Text(
              'Salvo na coleção privada de testes. Exportação nativa será homologada no dispositivo.',
              style: TextStyle(color: muted, fontSize: 11),
            ),
        ],
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, b) {
      final wide = b.maxWidth >= 720;
      return ListView(
        key: const Key('lab-results-scroll'),
        padding: EdgeInsets.all(wide ? 22 : 14),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key("lab-results-back"),
              onPressed: widget.onBack,
              icon: const Icon(Icons.arrow_back),
              label: const Text('Central de geração'),
            ),
          ),
          Container(
            padding: EdgeInsets.all(wide ? 18 : 14),
            decoration: BoxDecoration(
              color: _forest,
              borderRadius: BorderRadius.circular(21),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'ATLAS CLOUD / HOMOLOGAÇÃO',
                  style: TextStyle(
                    color: Color(0xffb8d3b9),
                    fontSize: 10,
                    letterSpacing: 1,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Resultados',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: wide ? 26 : 23,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  widget.job.title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Arte QA local · não gerada pelo Atlas · sem cobrança.',
                  style: TextStyle(color: Color(0xffdae7d8), fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: selector(true)),
                const SizedBox(width: 14),
                Expanded(flex: 7, child: preview(true)),
              ],
            )
          else ...[
            selector(false),
            const SizedBox(height: 12),
            preview(false),
          ],
          const SizedBox(height: 14),
          card(
            const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.lock_outline, color: _forest),
                SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Arquivo privado',
                        style: TextStyle(
                          color: _forest,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Recuperação pelo mesmo recibo. A coleção QA não alimenta a vitrine nem o Instagram. A execução real exige orçamento confirmado.',
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
