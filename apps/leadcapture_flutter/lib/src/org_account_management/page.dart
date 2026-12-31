import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';

const _paper = Color(0xfff3f6f3),
    _deep = Color(0xff143c30),
    _mint = Color(0xffe3f0e7);
const _labels = {
  'brand_create': 'Nova marca',
  'brand_rename': 'Renomeação de marca',
  'brand_archive': 'Arquivamento planejado',
  'type_create': 'Novo tipo de cliente',
  'type_edit': 'Revisão de tipo',
  'type_archive': 'Retirada planejada de tipo',
  'role_create': 'Novo perfil de acesso',
  'role_edit': 'Revisão de perfil de acesso',
};
const _status = {
  'active': 'Ativa',
  'archived': 'Arquivada',
  'suspended': 'Suspensa',
  'unknown': 'Estado não confirmado',
};
const _permissionsActions = {
  'read': 'Ler',
  'write': 'Editar',
  'delete': 'Excluir',
  'send': 'Enviar',
  'manage': 'Administrar',
  'refund': 'Estornar',
  'approve': 'Aprovar',
  'sensitive': 'Dados sensíveis',
  'export': 'Exportar',
  'decide': 'Decidir',
};
Color parseColor(dynamic input) =>
    RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(str(input))
    ? Color(int.parse(str(input).substring(1), radix: 16) | 0xff000000)
    : Colors.grey;

class OrgAccountManagementPage extends StatefulWidget {
  const OrgAccountManagementPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.toolPath,
    required this.onLogout,
    this.api,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final String toolPath;
  final Future<void> Function() onLogout;
  final OrgAccountManagementBackend? api;
  @override
  State<OrgAccountManagementPage> createState() =>
      _OrgAccountManagementPageState();
}

