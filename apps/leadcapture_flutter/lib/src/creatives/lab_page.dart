import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../instagram/composer_api.dart' show composerOperation;
import 'api.dart';
import 'lab_api.dart';
import 'lab_results.dart';

const labForest = Color(0xff143c30);
Widget labBox(Widget c, {Color background = Colors.white}) => Container(
  padding: const EdgeInsets.all(16),
  decoration: BoxDecoration(
    color: background,
    border: Border.all(color: line),
    borderRadius: BorderRadius.circular(18),
  ),
  child: c,
);
const states = {
  'queued': ('Na fila', Color(0xff3174b0)),
  'accepted': ('Aceite registrado', Color(0xffb17c16)),
  'completed': ('Concluído', emerald),
  'partial': ('Parcial', Color(0xffa8660b)),
  'uncertain': ('Aceite incerto', Color(0xffb94242)),
  'cancelled': ('Cancelado', muted),
  'stale': ('Proposta desatualizada', muted),
  'reserved': ('Reservado', Color(0xff3174b0)),
  'rejected': ('Não aceito', muted),
  'planned': ('Planejado', muted),
};
Widget statusBadge(String status) {
  final v = states[status] ?? ('Indisponível', muted);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: v.$2.withAlpha(20),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      v.$1,
      style: TextStyle(fontSize: 11, color: v.$2, fontWeight: FontWeight.w700),
    ),
  );
}

class CreativeLabPage extends StatefulWidget {
  const CreativeLabPage({
    super.key,
    required this.api,
    required this.session,
    required this.brand,
    required this.drafts,
    this.initialDraft,
  });
  final CreativeLabBackend? api;
  final Session session;
  final String brand;
  final List<CreativeDraft> drafts;
  final CreativeDraft? initialDraft;
  @override
  State<CreativeLabPage> createState() => _CreativeLabPageState();
}

class _CreativeLabPageState extends State<CreativeLabPage> {
  LabSnapshot? snapshot;
  LabQuote? quote;
  LabJob? selectedJob;
  CreativeDraft? selectedDraft;
  String? error, operation;
  bool loading = true, busy = false;
  int epoch = 0;
  String scenario = 'normal';
  int mobilePane = 0;
  bool showResults = false;
  @override
  void initState() {
    super.initState();
    selectedDraft = widget.initialDraft;
    load();
  }

