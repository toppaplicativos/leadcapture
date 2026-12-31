import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'controller.dart';

const _paper = Color(0xfff4f7f4),
    _border = Color(0xffdfe7df),
    _mint = Color(0xffe4f4e9);
IconData kindIcon(String k) => switch (k) {
  'network' => Icons.handshake_outlined,
  'programs' => Icons.account_tree_outlined,
  'applications' => Icons.assignment_ind_outlined,
  'sales' => Icons.receipt_long_outlined,
  _ => Icons.account_balance_wallet_outlined,
};
String _date(dynamic raw) {
  final d = DateTime.tryParse(str(raw))?.toLocal();
  return d == null
      ? '—'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

class AffiliatesPage extends StatefulWidget {
  const AffiliatesPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.api,
    required this.onLogout,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final AffiliateBackend api;
  final Future<void> Function() onLogout;
  @override
  State<AffiliatesPage> createState() => _AffiliatesPageState();
}

class _AffiliatesPageState extends State<AffiliatesPage> {
  late final c = AffiliateController(
    widget.session,
    widget.workspace,
    widget.api,
  )..initialize();
  final search = TextEditingController();
  String filter = 'all';
  @override
  void initState() {
    super.initState();
    search.addListener(redraw);
  }

  void redraw() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    search.dispose();
    c.dispose();
    super.dispose();
  }

  void snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<bool> canLeave() async {
    if (c.writing || c.pending != null) {
      snack('Confirme o recibo antes de mudar de tela.');
      return false;
    }
    if (!c.dirty) return true;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Descartar anotação?'),
            content: const Text('As alterações ainda não foram salvas.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Continuar editando'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Descartar'),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> close() async {
    if (await canLeave() && mounted) c.close(discard: true);
  }

  Future<void> switchKind(String k) async {
    if (k == c.kind) return;
    if (await canLeave() && mounted) {
      c.close(discard: true);
      search.clear();
      setState(() => filter = 'all');
      await c.selectKind(k);
    }
  }

  Future<void> navigate(String path) async {
    if (path == '/afiliados') return;
    if (c.writing || c.pending != null) {
      await canLeave();
      return;
    }
    // Do not clear a draft/detail before a route actually replaces this page.
    await openDesktopDestination(
      context,
      path: path,
      currentPath: '/afiliados',
      session: widget.session,
      access: c.access,
      enabled: c.ready,
      confirmLeave: () async => await canLeave() && mounted && c.ready,
    );
  }

  Future<void> brand() async {
    if (!await canLeave() || !mounted) return;
    final b = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Organização')),
            for (final b in c.brands)
              ListTile(
                title: Text(b.name),
                leading: const Icon(Icons.business_outlined),
                trailing: b.id == c.brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                enabled: b.available,
                onTap: b.available ? () => Navigator.pop(ctx, b) : null,
              ),
          ],
        ),
      ),
    );
    if (mounted && b != null && b.id != c.brand?.id) {
      c.close(discard: true);
      search.clear();
      setState(() => filter = 'all');
      await c.initialize(b);
    }
  }

  Future<void> confirmReview() async {
    final d = c.detail;
    if (d == null || !c.editable || !c.dirty || c.note.trim().isEmpty) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Salvar anotação interna?'),
        content: Text(
          '${d.item.title} • ${reviewDispositions[c.disposition]}. Não aprova candidatura, comissão ou pagamento e não envia mensagens.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar anotação'),
          ),
        ],
      ),
    );
    if (yes == true &&
        mounted &&
        c.detail?.item.id == d.item.id &&
        c.detail?.entityRevision == d.entityRevision) {
      await c.save();
    }
  }

  Widget panel(
    Widget child, {
    Color color = Colors.white,
    EdgeInsets padding = const EdgeInsets.all(14),
  }) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color,
      border: Border.all(color: _border),
      borderRadius: BorderRadius.circular(16),
    ),
    child: child,
  );
  Widget title(String a, [String? b]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        a,
        style: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w800,
          height: 1.2,
        ),
      ),
      if (b != null) ...[
        const SizedBox(height: 4),
        Text(
          b,
          style: const TextStyle(fontSize: 12, color: muted, height: 1.4),
        ),
      ],
    ],
  );
  Widget notice(
    String msg, {
    IconData icon = Icons.info_outline,
    Color color = _mint,
  }) => panel(
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: emerald, size: 19),
        const SizedBox(width: 9),
        Expanded(
          child: Text(msg, style: const TextStyle(fontSize: 12, height: 1.4)),
        ),
      ],
    ),
    color: color,
    padding: const EdgeInsets.all(12),
  );
  Widget badge(String value, {Color color = _mint}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Text(
      value,
      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
    ),
  );
  Widget metric(String label, String value, IconData icon) => panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 19, color: emerald),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
          ),
        ),
        Text(label, style: const TextStyle(fontSize: 11, color: muted)),
      ],
    ),
    padding: const EdgeInsets.all(12),
  );
  Widget top(bool compact) => Container(
    color: Colors.white,
    padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 20, vertical: 10),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Voltar ao assistente',
          onPressed: () => navigate('/assistente'),
          icon: const Icon(Icons.arrow_back),
        ),
        const Icon(Icons.handshake_outlined, color: emerald),
        const SizedBox(width: 7),
        const Expanded(
          child: Text(
            'Afiliados',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
        ),
        IconButton(
          key: const Key('affiliate-management-native'),
          tooltip: 'Gestão de programas e materiais',
          onPressed: () => navigate('/afiliados/gestao'),
          icon: const Icon(Icons.tune_outlined),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: compact ? 150 : 270),
          child: TextButton.icon(
            onPressed: brand,
            icon: const Icon(Icons.business_outlined, size: 18),
            label: Text(
              c.brand?.name ?? 'Organização',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        if (!compact)
          IconButton(
            tooltip: 'Sair',
            onPressed: () async {
              if (await canLeave()) {
                c.close(discard: true);
                await widget.onLogout();
              }
            },
            icon: const Icon(Icons.logout),
          ),
      ],
    ),
  );
  Widget tabs() => Container(
    width: double.infinity,
    alignment: Alignment.centerLeft,
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(14, 5, 14, 6),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final k in affiliateKinds.entries) ...[
            ChoiceChip(
              avatar: Icon(
                kindIcon(k.key),
                size: 17,
                color: c.kind == k.key ? emerald : muted,
              ),
              label: Text(k.value),
              selected: c.kind == k.key,
              showCheckmark: false,
              onSelected: (_) => switchKind(k.key),
              selectedColor: _mint,
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    ),
  );
  Widget skeleton() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      for (var i = 0; i < 6; i++)
        Container(
          height: i == 0 ? 48 : 90,
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: i == 0 ? _border : Colors.white,
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.all(15),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(width: 160, height: 16, color: _border),
          ),
        ),
    ],
  );
  Widget metrics() {
    final s = c.summary, m = s?.metrics(c.kind);
    final items = <String, String>{'Total registrado': '${m?['total'] ?? '—'}'};
    if (c.kind == 'network' || c.kind == 'programs') {
      items['Ativos'] = '${m?['active'] ?? '—'}';
    }
    if (c.kind == 'applications') {
      items['Pendentes'] = '${m?['pending'] ?? '—'}';
    }
    if (c.kind == 'sales') {
      items.addAll({
        'Total de pedidos': affiliateMoney(m?['placed_cents']),
        'Comissões pendentes': affiliateMoney(m?['pending_cents']),
        'Comissões aprovadas': affiliateMoney(m?['approved_cents']),
      });
    }
    if (c.kind == 'payouts') {
      items.addAll({
        'Solicitados': affiliateMoney(m?['requested_cents']),
        'Em processamento': affiliateMoney(m?['processing_cents']),
        'Marcados pagos': affiliateMoney(m?['marked_paid_cents']),
      });
    }
    return Column(
      children: [
        LayoutBuilder(
          builder: (_, box) => Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in items.entries)
                SizedBox(
                  width: (box.maxWidth - 8) / 2,
                  child: metric(e.key, e.value, kindIcon(c.kind)),
                ),
            ],
          ),
        ),
        if ((m?['excluded'] as int? ?? 0) > 0) ...[
          const SizedBox(height: 10),
          notice(
            '${m!['excluded']} ${m['excluded'] == 1 ? 'registro sem vínculo exato foi excluído' : 'registros sem vínculo exato foram excluídos'} da projeção e dos totais.',
            color: Colors.white,
            icon: Icons.warning_amber_outlined,
          ),
        ],
      ],
    );
  }

  Widget list() {
    final q = search.text.toLowerCase().trim(),
        rs = c.items
            .where(
              (r) =>
                  (filter == 'all' ||
                      filter == 'review' && r.needsReview ||
                      r.status == filter) &&
                  '${r.title} ${str(r.data['program_title'])} ${str(r.data['code'])}'
                      .toLowerCase()
                      .contains(q),
            )
            .toList();
    final statuses = c.items.map((x) => x.status).toSet().toList()..sort();
    return ListView(
      key: const Key("affiliate-list"),
      padding: const EdgeInsets.all(16),
      children: [
        title(
          switch (c.kind) {
            'network' => 'Rede de parceiros',
            'programs' => 'Programas de parceria',
            'applications' => 'Fila de candidaturas',
            'sales' => 'Vendas e comissões',
            _ => 'Registros de repasse',
          },
          switch (c.kind) {
            'network' => 'Acompanhe parceiros e vínculos de programa',
            'programs' => 'Regras comerciais e jornada registradas',
            'applications' => 'Revisão interna sem aprovar automaticamente',
            'sales' => 'Compare comissão e evidência do pedido',
            'payouts' => 'Estados registrados, sem confirmar transferência',
            _ => '',
          },
        ),
        const SizedBox(height: 12),
        metrics(),
        const SizedBox(height: 12),
        if (c.summary == null)
          notice(
            'Indicadores não confirmados. Consulte os registros e atualize.',
          ),
        if (['sales', 'payouts'].contains(c.kind))
          notice(
            'R\$ conforme o legado (moeda não registrada por lançamento). Valores não comprovam liquidação nem saldo disponível.',
            icon: Icons.shield_outlined,
          ),
        const SizedBox(height: 12),
        TextField(
          controller: search,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Buscar registros carregados',
          ),
        ),
        const SizedBox(height: 9),
        DropdownButtonFormField<String>(
          key: ValueKey('${c.kind}-$filter'),
          initialValue: statuses.contains(filter) || filter == 'review'
              ? filter
              : 'all',
          decoration: const InputDecoration(labelText: 'Estado', isDense: true),
          items: [
            const DropdownMenuItem(value: 'all', child: Text('Todos')),
            if (['sales', 'payouts'].contains(c.kind))
              const DropdownMenuItem(
                value: 'review',
                child: Text('Revisar evidência'),
              ),
            for (final k in statuses)
              DropdownMenuItem(value: k, child: Text(affiliateStatus[k]!)),
          ],
          onChanged: (v) => setState(() => filter = v ?? 'all'),
        ),
        const SizedBox(height: 12),
        if (c.loading) const LinearProgressIndicator(),
        if (c.error != null) ...[
          notice(c.error!, color: Colors.white, icon: Icons.error_outline),
          const SizedBox(height: 8),
        ],
        if (c.snapshot?.available != true)
          notice('Fonte indisponível ou ainda não conferida.')
        else if (rs.isEmpty)
          notice('Nenhum registro nesta seleção.'),
        for (final r in rs) ...[
          panel(
            InkWell(
              onTap: c.blocked ? null : () => c.open(r),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 35,
                        height: 35,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _mint,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(kindIcon(r.kind), color: emerald, size: 19),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          r.title,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      const Icon(Icons.chevron_right, color: muted),
                    ],
                  ),
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    children: [
                      badge(
                        affiliateStatus[r.status]!,
                        color: r.needsReview ? const Color(0xffffeddd) : _mint,
                      ),
                      if (r.needsReview)
                        badge('Revisar', color: const Color(0xffffeddd)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(switch (r.kind) {
                    'network' =>
                      '${r.data['sales'] ?? '—'} vendas • ${r.data['clicks'] ?? '—'} cliques',
                    'programs' => commissionLabel(
                      r.data['commission_mode'],
                      r.data['commission_value'],
                    ),
                    'applications' => str(r.data['program_title']),
                    'sales' =>
                      '${affiliateMoney(r.data['order_total_cents'])} • comissão ${affiliateMoney(r.data['commission_cents'])}',
                    _ => affiliateMoney(r.data['amount_cents']),
                  }, style: const TextStyle(fontSize: 12, color: muted)),
                ],
              ),
            ),
            color: c.detail?.item.id == r.id ? _mint : Colors.white,
          ),
          const SizedBox(height: 8),
        ],
        if (c.snapshot?.more == true)
          OutlinedButton(
            onPressed: c.loading ? null : () => c.load(append: true),
            child: const Text('Carregar mais'),
          ),
        OutlinedButton.icon(
          onPressed: c.loading ? null : c.refresh,
          icon: const Icon(Icons.refresh),
          label: const Text('Atualizar registros'),
        ),
      ],
    );
  }

  Widget lineItem(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(color: muted, fontSize: 12),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
        ),
      ],
    ),
  );
  Widget related(String name, dynamic raw) {
    final x = object(raw), rows = objects(x['items']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(name),
        const SizedBox(height: 8),
        if (x['available'] != true)
          notice('Fonte indisponível.')
        else if (rows.isEmpty)
          notice('Nenhum registro.')
        else
          for (final r in rows) ...[
            panel(
              Row(
                children: [
                  const Icon(Icons.checklist_outlined, color: emerald),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          str(r['title']),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          r['status'] != null
                              ? (affiliateStatus[r['status']] ??
                                    str(r['status']))
                              : '${str(r['type'])} • ${r['enabled'] == true ? (name == 'Ofertas' ? 'Oferta ativa' : 'Obrigatório') : (name == 'Ofertas' ? 'Oferta inativa' : 'Opcional')}',
                          style: const TextStyle(fontSize: 11, color: muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 7),
          ],
        if (x['more'] == true) notice('Há mais registros nesta fonte.'),
        const SizedBox(height: 14),
      ],
    );
  }

  Widget review(AffiliateDetail d) => panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Revisão interna',
          'A anotação não altera a situação legal/comercial do registro.',
        ),
        const SizedBox(height: 10),
        if (d.review?.stale == true)
          notice(
            'O registro de origem mudou desde a última anotação. Revise novamente.',
            icon: Icons.warning_amber_outlined,
            color: Colors.white,
          ),
        if (!d.reviewEnabled)
          notice('Edição ainda não habilitada nesta organização.'),
        if (c.error != null) ...[
          const SizedBox(height: 8),
          notice(c.error!, color: Colors.white, icon: Icons.error_outline),
        ],
        if (c.info != null) ...[
          const SizedBox(height: 8),
          notice(c.info!, icon: Icons.verified_outlined),
        ],
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          key: ValueKey('${d.item.id}-${d.review?.revision ?? 0}-disposition'),
          initialValue: c.disposition,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Estado da revisão',
            isDense: true,
          ),
          items: [
            for (final e in reviewDispositions.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: c.editable
              ? (v) {
                  if (v != null) c.edit(disposition: v);
                }
              : null,
        ),
        const SizedBox(height: 10),
        TextFormField(
          key: ValueKey('${d.item.id}-${d.review?.revision ?? 0}-note'),
          initialValue: c.note,
          enabled: c.editable,
          maxLength: 400,
          maxLines: 4,
          onChanged: (v) => c.edit(note: v),
          decoration: const InputDecoration(
            labelText: 'Anotação interna',
            hintText: 'Ex.: conferir evidência do pagamento antes de revisar.',
            alignLabelWithHint: true,
          ),
        ),
        if (c.writing) const LinearProgressIndicator(),
        if (c.pending != null)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: c.writing ? null : c.reconcile,
                child: const Text('Verificar recibo'),
              ),
              OutlinedButton(
                onPressed: c.writing ? null : c.retry,
                child: const Text('Repetir mesma operação'),
              ),
            ],
          )
        else
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: c.editable && c.dirty && c.note.trim().isNotEmpty
                  ? confirmReview
                  : null,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Salvar anotação'),
            ),
          ),
      ],
    ),
  );
  Widget detail(AffiliateDetail d, bool compact) {
    final r = d.item, x = r.data;
    return ListView(
      key: const Key("affiliate-detail"),
      padding: const EdgeInsets.all(18),
      children: [
        if (compact)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: close,
              icon: const Icon(Icons.arrow_back),
              label: const Text('Voltar aos afiliados'),
            ),
          ),
        title(
          r.title,
          '${affiliateKinds[r.kind]} • ${affiliateStatus[r.status]}',
        ),
        const SizedBox(height: 12),
        if (r.kind == 'network') ...[
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title('Perfil registrado'),
                lineItem(
                  'Cidade / região',
                  [
                    str(x['city']),
                    str(x['region']),
                  ].where((s) => s.isNotEmpty).join(' / '),
                ),
                lineItem('Código', str(x['code'], '—')),
                lineItem('Cupom', str(x['coupon_code'], '—')),
                lineItem(
                  'Comissão específica',
                  commissionLabel(x['commission_mode'], x['commission_value']),
                ),
                lineItem(
                  'Percentual legado',
                  x['commission_pct'] == null ? '—' : '${x['commission_pct']}%',
                ),
                lineItem('Ranking registrado', '${x['rank'] ?? '—'}'),
                lineItem('Cliques registrados', '${x['clicks'] ?? '—'}'),
                lineItem('Vendas registradas', '${x['sales'] ?? '—'}'),
                lineItem(
                  'Comissão acumulada',
                  affiliateMoney(x['commission_cents']),
                ),
              ],
            ),
          ),
          const SizedBox(height: 17),
          related('Inscrições em programas', d.extra['enrollments']),
        ],
        if (r.kind == 'programs') ...[
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title(
                  'Regras do programa',
                  'Configuração de origem, somente consulta.',
                ),
                const SizedBox(height: 7),
                Text(str(x['description'])),
                lineItem(
                  'Comissão',
                  commissionLabel(x['commission_mode'], x['commission_value']),
                ),
                lineItem('Atribuição (dias)', '${x['cookie_days'] ?? '—'}'),
                lineItem(
                  'Saque mínimo',
                  affiliateMoney(x['min_withdrawal_cents']),
                ),
                lineItem(
                  'Prazo de repasse (dias)',
                  '${x['payment_days'] ?? '—'}',
                ),
                lineItem(
                  'Aceita candidaturas',
                  x['accept_applications'] == true ? 'Sim' : 'Não',
                ),
                lineItem(
                  'Aprovação automática registrada',
                  x['auto_approve'] == true ? 'Sim' : 'Não',
                ),
                lineItem(
                  'Visibilidade marketplace',
                  x['marketplace_visible'] == true ? 'Visível' : 'Não visível',
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          related('Ofertas', d.extra['offers']),
          related('Etapas de integração', d.extra['steps']),
          related('Treinamentos', d.extra['trainings']),
        ],
        if (r.kind == 'applications') ...[
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title('Candidatura'),
                lineItem('Programa', str(x['program_title'])),
                lineItem(
                  'Identidade',
                  x['identity_confirmed'] == true
                      ? 'Vínculo de credencial confirmado'
                      : 'Vínculo não confirmado',
                ),
                lineItem('Entrada', _date(x['created_at'])),
                lineItem('Estado registrado', affiliateStatus[r.status]!),
                const SizedBox(height: 8),
                const Text(
                  'Mensagem da candidatura',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(str(d.extra['application_note'], '—')),
              ],
            ),
          ),
          const SizedBox(height: 12),
          notice(
            'A decisão de aprovação tem efeitos na inscrição e pode enviar comunicações. Esta tela registra somente a revisão interna.',
            icon: Icons.shield_outlined,
          ),
          const SizedBox(height: 12),
          review(d),
        ],
        if (r.kind == 'sales') ...[
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title('Comissão e pedido'),
                lineItem(
                  'Total registrado',
                  affiliateMoney(x['order_total_cents']),
                ),
                lineItem(
                  'Comissão registrada',
                  affiliateMoney(x['commission_cents']),
                ),
                lineItem('Estado da comissão', affiliateStatus[r.status]!),
                lineItem(
                  'Estado legado do pedido',
                  str(x['recorded_order_status'], '—'),
                ),
                lineItem(
                  'Pedido vinculado',
                  str(x['order_id'], 'Não confirmado'),
                ),
                lineItem('Estado canônico', str(x['canonical_status'], '—')),
                lineItem(
                  'Evidência',
                  orderEvidenceLabels[x['order_evidence']]!,
                ),
                if (r.needsReview)
                  notice(
                    'A comissão requer revisão frente à evidência registrada do pedido.',
                    icon: Icons.warning_amber_outlined,
                    color: const Color(0xffffeddd),
                  ),
                if (x['order_id'] != null) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => navigate('/pedidos'),
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: const Text('Consultar Pedidos'),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          notice(
            'Nem estado “marcado pago” nem comissão aprovada comprovam liquidação financeira. Nenhum valor disponível é calculado.',
          ),
          const SizedBox(height: 12),
          review(d),
        ],
        if (r.kind == 'payouts') ...[
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title('Repasse registrado'),
                lineItem('Valor', affiliateMoney(x['amount_cents'])),
                lineItem('Estado', affiliateStatus[r.status]!),
                lineItem('Solicitação', _date(x['created_at'])),
                lineItem('Data marcada como paga', _date(x['paid_at'])),
                if (r.needsReview)
                  notice(
                    'Inconsistência no estado e na data. Requer conferência.',
                    color: const Color(0xffffeddd),
                    icon: Icons.warning_amber_outlined,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          notice(
            'Não exibe Pix, documento, dados bancários nem efetua pagamento. Confirme no processo financeiro autorizado.',
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      final mobile = MediaQuery.sizeOf(context).width < 720,
          hasDetail = c.detail != null || c.opening;
      return PopScope(
        canPop: !c.blocked && !hasDetail,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) close();
        },
        child: Scaffold(
          backgroundColor: _paper,
          body: SafeArea(
            child: Column(
              children: [
                top(mobile),
                const Divider(height: 1),
                if (c.ready) tabs(),
                Expanded(
                  child: DesktopMenuFrame(
                    currentPath: '/afiliados',
                    access: c.access,
                    enabled: !c.writing,
                    onPath: navigate,
                    child: c.initializing
                        ? skeleton()
                        : !c.ready
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.handshake_outlined,
                                    size: 48,
                                    color: muted,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    c.error ??
                                        'Afiliados indisponíveis nesta organização.',
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 14),
                                  FilledButton(
                                    onPressed: c.expired
                                        ? widget.onLogout
                                        : () => c.initialize(),
                                    child: Text(
                                      c.expired
                                          ? 'Entrar novamente'
                                          : 'Tentar novamente',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : LayoutBuilder(
                            builder: (context, b) {
                              final split = b.maxWidth >= 930;
                              final body = c.opening
                                  ? skeleton()
                                  : c.detail != null
                                  ? detail(c.detail!, !split)
                                  : Center(
                                      child: Padding(
                                        padding: const EdgeInsets.all(25),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              kindIcon(c.kind),
                                              size: 52,
                                              color: emerald,
                                            ),
                                            const SizedBox(height: 12),
                                            const Text(
                                              'Selecione um registro',
                                              style: TextStyle(
                                                fontSize: 19,
                                                fontWeight: FontWeight.w800,
                                              ),
                                              textAlign: TextAlign.center,
                                            ),
                                            const SizedBox(height: 8),
                                            const Text(
                                              'Consulte os detalhes sem sair da organização selecionada.',
                                              style: TextStyle(color: muted),
                                              textAlign: TextAlign.center,
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                              if (!split) return hasDetail ? body : list();
                              return Row(
                                children: [
                                  SizedBox(width: 400, child: list()),
                                  const VerticalDivider(width: 1),
                                  Expanded(child: body),
                                ],
                              );
                            },
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