class _OrgAccountManagementPageState extends State<OrgAccountManagementPage> {
  late final api = widget.api ?? HttpOrgAccountManagementBackend();
  BrandChoice? brand;
  WorkspaceAccess? access;
  JsonMap? data, proposal;
  JsonMap doc = {};
  String? error, notice;
  int tab = 0, epoch = 0, formKey = 0;
  bool loading = true,
      saving = false,
      dirty = false,
      uncertain = false,
      applyPending = false;
  final search = TextEditingController();
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    epoch++;
    search.dispose();
    super.dispose();
  }

  List<JsonMap> get brandRows => objects(data?['brands']);
  List<JsonMap> get types => objects(object(data?['types'])['items']);
  List<JsonMap> get roles => objects(object(data?['team'])['roles']);
  List<JsonMap> get permissions =>
      objects(object(data?['team'])['permissions']);
  List<JsonMap> get proposals => objects(data?['proposals']);
  String get kind => str(proposal?['kind']);
  bool get isNew => kind.endsWith('_create');
  bool get applied => proposal?['applied'] is Map;
  bool get canApplyType =>
      data?['type_mutation_enabled'] == true &&
      api is OrgClientTypeQaBackend &&
      ['type_create', 'type_edit'].contains(kind) &&
      !applied &&
      !dirty &&
      !uncertain &&
      !stale &&
      proposal?['receipt'] != null &&
      (proposal?['revision'] as int? ?? 0) > 0;
  JsonMap? get source {
    final list = kind.startsWith('brand_')
        ? brandRows
        : kind.startsWith('type_')
        ? types
        : roles;
    return list.where((x) => x['id'] == proposal?['target_id']).firstOrNull;
  }

  bool get stale =>
      proposal != null &&
      !isNew &&
      !applied &&
      (source == null || source!['revision'] != proposal!['base_revision']);
  Future<void> load() async {
    final e = ++epoch;
    setState(() {
      loading = true;
      data = null;
      brand = null;
      access = null;
      proposal = null;
      doc = {};
      error = null;
      notice = null;
      dirty = false;
      uncertain = false;
      applyPending = false;
    });
    try {
      final b = await widget.workspace.brands(widget.session);
      final current = b.items
          .where((x) => x.available && x.id == b.activeId)
          .firstOrNull;
      if (current == null) {
        throw const ApiFailure(
          'Escolha a marca ativa nas configurações da conta.',
        );
      }
      final a = await widget.workspace.access(widget.session, current.id);
      if (!a.brandActive || a.maintenance) {
        throw const ApiFailure('Organização indisponível.');
      }
      final info = await api.snapshot(widget.session, current.id);
      if (!mounted || e != epoch) return;
      if (info['brand_id'] != current.id ||
          info['mode'] != 'private_proposal' ||
          info['execution_enabled'] != false) {
        throw const ApiFailure('Contexto não confirmado.');
      }
      setState(() {
        brand = current;
        access = a;
        data = info;
        loading = false;
      });
    } catch (e2) {
      if (mounted && e == epoch) {
        setState(() {
          loading = false;
          error = e2 is ApiFailure
              ? e2.message
              : 'Não foi possível carregar organização.';
        });
      }
    }
  }

  Future<bool> canLeave() async {
    if (saving) return false;
    if (!dirty && !uncertain && !applyPending) return true;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              uncertain || applyPending
                  ? 'Recibo não confirmado'
                  : 'Descartar edição?',
            ),
            content: Text(
              uncertain || applyPending
                  ? 'A proposta pode ter sido salva. Consulte novamente antes de preparar outra.'
                  : 'As alterações ainda não foram salvas.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Continuar aqui'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Sair e atualizar'),
              ),
            ],
          ),
        ) ==
        true;
  }

  void begin(String k, [JsonMap? target]) {
    final existing = target == null
        ? null
        : proposals
              .where(
                (x) =>
                    x['kind'] == k &&
                    x['target_id'] == target['id'] &&
                    x['applied'] == null,
              )
              .firstOrNull;
    if (existing != null) {
      open(existing);
      return;
    }
    final input = <String, dynamic>{};
    if (k == 'brand_create' || k == 'brand_rename') {
      input['name'] = str(target?['name']);
    } else if (k.endsWith('_archive')) {
      input['reason'] = '';
    } else if (k.startsWith('type_')) {
      input.addAll({
        'name': str(target?['name']),
        'color': str(target?['color'], '#116a48'),
        'description': str(target?['description']),
      });
    } else {
      input.addAll({
        'name': str(target?['name']),
        'description': str(target?['description']),
        'permission_ids': (target?['permission_ids'] as List? ?? [])
            .map((x) => str(x))
            .toList(),
      });
    }
    setState(() {
      proposal = {
        'id': 'proposal-${DateTime.now().microsecondsSinceEpoch}',
        'kind': k,
        'target_id': target?['id'],
        'base_revision': target?['revision'],
        'revision': 0,
        'document': input,
        'receipt': null,
      };
      doc = input;
      dirty = false;
      uncertain = false;
      applyPending = false;
      notice = null;
      formKey++;
    });
  }

  void open(JsonMap p) {
    setState(() {
      proposal = Map.of(p);
      doc = Map.of(object(p['document']));
      dirty = false;
      uncertain = false;
      applyPending = false;
      notice = null;
      formKey++;
    });
  }

  void change(String key, dynamic value) => setState(() {
    doc[key] = value;
    dirty = true;
    notice = null;
  });
  Future<void> closeForm() async {
    if (await canLeave() && mounted) {
      setState(() {
        proposal = null;
        doc = {};
        dirty = false;
        uncertain = false;
        applyPending = false;
        notice = null;
      });
    }
  }

  Future<void> switchTab(int index) async {
    if (tab == index || !await canLeave() || !mounted) return;
    setState(() {
      tab = index;
      proposal = null;
      doc = {};
      dirty = false;
      uncertain = false;
      applyPending = false;
      notice = null;
      search.clear();
    });
  }

  Future<void> nav(String p) async {
    if (p == '/configuracoes') {
      if (await canLeave() && mounted) {
        Navigator.pushReplacementNamed(context, p, arguments: widget.session);
      }
      return;
    }
    await openDesktopDestination(
      context,
      path: p,
      currentPath: widget.toolPath,
      session: widget.session,
      access: access,
      enabled: !loading && !saving,
      confirmLeave: canLeave,
    );
  }

  Future<void> back() async {
    if (proposal != null) {
      await closeForm();
      return;
    }
    await nav('/configuracoes');
  }

  Future<void> save() async {
    if (proposal == null ||
        brand == null ||
        saving ||
        applyPending ||
        applied ||
        stale ||
        !dirty && !uncertain) {
      return;
    }
    final p = proposal!, currentBrand = brand!.id, e = epoch;
    final payload = <String, dynamic>{
      for (final k in ['id', 'kind', 'target_id', 'base_revision', 'revision'])
        k: p[k],
      'document': Map.of(doc),
    };
    if (!uncertain) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Guardar proposta privada?'),
          content: const Text(
            'Nada será criado, excluído, renomeado, arquivado ou concedido agora. A proposta ficará registrada para revisão.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Revisar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirmar proposta'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted || e != epoch || proposal?['id'] != p['id']) {
        return;
      }
    }
    setState(() {
      saving = true;
      notice = null;
    });
    try {
      final result = await api.save(widget.session, currentBrand, payload);
      if (!mounted || e != epoch || proposal?['id'] != p['id']) return;
      if (result['id'] != p['id'] ||
          result['revision'] != (p['revision'] as int) + 1) {
        throw const ApiFailure('Recibo não confirmado.');
      }
      setState(() {
        proposal = result;
        doc = Map.of(object(result['document']));
        data!['proposals'] = [
          result,
          ...proposals.where((x) => x['id'] != result['id']),
        ];
        dirty = false;
        uncertain = false;
        applyPending = false;
        notice = 'Proposta privada salva. Nenhuma alteração aplicada.';
        formKey++;
      });
    } catch (e2) {
      if (mounted && e == epoch) {
        setState(() {
          notice = e2 is ApiFailure
              ? e2.message
              : 'Não foi possível confirmar o recibo.';
          uncertain =
              e2 is! ApiFailure || e2.status == null || e2.status == 503;
        });
      }
    } finally {
      if (mounted && e == epoch) setState(() => saving = false);
    }
  }

  Future<void> applyType() async {
    if (!canApplyType || saving || brand == null) return;
    final p = proposal!,
        current = brand!.id,
        e = epoch,
        rev = p['revision'] as int;
    if (!applyPending) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Aplicar tipo no ambiente QA?'),
          content: const Text(
            'Cria ou revisa somente o tipo desta marca em ambiente isolado. Mantém o ID e vínculos dos tipos editados; não exclui registros nem publica em produção.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirmar aplicação QA'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted || e != epoch || p['id'] != proposal?['id']) {
        return;
      }
    }
    setState(() {
      saving = true;
      notice = null;
    });
    try {
      final result = await (api as OrgClientTypeQaBackend).applyType(
        widget.session,
        current,
        str(p['id']),
        rev,
        str(p['receipt']),
      );
      if (!mounted || e != epoch || proposal?['id'] != p['id']) return;
      final item = object(result['result']);
      if (result['proposal_id'] != p['id'] ||
          result['proposal_revision'] != rev ||
          result['type_mutation'] != 'qa_only' ||
          item['name'] != str(doc['name']).trim() ||
          item['color'] != str(doc['color']).toLowerCase() ||
          str(item['description']) != str(doc['description']).trim() ||
          kind == 'type_edit' && item['id'] != p['target_id']) {
        throw const ApiFailure('Resultado QA não confirmado.');
      }
      setState(() {
        proposal = {...p, 'applied': result};
        data!['proposals'] = [
          proposal!,
          ...proposals.where((x) => x['id'] != p['id']),
        ];
        data!['types'] = {
          ...object(data!['types']),
          'items': [item, ...types.where((x) => x['id'] != item['id'])],
        };
        applyPending = false;
        notice =
            'Tipo aplicado no QA. Recibo: ${str(result['receipt']).substring(0, 12)}…';
      });
    } catch (e2) {
      if (mounted && e == epoch) {
        setState(() {
          notice = e2 is ApiFailure
              ? e2.message
              : 'Aplicação QA não confirmada.';
          applyPending =
              e2 is! ApiFailure || e2.status == null || e2.status == 503;
        });
      }
    } finally {
      if (mounted && e == epoch) setState(() => saving = false);
    }
  }

  bool matches(JsonMap p) =>
      search.text.trim().isEmpty ||
      str(p['name']).toLowerCase().contains(search.text.trim().toLowerCase()) ||
      str(p['slug']).toLowerCase().contains(search.text.trim().toLowerCase());
  Widget card(Widget child, {Color color = Colors.white}) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: color,
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(18),
    ),
    child: child,
  );
  Widget heading(String title, String sub) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(
          color: _deep,
          fontWeight: FontWeight.w800,
          fontSize: 19,
        ),
      ),
      const SizedBox(height: 5),
      Text(sub, style: const TextStyle(fontSize: 12, color: muted)),
    ],
  );
  Widget badge(String label, {Color color = _mint}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      label,
      style: const TextStyle(
        fontSize: 11,
        color: _deep,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
  Widget metric(String label, String value, IconData icon) => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: emerald),
        const SizedBox(height: 9),
        Text(
          value,
          style: const TextStyle(
            fontSize: 23,
            fontWeight: FontWeight.w800,
            color: _deep,
          ),
        ),
        Text(label, style: const TextStyle(color: muted, fontSize: 12)),
      ],
    ),
  );
  Widget searchBox() => TextField(
    controller: search,
    onChanged: (_) => setState(() {}),
    decoration: const InputDecoration(
      hintText: 'Buscar por nome ou slug',
      prefixIcon: Icon(Icons.search),
    ),
  );
  Widget headerCard(
    String label,
    String headline,
    String detail,
    IconData icon,
  ) => card(
    Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  color: Color(0xffb8d4bf),
                  fontSize: 10,
                  letterSpacing: 1,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                headline,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                detail,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Icon(icon, color: const Color(0xffd9cf9b), size: 38),
      ],
    ),
    color: _deep,
  );
  Widget listWrap(List<Widget> cards, bool wide) => LayoutBuilder(
    builder: (ctx, b) {
      final cols = wide && b.maxWidth >= 850 ? 2 : 1,
          width = (b.maxWidth - (cols - 1) * 12) / cols;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [for (final c in cards) SizedBox(width: width, child: c)],
      );
    },
  );
  Widget brandCard(JsonMap b) => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: _mint,
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(Icons.storefront_outlined, color: emerald),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    str(b['name']),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    str(b['slug']),
                    style: const TextStyle(color: muted, fontSize: 12),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            badge(_status[str(b['status'])] ?? 'Desconhecido'),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (b['id'] == data?['active_brand_id']) badge('Contexto ativo'),
            if (b['is_default'] == true) badge('Padrão'),
          ],
        ),
        const SizedBox(height: 8),
        if (b['created_at'] != null)
          Text(
            'Criada em ${str(b['created_at']).split('T').first}',
            style: const TextStyle(color: muted, fontSize: 11),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (b['status'] == 'active')
              OutlinedButton.icon(
                onPressed: () => begin('brand_rename', b),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('Planejar nome'),
              ),
            if (b['can_archive'] == true)
              OutlinedButton.icon(
                onPressed: () => begin('brand_archive', b),
                icon: const Icon(Icons.archive_outlined, size: 18),
                label: const Text('Planejar arquivo'),
              ),
            if (b['id'] == brand?.id)
              TextButton.icon(
                onPressed: () => nav('/loja'),
                icon: const Icon(Icons.palette_outlined),
                label: const Text('Studio da loja'),
              ),
          ],
        ),
        if (b['can_archive'] != true && b['status'] == 'active')
          const Text(
            'Arquivamento protegido nesta marca.',
            style: TextStyle(fontSize: 11, color: muted),
          ),
      ],
    ),
  );
  Widget brandsPane(bool wide) {
    final plan = object(data?['plan']),
        lim = plan['limit'],
        used = plan['used'];
    final active = brandRows.where((x) => x['status'] == 'active').length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        headerCard(
          'GOVERNANÇA DE MARCAS',
          'Suas operações',
          'Visualize a estrutura atual e planeje mudanças sem alterar o ambiente.',
          Icons.business_outlined,
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (c, b) {
            final width = (b.maxWidth - 10) / 2;
            return Row(
              children: [
                SizedBox(
                  width: width,
                  child: metric(
                    'Marcas ativas',
                    '$active',
                    Icons.store_outlined,
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: width,
                  child: metric(
                    'Uso do plano',
                    used == null || lim == null
                        ? '—'
                        : lim is num && lim < 0
                        ? '$used / ∞'
                        : '$used / $lim',
                    Icons.analytics_outlined,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              heading(
                'Gerenciar marcas',
                'O nome pode ser planejado sem modificar slug, domínio, vitrine ou identidade.',
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: () => begin('brand_create'),
                icon: const Icon(Icons.add),
                label: const Text('Planejar nova marca'),
              ),
              if (plan['multi_brand'] == false ||
                  lim is num && lim >= 0 && used is num && used >= lim)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'O plano atual pode impedir mais marcas. A proposta não reserva capacidade nem muda seu plano.',
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        searchBox(),
        const SizedBox(height: 12),
        listWrap([
          for (final b in brandRows.where(matches)) brandCard(b),
        ], wide),
        if (brandRows.isEmpty)
          card(
            heading(
              'Nenhuma marca encontrada',
              'Confira sua conta de organização.',
            ),
          ),
        const SizedBox(height: 12),
        card(
          heading(
            'Arquivamento é diferente de exclusão',
            'Não há exclusão de marca neste fluxo. Marca padrão, ativa no contexto e última marca permanecem protegidas.',
          ),
        ),
      ],
    );
  }

  Widget typesPane(bool wide) {
    final t = object(data?['types']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        headerCard(
          'CLASSIFICAÇÃO DE CLIENTES',
          'Tipos de cliente',
          'Configure a segmentação privada da marca inteira sem expor registros de clientes.',
          Icons.category_outlined,
        ),
        const SizedBox(height: 12),
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              heading(
                'Classificações da marca',
                'Os tipos legados que não possuem brand_id são mantidos separados.',
              ),
              if (t['legacy_unscoped_count'] is int &&
                  t['legacy_unscoped_count'] > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '${t['legacy_unscoped_count']} tipos antigos sem marca explícita não foram exibidos.',
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: t['available'] == true
                    ? () => begin('type_create')
                    : null,
                icon: const Icon(Icons.add),
                label: const Text('Planejar novo tipo'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        searchBox(),
        const SizedBox(height: 12),
        if (t['available'] != true)
          card(
            heading(
              'Base de tipos não disponível',
              'Nenhuma tabela é criada automaticamente.',
            ),
          ),
        for (final item in types.where(matches))
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: parseColor(item['color']),
                          shape: BoxShape.circle,
                          border: Border.all(color: line),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          str(item['name']),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (str(item['description']).isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        str(item['description']),
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                    ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: () => begin('type_edit', item),
                        child: const Text('Planejar edição'),
                      ),
                      TextButton(
                        onPressed: () => begin('type_archive', item),
                        child: const Text('Planejar retirada'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (types.isEmpty && t['available'] == true)
          card(
            heading(
              'Sem tipos nesta marca',
              'Prepare uma classificação, como Revendedor ou Cliente Premium.',
            ),
          ),
        if (t['truncated'] == true)
          const Text(
            'Até 100 registros exibidos.',
            style: TextStyle(color: muted, fontSize: 12),
          ),
      ],
    );
  }

  Widget rolesPane(bool wide) {
    final team = object(data?['team']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        headerCard(
          'CONTROLE DE ACESSO',
          'Perfis da equipe',
          'Consulte papéis e quantidades, sem expor e-mails, documentos ou identidade de colaboradores.',
          Icons.admin_panel_settings_outlined,
        ),
        const SizedBox(height: 12),
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              heading(
                'Permissões por organização',
                'Uma proposta de perfil não concede acesso nem envia convite.',
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: team['available'] == true
                    ? () => begin('role_create')
                    : null,
                icon: const Icon(Icons.add_moderator_outlined),
                label: const Text('Planejar perfil de acesso'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (team['available'] != true)
          card(
            heading(
              'Perfis não disponíveis',
              'A base de papéis ainda não está homologada.',
            ),
          ),
        listWrap([
          for (final r in roles)
            card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.verified_user_outlined, color: emerald),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          str(r['name']),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      badge(r['is_active'] == true ? 'Ativo' : 'Inativo'),
                    ],
                  ),
                  const SizedBox(height: 7),
                  Text(
                    str(r['description']),
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      badge(
                        '${(r['permission_ids'] as List? ?? []).length} permissões',
                      ),
                      if (r['active_members'] != null)
                        badge('${r['active_members']} vínculos ativos'),
                      if (r['blocked_members'] != null)
                        badge('${r['blocked_members']} bloqueados'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text(
                      'Ver permissões',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    children: [
                      for (final p in permissions.where(
                        (p) => (r['permission_ids'] as List? ?? []).contains(
                          p['id'],
                        ),
                      ))
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            str(p['description'], str(p['resource'])),
                            style: const TextStyle(fontSize: 12),
                          ),
                          subtitle: Text(
                            '${p['resource']}:${p['action']}',
                            style: const TextStyle(fontSize: 11, color: muted),
                          ),
                        ),
                    ],
                  ),
                  if (r['is_system'] != true)
                    OutlinedButton(
                      onPressed: () => begin('role_edit', r),
                      child: const Text('Planejar revisão'),
                    )
                  else
                    const Text(
                      'Perfil do sistema protegido.',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                ],
              ),
            ),
        ], wide),
      ],
    );
  }

  Widget proposalsPane() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        headerCard(
          'HISTÓRICO PRIVADO',
          'Propostas',
          'Acompanhe os recibos. Aplicações isoladas de tipos em QA são identificadas.',
          Icons.receipt_long_outlined,
        ),
        const SizedBox(height: 12),
        for (final p in proposals)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: card(
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.assignment_outlined, color: emerald),
                title: Text(_labels[str(p['kind'])] ?? 'Proposta'),
                subtitle: Text(
                  str(
                    object(p['document'])['name'],
                    str(object(p['document'])['reason'], 'Rascunho'),
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: badge(
                  p['applied'] != null ? 'Aplicado QA' : 'v${p['revision']}',
                ),
                onTap: () => open(p),
              ),
            ),
          ),
        if (proposals.isEmpty)
          card(
            heading(
              'Nenhuma proposta salva',
              'Prepare uma mudança nas outras áreas e guarde para revisão.',
            ),
          ),
        if (data?['proposals_truncated'] == true)
          const Text(
            'Mostrando até 100 propostas recentes.',
            style: TextStyle(color: muted, fontSize: 12),
          ),
      ],
    );
  }

  Widget field(String key, String label, int max, {int lines = 1}) =>
      TextFormField(
        key: ValueKey('$formKey:$key'),
        initialValue: str(doc[key]),
        maxLength: max,
        minLines: lines,
        maxLines: lines == 1 ? 1 : lines + 2,
        enabled: !saving && !uncertain && !applyPending && !applied,
        onChanged: (v) => change(key, v),
        decoration: InputDecoration(
          labelText: label,
          alignLabelWithHint: true,
          counterText: '',
        ),
      );
  Widget editor(bool wide) {
    final current = source,
        role = kind.startsWith('role_'),
        type = kind.startsWith('type_');
    final selected = (doc['permission_ids'] as List? ?? [])
        .map((x) => str(x))
        .toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: saving ? null : closeForm,
                    icon: const Icon(Icons.arrow_back),
                  ),
                  Expanded(
                    child: heading(
                      _labels[kind] ?? 'Proposta',
                      applied
                          ? 'Aplicação QA registrada; nenhuma alteração de produção.'
                          : 'Alteração somente planejada e privada.',
                    ),
                  ),
                  badge('QA'),
                ],
              ),
              const SizedBox(height: 12),
              if (current != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Origem: ${str(current['name'])}',
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                ),
              if (stale) ...[
                const Text(
                  'A origem mudou ou deixou de estar acessível.',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (current != null)
                  TextButton.icon(
                    onPressed: saving || uncertain || applyPending || applied
                        ? null
                        : () => setState(() {
                            proposal!['base_revision'] = current['revision'];
                            dirty = true;
                            notice =
                                'Base atualizada; revise o conteúdo antes de salvar.';
                          }),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Revisar com a base atual'),
                  ),
              ],
              if (kind.endsWith('_archive')) ...[
                field('reason', 'Motivo da proposta', 500, lines: 4),
                const Text(
                  'Nenhuma exclusão ou desativação será executada. Verifique dependências antes de publicar.',
                  style: TextStyle(fontSize: 12, color: muted),
                ),
              ] else ...[
                field('name', 'Nome', type ? 100 : 120),
                if (kind == 'brand_create')
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Endereço sugerido: ${!dirty && proposal?['suggested_slug'] != null ? str(proposal?['suggested_slug']) : proposedSlug(str(doc['name']))} • não reservado',
                      style: const TextStyle(fontSize: 12, color: emerald),
                    ),
                  ),
                if (kind == 'brand_rename' && current != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Slug atual preservado: ${str(current['slug'])}',
                      style: const TextStyle(fontSize: 12, color: emerald),
                    ),
                  ),
                if (type) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: parseColor(doc['color']),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: line),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: field('color', 'Cor hexadecimal', 7)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in [
                        '#116a48',
                        '#3b82f6',
                        '#f59e0b',
                        '#a855f7',
                        '#ef4444',
                        '#64748b',
                      ])
                        InkWell(
                          onTap: saving || uncertain || applyPending || applied
                              ? null
                              : () {
                                  change('color', c);
                                  setState(() => formKey++);
                                },
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: parseColor(c),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: doc['color'] == c ? ink : line,
                                width: doc['color'] == c ? 3 : 1,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  field('description', 'Descrição', 1000, lines: 3),
                ],
                if (role) ...[
                  const SizedBox(height: 12),
                  field('description', 'Finalidade do perfil', 1000, lines: 3),
                  const SizedBox(height: 12),
                  heading(
                    'Permissões propostas',
                    '${selected.length} selecionadas. Nenhuma permissão efetiva muda.',
                  ),
                  const SizedBox(height: 8),
                  for (final p in permissions)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        '${str(p['description'], str(p['resource']))} · ${_permissionsActions[str(p['action'])] ?? str(p['action'])}',
                        style: const TextStyle(fontSize: 13),
                      ),
                      subtitle: Text(
                        '${p['resource']}:${p['action']}',
                        style: const TextStyle(color: muted, fontSize: 11),
                      ),
                      value: selected.contains(p['id']),
                      onChanged: saving || uncertain || applyPending || applied
                          ? null
                          : (v) {
                              final next = {...selected};
                              if (v == true) {
                                next.add(str(p['id']));
                              } else {
                                next.remove(str(p['id']));
                              }
                              change('permission_ids', next.toList());
                            },
                    ),
                ],
              ],
              if (applied) ...[
                const SizedBox(height: 10),
                Text(
                  'Aplicação QA confirmada · recibo ${str(object(proposal?['applied'])['receipt'])}',
                  style: const TextStyle(
                    color: emerald,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              if (proposal?['receipt'] != null) ...[
                const SizedBox(height: 10),
                Text(
                  'Recibo: ${str(proposal?['receipt']).substring(0, str(proposal?['receipt']).length.clamp(0, 12).toInt())}…',
                  style: const TextStyle(color: emerald, fontSize: 11),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget saveBar() => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    decoration: const BoxDecoration(
      color: Colors.white,
      border: Border(top: BorderSide(color: line)),
    ),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1160),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (notice != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Text(
                  notice!,
                  style: TextStyle(
                    color: dirty || uncertain || applyPending
                        ? Colors.redAccent
                        : emerald,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            Text(
              applied
                  ? 'Tipo aplicado no QA • sem publicação em produção'
                  : 'Proposta privada • revisão ${proposal?['revision'] ?? 0} • nenhuma alteração aplicada',
              textAlign: TextAlign.center,
              style: const TextStyle(color: muted, fontSize: 11),
            ),
            const SizedBox(height: 5),
            if (canApplyType)
              FilledButton.icon(
                key: const Key('org-management-apply-type'),
                onPressed: saving ? null : applyType,
                icon: const Icon(Icons.check_circle_outline),
                label: Text(
                  applyPending
                      ? 'Recuperar aplicação QA'
                      : 'Aplicar tipo no QA',
                ),
              )
            else if (!applied)
              FilledButton.icon(
                key: const Key('org-management-save'),
                onPressed:
                    saving || applyPending || stale || !dirty && !uncertain
                    ? null
                    : save,
                icon: const Icon(Icons.save_outlined),
                label: Text(
                  saving
                      ? 'Salvando…'
                      : uncertain
                      ? 'Repetir mesma proposta'
                      : 'Salvar proposta privada',
                ),
              ),
          ],
        ),
      ),
    ),
  );
  Widget body(bool wide) {
    if (loading) {
      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          for (var i = 0; i < 4; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: card(Container(height: 70, color: _mint)),
            ),
        ],
      );
    }
    if (data == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 40, color: muted),
              const SizedBox(height: 12),
              Text(
                error ?? 'Piloto indisponível.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: () => load(),
                child: const Text('Tentar novamente'),
              ),
              TextButton(
                onPressed: () => nav('/configuracoes'),
                child: const Text('Configurações da conta'),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: EdgeInsets.all(wide ? 22 : 12),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1160),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (proposal != null)
                  editor(wide)
                else if (tab == 0)
                  brandsPane(wide)
                else if (tab == 1)
                  typesPane(wide)
                else if (tab == 2)
                  rolesPane(wide)
                else
                  proposalsPane(),
                const SizedBox(height: 14),
                const Text(
                  'Homologação • sem alteração de produção',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, fontSize: 11),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = DesktopMenuScope.contentWidth(context) >= 800;
    const tabs = ['Marcas', 'Tipos de cliente', 'Equipe', 'Propostas'];
    return PopScope(
      canPop: !saving && !dirty && !uncertain && !applyPending,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: Scaffold(
        backgroundColor: _paper,
        body: SafeArea(
          child: Column(
            children: [
              Container(
                color: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: back,
                      icon: const Icon(Icons.arrow_back),
                      tooltip: 'Voltar',
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Gestão da organização',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            brand?.name ?? 'Organização',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: muted),
                          ),
                        ],
                      ),
                    ),
                    const Chip(label: Text('QA')),
                    IconButton(
                      onPressed: saving
                          ? null
                          : () async {
                              if (await canLeave() && mounted) load();
                            },
                      icon: const Icon(Icons.refresh),
                      tooltip: 'Atualizar',
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: DesktopMenuFrame(
                  currentPath: widget.toolPath,
                  access: access,
                  enabled: !loading && !saving,
                  onPath: nav,
                  child: Column(
                    children: [
                      if (data != null)
                        Container(
                          color: Colors.white,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.all(8),
                            child: Row(
                              children: [
                                for (var i = 0; i < tabs.length; i++)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      label: Text(tabs[i]),
                                      selected: tab == i,
                                      onSelected: (yes) {
                                        if (yes) switchTab(i);
                                      },
                                      selectedColor: _mint,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      Expanded(child: body(wide)),
                      if (data != null && proposal != null) saveBar(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