  Future<void> load() async {
    final n = ++epoch;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      if (widget.api == null) throw const ApiFailure('Central indisponível.');
      final s = await widget.api!.labList(widget.session, widget.brand);
      if (!mounted || n != epoch) return;
      setState(() {
        snapshot = s;
        if (selectedJob != null) {
          selectedJob =
              s.jobs.where((x) => x.id == selectedJob!.id).firstOrNull ??
              selectedJob;
        }
      });
    } on ApiFailure catch (e) {
      if (mounted && n == epoch) setState(() => error = e.message);
    } catch (_) {
      if (mounted && n == epoch) {
        setState(() => error = 'Não foi possível carregar a central.');
      }
    } finally {
      if (mounted && n == epoch) setState(() => loading = false);
    }
  }

  Future<void> plan() async {
    final d = selectedDraft;
    if (d == null || busy || widget.api == null) return;
    final n = ++epoch;
    setState(() {
      busy = true;
      error = null;
      quote = null;
      operation = null;
    });
    try {
      final q = await widget.api!.labQuote(
        widget.session,
        widget.brand,
        d.id,
        d.revision,
      );
      if (!mounted || epoch != n || selectedDraft?.id != d.id) return;
      setState(() => quote = q);
    } on ApiFailure catch (e) {
      if (mounted && n == epoch) setState(() => error = e.message);
    } catch (_) {
      if (mounted && n == epoch) {
        setState(() => error = 'Proposta não confirmada.');
      }
    } finally {
      if (mounted && n == epoch) setState(() => busy = false);
    }
  }

  Future<void> prepare() async {
    final q = quote;
    if (q == null || busy || widget.api == null) return;
    if (operation == null) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Aprovar simulação?'),
          content: Text(
            '${q.units} unidades fictícias serão reservadas. Não será chamado o Atlas nem haverá cobrança real.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Voltar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Confirmar simulação'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
    }
    final op = operation ?? composerOperation();
    setState(() {
      busy = true;
      error = null;
      operation = op;
    });
    try {
      final j = await widget.api!.labPrepare(
        widget.session,
        widget.brand,
        q,
        op,
      );
      if (!mounted) return;
      setState(() {
        selectedJob = j;
        mobilePane = 1;
        quote = null;
        operation = null;
      });
      await load();
    } on ApiFailure catch (e) {
      if (mounted) {
        setState(() {
          error = e.message;
          if (e.status == 403 || e.status == 409) {
            operation = null;
            quote = null;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Reserva não confirmada. Retome a mesma operação.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> execute(String action) async {
    final j = selectedJob;
    if (j == null || busy || widget.api == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final r = await widget.api!.labRun(
        widget.session,
        widget.brand,
        j.id,
        action,
      );
      if (!mounted) return;
      setState(() => selectedJob = r);
      await load();
    } on ApiFailure catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              error = 'Resposta não confirmada. Atualize antes de outra ação.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget metric(String name, int value, Color color) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: color.withAlpha(12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$value',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 22,
              color: color,
            ),
          ),
          Text(name, style: const TextStyle(color: muted, fontSize: 10)),
        ],
      ),
    ),
  );
  Widget balance(LabBalance b) => labBox(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Créditos de laboratório',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
            ),
            Text(b.period, style: const TextStyle(color: muted, fontSize: 11)),
            IconButton(
              key: const Key('lab-refresh'),
              tooltip: 'Atualizar laboratório',
              onPressed: busy || loading ? null : load,
              icon: const Icon(Icons.refresh, size: 18),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            metric('Disponíveis', b.available, emerald),
            const SizedBox(width: 6),
            metric('Reservados', b.reserved, const Color(0xffb17c16)),
            const SizedBox(width: 6),
            metric('Concluídos', b.used, const Color(0xff3174b0)),
          ],
        ),
        const SizedBox(height: 10),
        LinearProgressIndicator(
          value: (b.used + b.reserved) / b.quota,
          backgroundColor: line,
          color: labForest,
        ),
        const SizedBox(height: 6),
        Text(
          'Limite fictício: ${b.quota} · período UTC',
          style: const TextStyle(color: muted, fontSize: 11),
        ),
      ],
    ),
  );
  Widget models(List<LabMap> values) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final m in values)
        Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: Row(
            children: [
              Icon(
                m['function_key'] == 'image.product.studio'
                    ? Icons.image_outlined
                    : Icons.short_text,
                color: labForest,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      m['function_key'] == 'image.product.studio'
                          ? 'Imagem · Atlas Cloud'
                          : 'Direção criativa · Atlas Cloud',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      m['model'].toString(),
                      style: const TextStyle(fontSize: 11, color: muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
    ],
  );
  Widget planPanel() => labBox(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Planejar geração',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 5),
        const Text(
          'Use uma versão salva do criativo.',
          style: TextStyle(color: muted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        if (widget.drafts.isEmpty)
          const Text(
            'Salve primeiro um rascunho no editor.',
            style: TextStyle(color: muted),
          )
        else
          DropdownButtonFormField<String>(
            key: const Key('lab-draft'),
            isExpanded: true,
            initialValue: selectedDraft?.id,
            decoration: const InputDecoration(labelText: 'Rascunho'),
            items: [
              for (final d in widget.drafts)
                DropdownMenuItem(
                  value: d.id,
                  child: Text(
                    '${d.brief.headline} · v${d.revision}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: busy || operation != null
                ? null
                : (id) => setState(() {
                    selectedDraft = widget.drafts.firstWhere((d) => d.id == id);
                    quote = null;
                    operation = null;
                    error = null;
                  }),
          ),
        const SizedBox(height: 10),
        if (quote == null)
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('lab-quote'),
              onPressed: busy || selectedDraft == null ? null : plan,
              icon: const Icon(Icons.calculate_outlined),
              label: const Text('Preparar proposta'),
            ),
          ),
        if (quote != null) ...[
          const Divider(height: 24),
          Text(
            '${quote!.units} peças planejadas',
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: labForest,
            ),
          ),
          const Text(
            '1 unidade fictícia por peça',
            style: TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          models(quote!.models),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              for (final f in quote!.outputs.map((x) => x.format).toSet())
                Chip(
                  label: Text(
                    '$f · ${quote!.outputs.where((x) => x.format == f).length}',
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Disponíveis: ${quote!.balance.available} unidades · 0 créditos reais',
            style: const TextStyle(
              color: emerald,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 11),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('lab-prepare'),
              onPressed: busy || quote!.units > quote!.balance.available
                  ? null
                  : prepare,
              icon: const Icon(Icons.check_circle_outline),
              label: Text(
                operation != null ? 'Recuperar reserva' : 'Aprovar simulação',
              ),
            ),
          ),
          if (operation == null)
            TextButton(
              onPressed: busy ? null : () => setState(() => quote = null),
              child: const Text('Revisar proposta'),
            ),
        ],
      ],
    ),
  );
  Widget jobsPanel() => labBox(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Fila de geração',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
              ),
            ),
            Text(
              '${snapshot?.jobs.length ?? 0}',
              style: const TextStyle(color: muted),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (snapshot?.jobs.isEmpty ?? true)
          const Text(
            'As simulações reservadas aparecerão aqui.',
            style: TextStyle(color: muted, fontSize: 12),
          ),
        for (final j in snapshot?.jobs ?? <LabJob>[])
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: ListTile(
              key: ValueKey('lab-job-${j.id}'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 9,
                vertical: 4,
              ),
              selected: selectedJob?.id == j.id,
              selectedTileColor: const Color(0xffeef3ed),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
                side: const BorderSide(color: line),
              ),
              leading: const Icon(Icons.layers_outlined, color: labForest),
              title: Text(
                j.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: Text(
                '${j.done}/${j.outputs.length} · v${j.revision} · ${j.period}',
                style: const TextStyle(fontSize: 11),
              ),
              trailing: statusBadge(j.status),
              onTap: busy ? null : () => setState(() => selectedJob = j),
            ),
          ),
        if (snapshot?.more == true)
          const Text(
            'Mostrando os 50 lotes mais recentes.',
            style: TextStyle(color: muted, fontSize: 11),
          ),
      ],
    ),
  );
  Widget detail(LabJob j) => labBox(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                j.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            statusBadge(j.status),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          'Versão ${j.revision} · ${j.done}/${j.outputs.length} resultados simulados',
          style: const TextStyle(color: muted, fontSize: 12),
        ),
        const SizedBox(height: 9),
        LinearProgressIndicator(
          value: j.done / j.outputs.length,
          color: emerald,
          backgroundColor: line,
        ),
        const SizedBox(height: 12),
        if (j.status == 'queued') ...[
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: scenario,
            decoration: const InputDecoration(labelText: 'Cenário de teste'),
            items: const [
              DropdownMenuItem(value: 'normal', child: Text('Fluxo normal')),
              DropdownMenuItem(
                value: 'partial',
                child: Text('Resultados parciais'),
              ),
              DropdownMenuItem(
                value: 'lost_ack',
                child: Text('Resposta perdida após aceite'),
              ),
              DropdownMenuItem(value: 'unknown', child: Text('Aceite incerto')),
            ],
            onChanged: busy ? null : (v) => setState(() => scenario = v!),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('lab-execute'),
              onPressed: busy ? null : () => execute(scenario),
              icon: const Icon(Icons.play_circle_outline),
              label: const Text('Executar teste'),
            ),
          ),
          TextButton(
            onPressed: busy ? null : () => execute('cancel'),
            child: const Text('Cancelar antes da tentativa'),
          ),
        ],
        if (j.status == 'accepted') ...[
          const Text(
            'Aceite já registrado. Recupere os recibos sem repetir a tentativa.',
            style: TextStyle(fontSize: 12, color: muted),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('lab-recover'),
              onPressed: busy ? null : () => execute('recover'),
              icon: const Icon(Icons.history),
              label: const Text('Recuperar resultados'),
            ),
          ),
        ],
        if (j.status == 'uncertain')
          const Padding(
            padding: EdgeInsets.only(bottom: 9),
            child: Text(
              'Aceite sem confirmação: a unidade permanece reservada. Não repetir ou devolver automaticamente.',
              style: TextStyle(fontSize: 12, color: Colors.redAccent),
            ),
          ),
        if (j.status == 'stale')
          const Padding(
            padding: EdgeInsets.only(bottom: 9),
            child: Text(
              'Proposta desatualizada. Nenhuma tentativa executada.',
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ),
        if (j.done > 0 && widget.api is CreativeLabResultsBackend)
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('lab-open-results'),
              onPressed: busy ? null : () => setState(() => showResults = true),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Abrir coleção de resultados'),
            ),
          ),
        const Divider(height: 24),
        const Text(
          'Peças e recibos',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        for (final o in j.outputs)
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xfff6f8f5),
                border: Border.all(color: line),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: o.status == 'completed'
                          ? const Color(0xffdeeee4)
                          : Colors.white,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      o.status == 'completed'
                          ? Icons.check_circle_outline
                          : Icons.crop_free,
                      color: labForest,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${o.format} · V${o.variation} · ${o.withText ? 'Com texto' : 'Sem texto'}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          o.receipt == null
                              ? 'Tentativas: ${o.attempts}'
                              : 'Recibo QA: ${o.receipt!.substring(0, 10)}…',
                          style: const TextStyle(fontSize: 10, color: muted),
                        ),
                      ],
                    ),
                  ),
                  statusBadge(o.status),
                ],
              ),
            ),
          ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (c, b) {
      if (showResults &&
          selectedJob != null &&
          widget.api is CreativeLabResultsBackend) {
        return CreativeResultGallery(
          key: ValueKey('${widget.brand}:${selectedJob!.id}'),
          api: widget.api as CreativeLabResultsBackend,
          session: widget.session,
          brand: widget.brand,
          job: selectedJob!,
          onBack: () => setState(() => showResults = false),
        );
      }
      final wide = b.maxWidth >= 760;
      if (loading && snapshot == null) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot == null) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(error ?? 'Laboratório indisponível.'),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: load,
                  child: const Text('Tentar novamente'),
                ),
              ],
            ),
          ),
        );
      }
      final left = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          balance(snapshot!.balance),
          const SizedBox(height: 12),
          planPanel(),
        ],
      );
      final right = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          jobsPanel(),
          if (selectedJob != null) ...[
            const SizedBox(height: 12),
            detail(selectedJob!),
          ],
        ],
      );
      final content = ListView(
        key: ValueKey(wide ? 'lab-wide' : 'lab-mobile-$mobilePane'),
        padding: EdgeInsets.all(b.maxWidth < 600 ? 14 : 24),
        children: [
          if (wide || mobilePane == 0)
            labBox(
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'ATLAS CLOUD / HOMOLOGAÇÃO',
                          style: TextStyle(
                            color: Color(0xffb8d3b9),
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1,
                          ),
                        ),
                        const SizedBox(height: 7),
                        const Text(
                          'Central de geração',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.7,
                          ),
                        ),
                        const SizedBox(height: 7),
                        const Text(
                          'Simule lotes, reservas e recuperação. Nenhuma cobrança real.',
                          style: TextStyle(
                            color: Color(0xffdae7d8),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 7),
                  const Icon(
                    Icons.auto_awesome_outlined,
                    size: 35,
                    color: Color(0xffe4c58d),
                  ),
                ],
              ),
              background: labForest,
            ),
          const SizedBox(height: 13),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                error!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
            ),
          if (busy || loading) const LinearProgressIndicator(),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: left),
                const SizedBox(width: 15),
                Expanded(flex: 6, child: right),
              ],
            )
          else if (mobilePane == 0)
            left
          else ...[
            balance(snapshot!.balance),
            const SizedBox(height: 12),
            right,
          ],
        ],
      );
      return wide
          ? content
          : Column(
              children: [
                Expanded(child: content),
                NavigationBar(
                  height: 66,
                  selectedIndex: mobilePane,
                  onDestinationSelected: busy
                      ? null
                      : (v) => setState(() => mobilePane = v),
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.tune),
                      label: 'Planejar',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.list_alt_outlined),
                      label: 'Fila e resultados',
                    ),
                  ],
                ),
              ],
            );
    },
  );
}
