import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import 'api.dart';

/// Never returns a recipient list or an approval token. The report belongs
/// to a single, saved campaign revision and a single registered account.
class AudienceReviewDialog extends StatefulWidget {
  const AudienceReviewDialog({
    super.key,
    required this.api,
    required this.session,
    required this.brand,
    required this.plan,
  });
  final CampaignBackend api;
  final Session session;
  final String brand;
  final CampaignPlan plan;

  @override
  State<AudienceReviewDialog> createState() => _AudienceReviewDialogState();
}

class _AudienceReviewDialogState extends State<AudienceReviewDialog> {
  AudienceOptions? options;
  AudiencePreview? result;
  String? instance, error;
  bool loading = true, checking = false;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final g = ++generation;
    setState(() {
      options = null;
      result = null;
      instance = null;
      error = null;
      loading = true;
      checking = false;
    });
    try {
      final o = await widget.api.audienceOptions(
        widget.session,
        widget.brand,
        widget.plan,
      );
      if (mounted && generation == g) setState(() => options = o);
    } catch (e) {
      if (mounted && generation == g) {
        setState(
          () => error = e is ApiFailure
              ? e.message
              : 'Não foi possível consultar as fontes.',
        );
      }
    } finally {
      if (mounted && generation == g) setState(() => loading = false);
    }
  }

  Future<void> check() async {
    final selected = instance;
    if (checking ||
        selected == null ||
        !(options?.instances.any((i) => i.id == selected && i.available) ??
            false)) {
      return;
    }
    final g = ++generation;
    setState(() {
      checking = true;
      result = null;
      error = null;
    });
    try {
      final report = await widget.api.audiencePreview(
        widget.session,
        widget.brand,
        widget.plan,
        selected,
      );
      if (mounted && generation == g && selected == instance) {
        setState(() => result = report);
      }
    } catch (e) {
      if (mounted && generation == g) {
        setState(
          () => error = e is ApiFailure
              ? e.message
              : 'Não foi possível conferir o público.',
        );
      }
    } finally {
      if (mounted && generation == g) setState(() => checking = false);
    }
  }

  Widget kpi(String title, int number, {Color color = emerald}) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$number',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          Text(
            title,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    ),
  );

  Widget resultCard(AudiencePreview r) {
    final n = r.counts;
    final excluded = n['unique_phones']! - n['eligible']!;
    final checked = DateTime.parse(r.checkedAt).toLocal();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 18),
        Row(
          children: [
            const Icon(Icons.verified_outlined, color: emerald),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Resultado da conferência',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            kpi('Com opt-in comprovado', n['eligible']!),
            const SizedBox(width: 8),
            kpi('Excluídos', excluded, color: const Color(0xff95611a)),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            kpi('Dentro do teto', r.planned),
            const SizedBox(width: 8),
            kpi('Dias mínimos teóricos', r.minimumDays),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          '${n['records']} registros • ${n['unique_phones']} números únicos',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 5),
        Text(
          'Duplicatas consolidadas: ${n['duplicates']} · Sem número internacional válido: ${n['invalid_phone']} · Acima do teto: ${r.aboveCap}',
          style: const TextStyle(fontSize: 12, color: muted),
        ),
        const SizedBox(height: 12),
        const Text(
          'Por que foram excluídos',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 5),
        for (final e in audienceReasons.entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                const Icon(Icons.lock_outline, size: 15, color: muted),
                const SizedBox(width: 8),
                Expanded(child: Text(e.value)),
                Text(
                  '${n[e.key]}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
        const Divider(),
        Text(
          'Conferido às ${checked.hour.toString().padLeft(2, '0')}:${checked.minute.toString().padLeft(2, '0')} · versão ${widget.plan.version}',
          style: const TextStyle(color: muted, fontSize: 12),
        ),
        const SizedBox(height: 5),
        const Text(
          'Conferência integral do segmento dentro do limite de análise. A conta consta como conectada no cadastro; autorização do canal, cotas e nova conferência antes de cada envio ainda são obrigatórias. Nenhum disparo foi liberado.',
          style: TextStyle(fontSize: 12, color: muted),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.plan;
    final s = p.strategy!;
    final o = options;
    final wide = MediaQuery.sizeOf(context).width >= 1160;
    final mobile = MediaQuery.sizeOf(context).width < 600;
    final setup = <Widget>[
      Text(
        p.title,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 4),
      Text(
        '${campaignSegments[s.segment]} · versão ${p.version} · limite ${s.audienceCap}',
        style: const TextStyle(color: muted, fontSize: 12),
      ),
      const SizedBox(height: 13),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: emerald.withValues(alpha: .07),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Row(
          children: [
            Icon(Icons.shield_outlined, color: emerald),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Somente leitura. Não exporta números, cria listas nem agenda mensagens.',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      if (loading)
        const LinearProgressIndicator()
      else if (o != null) ...[
        const Text(
          'Canais do planejamento',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final ch in o.channels)
              Chip(
                avatar: Icon(
                  ch['available'] == true
                      ? Icons.shield_outlined
                      : Icons.lock_outline,
                  size: 16,
                ),
                label: Text(
                  '${campaignChannels[ch['channel']]} · ${ch['available'] == true ? 'Conferência suportada' : 'Evidência pendente'}',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (o.state != 'ready')
          Text(switch (o.state) {
            'pilot_disabled' =>
              'Conferência ainda não habilitada para esta organização.',
            'sources_unavailable' =>
              'Fontes de comprovação ou bloqueio indisponíveis.',
            'unsupported_channels' =>
              'Os canais deste plano ainda não possuem comprovação validada.',
            _ => 'Quantidade de contas excede o limite de revisão.',
          })
        else ...[
          const Text(
            'Conta WhatsApp',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          if (o.instances.isEmpty)
            const Text('Nenhuma conta cadastrada nesta organização.')
          else
            DropdownButtonFormField<String>(
              initialValue: instance,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Selecione uma conta',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final i in o.instances)
                  DropdownMenuItem(
                    value: i.id,
                    enabled: i.available,
                    child: Text(
                      '${i.name.isEmpty ? 'Conta' : i.name} · ${i.available ? 'Conectada (cadastro)' : 'Indisponível'}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: checking
                  ? null
                  : (v) => setState(() {
                      generation++;
                      instance = v;
                      result = null;
                      error = null;
                    }),
            ),
          const SizedBox(height: 6),
          const Text(
            'Estado cadastrado; autorização do canal ainda pendente.',
            style: TextStyle(fontSize: 11, color: muted),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: instance == null || checking ? null : check,
              icon: checking
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.fact_check_outlined),
              label: Text(
                checking
                    ? 'Conferindo...'
                    : result == null
                    ? 'Conferir público'
                    : 'Atualizar conferência',
              ),
            ),
          ),
        ],
      ],
      if (error != null) ...[
        const SizedBox(height: 10),
        Text(error!, style: const TextStyle(color: Color(0xff9b3434))),
        TextButton(
          onPressed: checking || loading ? null : load,
          child: const Text('Recarregar fontes'),
        ),
      ],
    ];
    final content = Column(
      mainAxisSize: wide || mobile ? MainAxisSize.max : MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 15, 10, 10),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: emerald.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(Icons.people_alt_outlined, color: emerald),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Revisão do público',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      'Elegibilidade por consentimento',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Fechar revisão',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Flexible(
          fit: wide || mobile ? FlexFit.tight : FlexFit.loose,
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 390,
                      child: SingleChildScrollView(
                        key: const ValueKey('audience-scroll'),
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: setup,
                        ),
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: SingleChildScrollView(
                        key: const ValueKey('audience-report-scroll'),
                        padding: const EdgeInsets.fromLTRB(24, 5, 24, 20),
                        child: result != null
                            ? resultCard(result!)
                            : Padding(
                                padding: const EdgeInsets.only(top: 42),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Container(
                                      width: 76,
                                      height: 76,
                                      decoration: BoxDecoration(
                                        color: emerald.withValues(alpha: .08),
                                        borderRadius: BorderRadius.circular(24),
                                      ),
                                      child: const Icon(
                                        Icons.fact_check_outlined,
                                        color: emerald,
                                        size: 36,
                                      ),
                                    ),
                                    const SizedBox(height: 18),
                                    const Text(
                                      'Público sob controle',
                                      style: TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    const Text(
                                      'Escolha a conta e confira os critérios de elegibilidade.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: muted),
                                    ),
                                    const SizedBox(height: 24),
                                    for (final item in [
                                      'Consentimento comprovado',
                                      'Descadastro e revogação',
                                      'Duplicatas e limites',
                                    ])
                                      Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.shield_outlined,
                                              size: 18,
                                              color: emerald,
                                            ),
                                            const SizedBox(width: 8),
                                            Text(item),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                      ),
                    ),
                  ],
                )
              : SingleChildScrollView(
                  key: const ValueKey('audience-scroll'),
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ...setup,
                      if (result != null) resultCard(result!),
                    ],
                  ),
                ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              const Icon(Icons.lock_outline, size: 17, color: muted),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Envio bloqueado · revisão informativa',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Concluir'),
              ),
            ],
          ),
        ),
      ],
    );
    return mobile
        ? Dialog.fullscreen(child: SafeArea(child: content))
        : Dialog(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: wide ? 1050 : 680,
                maxHeight: MediaQuery.sizeOf(context).height * .88,
                minHeight: wide ? MediaQuery.sizeOf(context).height * .82 : 0,
              ),
              child: content,
            ),
          );
  }
}
