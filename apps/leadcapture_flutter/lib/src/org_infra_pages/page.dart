import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';

const _paper = Color(0xfff3f7f4),
    _line = Color(0xffdce6de),
    _soft = Color(0xffe3f3e8),
    _ink = Color(0xff1b3c30),
    _warn = Color(0xff925a20);
const _providers = {
  'atlas': 'Atlas Cloud',
  'openai': 'OpenAI',
  'gemini': 'Google Gemini',
  'grok': 'xAI Grok',
  'veo': 'Google Veo',
  'kling': 'Kling AI',
};
const _modalities = {
  'text': 'Texto',
  'image': 'Imagem',
  'video': 'Vídeo',
  'audio': 'Áudio',
};
String _label(String key) => _providers[key] ?? key;
String _tier(dynamic v) => switch (v) {
  'cheap' => 'Econômico',
  'expensive' => 'Premium',
  _ => 'Médio',
};

class OrgInfraPagesPage extends StatefulWidget {
  const OrgInfraPagesPage({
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
  final OrgInfraBackend? api;
  @override
  State<OrgInfraPagesPage> createState() => _InfraState();
}

class _InfraState extends State<OrgInfraPagesPage> {
  late final api = widget.api ?? HttpOrgInfraBackend();
  final input = TextEditingController(), search = TextEditingController();
  List<BrandChoice> choices = [];
  BrandChoice? brand;
  WorkspaceAccess? access;
  JsonMap? data;
  String? error, notice, storeId, selectedModel, selectedProvider, operation;
  JsonMap? pending;
  final Map<String, JsonMap> diagnostics = {};
  String category = 'text', mode = 'connect', providerFilter = 'all';
  bool loading = true, busy = false, expired = false;
  int epoch = 0;
  bool get domains => widget.toolPath == '/dominio';
  bool get enabled => data?['drafts_enabled'] == true;
  bool get ready =>
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      (!domains || access?.modules['catalog'] == true);
  bool get locked => busy || pending != null;
  List<JsonMap> get stores => objects(data?['stores']);
  List<JsonMap> get linked =>
      objects(data?['domains']).where((x) => x['store_id'] == storeId).toList();
  List<JsonMap> get drafts => objects(data?['drafts']);
  List<JsonMap> get activeDrafts =>
      drafts.where((x) => x['status'] == 'draft').toList();
  @override
  void initState() {
    super.initState();
    initialize();
  }

  @override
  void dispose() {
    epoch++;
    input.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> initialize([BrandChoice? choice]) async {
    if (locked) return;
    final e = ++epoch;
    setState(() {
      loading = true;
      error = null;
      notice = null;
      data = null;
      diagnostics.clear();
      brand = null;
      access = null;
      storeId = null;
      selectedModel = null;
      selectedProvider = null;
      input.clear();
      search.clear();
    });
    try {
      final bset = await widget.workspace.brands(widget.session);
      if (!mounted || e != epoch) return;
      choices = bset.items;
      final b = choices
          .where((x) => x.available && x.id == (choice?.id ?? bset.activeId))
          .firstOrNull;
      if (b == null) {
        error = 'Selecione uma organização ativa.';
        return;
      }
      if (choice != null) {
        await widget.workspace.activateBrand(widget.session, b.id);
      }
      final a = await widget.workspace.access(widget.session, b.id);
      if (!mounted || e != epoch) return;
      brand = b;
      access = a;
      if (!ready) {
        error = 'Módulo indisponível nesta organização.';
        return;
      }
      final fresh = domains
          ? await api.domains(widget.session, b.id)
          : await api.providers(widget.session, b.id);
      if (mounted && e == epoch) {
        data = fresh;
        storeId = stores.firstOrNull?['id'] as String?;
      }
    } catch (x) {
      if (mounted && e == epoch) {
        expired = x is ApiFailure && x.status == 401;
        error = x is ApiFailure
            ? x.message
            : 'Não foi possível carregar esta área.';
      }
    } finally {
      if (mounted && e == epoch) setState(() => loading = false);
    }
  }

  Future<void> refresh() async {
    if (!ready || busy || pending != null) return;
    final b = brand!, e = ++epoch;
    setState(() {
      loading = true;
      error = null;
      notice = null;
      data = null;
      diagnostics.clear();
    });
    try {
      final fresh = domains
          ? await api.domains(widget.session, b.id)
          : await api.providers(widget.session, b.id);
      if (mounted && e == epoch) {
        data = fresh;
        if (!stores.any((s) => s['id'] == storeId)) {
          storeId = stores.firstOrNull?['id'] as String?;
        }
      }
    } catch (x) {
      if (mounted && e == epoch) {
        expired = x is ApiFailure && x.status == 401;
        error = x is ApiFailure ? x.message : 'Não foi possível atualizar.';
      }
    } finally {
      if (mounted && e == epoch) setState(() => loading = false);
    }
  }

  Future<void> pickBrand() async {
    if (locked) return;
    final b = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Organização')),
            for (final c in choices)
              ListTile(
                enabled: c.available,
                title: Text(c.name),
                leading: const Icon(Icons.business_outlined),
                trailing: c.id == brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                onTap: c.available ? () => Navigator.pop(ctx, c) : null,
              ),
          ],
        ),
      ),
    );
    if (mounted && b != null && b.id != brand?.id) await initialize(b);
  }

  Future<void> navigate(String path) async {
    if (path == widget.toolPath || locked) return;
    await openDesktopDestination(
      context,
      path: path,
      currentPath: widget.toolPath,
      session: widget.session,
      access: access,
      enabled: ready,
      confirmLeave: () async => !locked,
    );
  }

  Future<bool> confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Voltar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;
  Future<void> save(JsonMap draft) async {
    if (!enabled || !ready || locked) return;
    if (!await confirm(
          'Salvar proposta privada?',
          'Isso registra somente uma proposta desta marca. Não conecta domínio, não compra, não altera algoritmo e não consome créditos.',
          'Salvar proposta',
        ) ||
        !mounted) {
      return;
    }
    pending = Map.of(draft);
    operation = infraOperation();
    await retrySave();
  }

  Future<void> retrySave() async {
    if (pending == null || operation == null || busy || brand == null) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    bool done = false;
    try {
      final result = await api.saveDraft(
        widget.session,
        brand!.id,
        pending!,
        operation!,
      );
      if (!mounted) return;
      if (result['status'] != 'draft' && result['status'] != 'cancelled') {
        throw const ApiFailure('Resultado sem confirmação.');
      }
      done = true;
      notice = 'Proposta registrada. Nenhuma conexão foi alterada.';
    } catch (x) {
      if (mounted) {
        error = x is ApiFailure
            ? x.message
            : 'Operação não confirmada. Repetir usa o mesmo identificador.';
        if (x is ApiFailure &&
            x.status != null &&
            x.status! >= 400 &&
            x.status! < 500) {
          pending = null;
          operation = null;
        }
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (done && mounted) {
      pending = null;
      operation = null;
      input.clear();
      selectedModel = null;
      selectedProvider = null;
      await refresh();
      if (mounted) {
        setState(
          () => notice = 'Proposta registrada. Nenhuma conexão foi alterada.',
        );
      }
    }
  }

  Future<void> retire(JsonMap d) async {
    if (locked || !enabled || !ready) return;
    if (!await confirm(
          'Cancelar proposta?',
          'A proposta ficará no histórico. Nenhum domínio ou provedor será afetado.',
          'Cancelar proposta',
        ) ||
        !mounted) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    bool done = false;
    try {
      final r = await api.cancelDraft(widget.session, brand!.id, str(d['id']));
      if (r['status'] != 'cancelled') {
        throw const ApiFailure('Cancelamento sem confirmação.');
      }
      done = true;
    } catch (x) {
      if (mounted) {
        error = x is ApiFailure
            ? x.message
            : 'Não foi possível confirmar o cancelamento.';
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (done && mounted) await refresh();
  }

  Future<void> diagnose(JsonMap d) async {
    if (locked ||
        data?['diagnostic_enabled'] != true ||
        !ready ||
        storeId == null) {
      return;
    }
    final b = brand!, id = storeId!, host = str(d['domain']);
    setState(() {
      busy = true;
      error = null;
      diagnostics.remove('$id:$host');
    });
    try {
      final r = await api.diagnoseDomain(widget.session, b.id, id, host);
      if (mounted && brand?.id == b.id && storeId == id) {
        if (r['store_id'] != id ||
            r['domain'] != host ||
            r['mutation_performed'] != false) {
          throw const ApiFailure('Diagnóstico sem confirmação.');
        }
        diagnostics['$id:$host'] = r;
      }
    } catch (x) {
      if (mounted) {
        error = x is ApiFailure
            ? x.message
            : 'Não foi possível consultar o DNS.';
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String dnsStatus(dynamic v) => switch (v) {
    'matched' => 'Encontrado',
    'not_matched' => 'Não corresponde',
    'unavailable' => 'Consulta indisponível',
    _ => 'Destino não configurado',
  };
  Widget diagnosticPanel(JsonMap r) {
    final checks = object(r['checks']), guide = object(r['guide']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            pill(
              'TXT: ${dnsStatus(checks['txt'])}',
              color: checks['txt'] == 'matched'
                  ? _soft
                  : const Color(0xffffefdb),
            ),
            pill(
              'Destino: ${dnsStatus(checks['connection'])}',
              color: checks['connection'] == 'matched'
                  ? _soft
                  : const Color(0xffffefdb),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final record in [
          object(guide['verification']),
          object(guide['connection']),
        ])
          if (record.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: card(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${record['type']} • ${record['host']}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            str(record['value']),
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        IconButton(
                          onPressed: () => copy(str(record['value'])),
                          icon: const Icon(Icons.copy_outlined, size: 16),
                          tooltip: 'Copiar valor DNS',
                        ),
                      ],
                    ),
                  ],
                ),
                padding: const EdgeInsets.all(9),
              ),
            ),
        const Text(
          'Consulta somente leitura. HTTPS não verificado e nenhum estado foi alterado.',
          style: TextStyle(fontSize: 11, color: muted),
        ),
      ],
    );
  }

  void copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Copiado.')));
  }

  Widget card(
    Widget child, {
    Color color = Colors.white,
    EdgeInsets padding = const EdgeInsets.all(18),
  }) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: _line),
    ),
    child: child,
  );
  Widget pill(String text, {Color color = _soft, Color ink = _ink}) =>
      Container(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 10),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: ink,
          ),
        ),
      );
  Widget title(String a, String b) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        a,
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 5),
      Text(b, style: const TextStyle(color: muted, fontSize: 13, height: 1.4)),
    ],
  );
  Widget info(
    String s, {
    IconData icon = Icons.info_outline,
    bool warning = false,
  }) => card(
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: warning ? _warn : emerald, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(s, style: const TextStyle(fontSize: 12, height: 1.45)),
        ),
      ],
    ),
    color: warning ? const Color(0xfffff5e6) : _soft,
    padding: const EdgeInsets.all(13),
  );
  Widget heading() => Row(
    children: [
      Icon(
        domains ? Icons.language : Icons.auto_awesome_outlined,
        color: emerald,
        size: 24,
      ),
      const SizedBox(width: 9),
      Expanded(
        child: Text(
          domains ? 'Domínios' : 'Provedores IA',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        ),
      ),
      if (MediaQuery.sizeOf(context).width < 600)
        IconButton(
          onPressed: locked ? null : pickBrand,
          tooltip: brand?.name ?? 'Organização',
          icon: const Icon(Icons.business_outlined, size: 20),
        )
      else
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 180),
          child: TextButton.icon(
            onPressed: locked ? null : pickBrand,
            icon: const Icon(Icons.business_outlined, size: 17),
            label: Text(
              brand?.name ?? 'Organização',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
    ],
  );
  Widget skeleton() => Padding(
    padding: const EdgeInsets.all(20),
    child: ListView(
      children: List.generate(
        4,
        (i) => Container(
          height: i == 0 ? 100 : 130,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: Colors.white,
            border: Border.all(color: _line),
          ),
          child: Align(
            alignment: Alignment.topLeft,
            child: Container(
              width: 140,
              height: 18,
              margin: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: _line,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  Widget metrics(List<(String, String, IconData)> xs) => LayoutBuilder(
    builder: (context, b) {
      final compact = b.maxWidth < 500;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, x) in xs.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: SizedBox(
                height: compact ? 116 : 112,
                child: card(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(x.$3, color: emerald, size: compact ? 18 : 20),
                      SizedBox(height: compact ? 7 : 10),
                      Text(
                        x.$1,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 15 : 19,
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        x.$2,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: muted,
                          fontSize: compact ? 10 : 11,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ),
                  padding: EdgeInsets.all(compact ? 10 : 16),
                ),
              ),
            ),
          ],
        ],
      );
    },
  );
  Widget topContent() {
    if (domains) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title(
            'Seu endereço na internet',
            'Organize os domínios da loja, prepare uma nova conexão e acompanhe os registros.',
          ),
          const SizedBox(height: 14),
          metrics([
            ('${linked.length}', 'Domínios cadastrados', Icons.language),
            (
              '${linked.where((d) => ['verified', 'active'].contains(d['recorded_status'])).length}',
              'Com registro anterior',
              Icons.verified_outlined,
            ),
            (
              '${activeDrafts.length}',
              'Propostas privadas',
              Icons.description_outlined,
            ),
          ]),
        ],
      );
    }
    final atlas = objects(
      data?['providers'],
    ).where((p) => p['provider'] == 'atlas').firstOrNull;
    final routes = objects(
      data?['algorithms'],
    ).where((r) => r['enabled'] == true && r['coming_soon'] != true).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Inteligência da organização',
          'Acompanhe a configuração global e explore os modelos de cada modalidade.',
        ),
        const SizedBox(height: 14),
        metrics([
          (
            atlas?['credential_declared'] == true && atlas?['active'] == true
                ? 'Declarada'
                : 'Não confirmada',
            'Credencial Atlas global',
            Icons.cloud_outlined,
          ),
          ('$routes', 'Rotas registradas', Icons.route_outlined),
          (
            '${activeDrafts.length}',
            'Propostas privadas',
            Icons.bookmark_outline,
          ),
        ]),
      ],
    );
  }

  String domainStatus(dynamic v) => switch (v) {
    'active' => 'Ativo • registro anterior',
    'verified' => 'Verificado • registro anterior',
    'failed' => 'Falhou • registro anterior',
    'pending' => 'Pendente',
    _ => 'Não confirmado',
  };
  Widget existingDomains() => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Domínios da loja',
          'O estado abaixo é cadastral, não uma consulta DNS de agora.',
        ),
        const SizedBox(height: 14),
        if (stores.isEmpty)
          const Text('Nenhuma loja ativa ou em rascunho encontrada.'),
        if (stores.isNotEmpty)
          DropdownButtonFormField<String>(
            initialValue: storeId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Loja'),
            items: [
              for (final s in stores)
                DropdownMenuItem(
                  value: str(s['id']),
                  child: Text(str(s['name']), overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: locked ? null : (v) => setState(() => storeId = v),
          ),
        if (stores.any((s) => s['id'] == storeId)) ...[
          const SizedBox(height: 12),
          card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Endereço público cadastrado',
                  style: TextStyle(fontSize: 12, color: muted),
                ),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        str(
                          stores.firstWhere((s) => s['id'] == storeId)['slug'],
                        ),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copiar slug',
                      icon: const Icon(Icons.copy_outlined, size: 18),
                      onPressed: () => copy(
                        str(
                          stores.firstWhere((s) => s['id'] == storeId)['slug'],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            color: _paper,
            padding: const EdgeInsets.all(12),
          ),
        ],
        const SizedBox(height: 12),
        if (linked.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Text('Nenhum domínio personalizado cadastrado nesta loja.'),
          ),
        for (final d in linked)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.language, color: emerald),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          str(d['domain']),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Copiar domínio',
                        icon: const Icon(Icons.copy_outlined, size: 17),
                        onPressed: () => copy(str(d['domain'])),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 7,
                    runSpacing: 5,
                    children: [
                      pill(
                        domainStatus(d['recorded_status']),
                        color:
                            [
                              'verified',
                              'active',
                            ].contains(d['recorded_status'])
                            ? _soft
                            : const Color(0xffffefdb),
                      ),
                      if (d['primary'] == true) pill('Principal cadastrado'),
                    ],
                  ),
                  const SizedBox(height: 7),
                  const Text(
                    'DNS e HTTPS atuais não foram comprovados.',
                    style: TextStyle(fontSize: 11, color: muted),
                  ),
                  if (data?['diagnostic_enabled'] == true)
                    TextButton.icon(
                      key: ValueKey('infra-dns-${d['domain']}'),
                      onPressed: locked ? null : () => diagnose(d),
                      icon: const Icon(Icons.search, size: 17),
                      label: const Text('Consultar DNS (somente leitura)'),
                    ),
                  if (diagnostics['$storeId:${d['domain']}'] != null)
                    diagnosticPanel(diagnostics['$storeId:${d['domain']}']!),
                ],
              ),
              color: _paper,
              padding: const EdgeInsets.all(12),
            ),
          ),
      ],
    ),
  );
  List<String> suggestions() {
    final t = input.text.trim().toLowerCase();
    if (mode == 'connect' || t.contains('.')) {
      return [if (validInfraDomain(t) != null) validInfraDomain(t)!];
    }
    if (!RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(t)) {
      return [];
    }
    return [
      '.com',
      '.online',
      '.shop',
      '.store',
      '.site',
    ].map((s) => '$t$s').toList();
  }

  Widget domainPlanner() {
    final registrar = object(data?['registrar']), sn = suggestions();
    return card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title(
            'Nova conexão',
            'Prepare a próxima etapa sem modificar o endereço atual.',
          ),
          const SizedBox(height: 14),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: 'connect',
                label: Text('Já tenho'),
                icon: Icon(Icons.link),
              ),
              ButtonSegment(
                value: 'buy',
                label: Text('Quero comprar'),
                icon: Icon(Icons.shopping_bag_outlined),
              ),
            ],
            selected: {mode},
            onSelectionChanged: locked
                ? null
                : (x) => setState(() => mode = x.first),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('infra-domain-input'),
            enabled: !locked,
            controller: input,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: mode == 'connect'
                  ? 'Domínio existente'
                  : 'Nome ou domínio',
              hintText: mode == 'connect' ? 'minhaloja.com.br' : 'minhaloja',
            ),
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 9),
          if (input.text.isNotEmpty && sn.isEmpty)
            const Text(
              'Use um nome DNS válido, sem protocolo, porta ou caminho.',
              style: TextStyle(color: _warn, fontSize: 12),
            ),
          if (mode == 'buy')
            info(
              registrar['credential_declared'] == true
                  ? 'Há configuração indicada para o registrador. Nenhum preço ou disponibilidade foi consultado.'
                  : 'Registrador sem configuração confirmada. Sugestões são locais, não disponibilidade.',
              warning: true,
            ),
          for (final s in sn)
            Padding(
              padding: const EdgeInsets.only(top: 9),
              child: card(
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            mode == 'buy'
                                ? 'Disponibilidade não consultada'
                                : 'Formato válido • DNS não consultado',
                            style: const TextStyle(fontSize: 11, color: muted),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      key: const Key('infra-domain-save'),
                      onPressed: enabled && !locked && storeId != null
                          ? () => save({
                              'kind': 'domain',
                              'store_id': storeId,
                              'domain': s,
                              'mode': mode,
                            })
                          : null,
                      child: const Text('Propor'),
                    ),
                  ],
                ),
                color: _paper,
                padding: const EdgeInsets.all(10),
              ),
            ),
          const SizedBox(height: 14),
          info(
            data?['target_state'] == 'declared'
                ? 'Destino declarado pelo servidor, ainda sem comprovação de DNS/HTTPS. Ativação bloqueada.'
                : 'Ativação bloqueada até confirmar o destino de hospedagem e os registros DNS/HTTPS. Não copie o IP antigo para a configuração.',
            warning: true,
            icon: Icons.shield_outlined,
          ),
          if (!enabled) ...[
            const SizedBox(height: 10),
            const Text(
              'Propostas persistentes aguardam a habilitação do piloto desta marca.',
              style: TextStyle(color: muted, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }

  Widget policyPanel() {
    final policy = str(data?['policy'], 'unconfirmed');
    final a = objects(
      data?['algorithms'],
    ).where((x) => x['category'] == category).firstOrNull;
    final provider = a == null
        ? null
        : objects(
            data?['providers'],
          ).where((x) => x['provider'] == a['provider']).firstOrNull;
    return card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: [
              pill(
                policy == 'global'
                    ? 'Gerenciada pelo Admin Global'
                    : policy == 'legacy'
                    ? 'Política legada declarada'
                    : 'Política não confirmada',
              ),
              pill('Sem teste de conexão', color: const Color(0xffffefdb)),
            ],
          ),
          const SizedBox(height: 14),
          const Text(
            'Modelo registrado',
            style: TextStyle(fontSize: 13, color: muted),
          ),
          const SizedBox(height: 5),
          Text(
            a == null
                ? 'Não configurado no registro'
                : _label(str(a['provider'])),
            style: const TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.w800,
              color: _ink,
            ),
          ),
          if (a != null) ...[
            Text(
              str(a['model']),
              style: const TextStyle(fontSize: 12, color: _ink),
            ),
            const SizedBox(height: 8),
            pill(
              a['enabled'] == true && a['coming_soon'] != true
                  ? 'Algoritmo habilitado'
                  : 'Algoritmo indisponível',
            ),
          ],
          const SizedBox(height: 13),
          Text(
            provider?['credential_declared'] == true &&
                    provider?['active'] == true
                ? 'Credencial declarada no escopo mostrado. A validade ainda não foi testada.'
                : 'Credencial não confirmada para esta rota.',
            style: const TextStyle(fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 12),
          const Text(
            'A página não recebe nem exibe chaves. As preferências globais não são alteradas pela organização.',
            style: TextStyle(color: muted, fontSize: 11, height: 1.4),
          ),
        ],
      ),
      color: _soft,
    );
  }

  Widget providerCards() {
    return card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title(
            'Conexões registradas',
            'Atlas é exclusivamente global; provedores diretos mostram apenas o cadastro exato da marca.',
          ),
          const SizedBox(height: 10),
          for (final p in objects(data?['providers']))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: card(
                Row(
                  children: [
                    Icon(
                      p['provider'] == 'atlas'
                          ? Icons.cloud_outlined
                          : Icons.extension_outlined,
                      color: emerald,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _label(str(p['provider'])),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            p['source'] == 'global'
                                ? 'Admin Global'
                                : 'Escopo exato da marca',
                            style: const TextStyle(color: muted, fontSize: 10),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: pill(
                        p['credential_declared'] == true && p['active'] == true
                            ? 'Declarada'
                            : 'Não confirmada',
                        color:
                            p['credential_declared'] == true &&
                                p['active'] == true
                            ? _soft
                            : const Color(0xffffefdb),
                      ),
                    ),
                  ],
                ),
                color: _paper,
                padding: const EdgeInsets.all(11),
              ),
            ),
        ],
      ),
    );
  }

  Widget catalogPanel() {
    final cat = object(object(data?['models'])[category]);
    final q = search.text.trim().toLowerCase();
    final entries = <({String provider, JsonMap model})>[
      for (final p in cat.entries)
        if (providerFilter == 'all' || p.key == providerFilter)
          for (final m in objects(p.value))
            if (q.isEmpty ||
                '${m['label']} ${m['id']}'.toLowerCase().contains(q))
              (provider: p.key, model: m),
    ];
    return card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title(
            'Catálogo de modelos',
            'Lista estática do produto. Não é preço nem disponibilidade consultada no provedor.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final c in _modalities.entries)
                ChoiceChip(
                  label: Text(c.value),
                  selected: category == c.key,
                  onSelected: locked
                      ? null
                      : (_) => setState(() {
                          category = c.key;
                          selectedModel = null;
                          selectedProvider = null;
                          providerFilter = 'all';
                        }),
                ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            enabled: !locked,
            controller: search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              labelText: 'Buscar modelo',
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: ValueKey(category),
            initialValue: providerFilter,
            decoration: const InputDecoration(labelText: 'Provedor'),
            isExpanded: true,
            items: [
              const DropdownMenuItem(value: 'all', child: Text('Todos')),
              for (final p in cat.keys)
                DropdownMenuItem(value: p, child: Text(_label(p))),
            ],
            onChanged: locked
                ? null
                : (v) => setState(() => providerFilter = v ?? 'all'),
          ),
          const SizedBox(height: 14),
          if (entries.isEmpty) const Text('Nenhum modelo atende ao filtro.'),
          for (final e in entries.take(40))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(
                key: ValueKey('infra-model-${e.model['id']}'),
                onTap: locked
                    ? null
                    : () => setState(() {
                        selectedProvider = e.provider;
                        selectedModel = str(e.model['id']);
                      }),
                borderRadius: BorderRadius.circular(14),
                child: card(
                  Row(
                    children: [
                      Icon(
                        selectedProvider == e.provider &&
                                selectedModel == e.model['id']
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: emerald,
                        size: 18,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              str(e.model['label']),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              str(e.model['id']),
                              style: const TextStyle(
                                color: muted,
                                fontSize: 10,
                              ),
                            ),
                            if (e.model['references'] == true)
                              const Text(
                                'Catálogo indica referência de imagem',
                                style: TextStyle(fontSize: 10, color: emerald),
                              ),
                          ],
                        ),
                      ),
                      pill(_tier(e.model['tier']), color: _soft),
                    ],
                  ),
                  color:
                      selectedProvider == e.provider &&
                          selectedModel == e.model['id']
                      ? _soft
                      : _paper,
                  padding: const EdgeInsets.all(12),
                ),
              ),
            ),
          if (entries.length > 40)
            const Text(
              'Mostrando 40 modelos; refine a busca.',
              style: TextStyle(fontSize: 11, color: muted),
            ),
          if (selectedModel != null) ...[
            const SizedBox(height: 14),
            FilledButton.icon(
              key: const Key('infra-provider-save'),
              onPressed: enabled && !locked
                  ? () => save({
                      'kind': 'provider',
                      'category': category,
                      'provider': selectedProvider,
                      'model': selectedModel,
                    })
                  : null,
              icon: const Icon(Icons.bookmark_outline),
              label: const Text('Salvar como proposta interna'),
            ),
            const SizedBox(height: 5),
            const Text(
              'Não altera a rota padrão, não envia ao Admin Global e não habilita execução.',
              style: TextStyle(color: muted, fontSize: 11),
            ),
          ],
          if (!enabled) ...[
            const SizedBox(height: 11),
            const Text(
              'O piloto de propostas ainda não está habilitado para esta marca.',
              style: TextStyle(fontSize: 11, color: muted),
            ),
          ],
        ],
      ),
    );
  }

  Widget draftList() => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Propostas privadas',
          'Rascunhos reversíveis desta organização. Nenhuma ação externa.',
        ),
        const SizedBox(height: 10),
        if (drafts.isEmpty) const Text('Nenhuma proposta registrada.'),
        for (final d in drafts)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: card(
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.description_outlined,
                    color: emerald,
                    size: 20,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          domains
                              ? str(object(d['payload'])['domain'])
                              : str(object(d['payload'])['model']),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          d['status'] == 'cancelled'
                              ? 'Cancelada'
                              : 'Rascunho • não executado',
                          style: const TextStyle(color: muted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  if (d['status'] == 'draft')
                    IconButton(
                      tooltip: 'Cancelar proposta',
                      onPressed: enabled && !locked ? () => retire(d) : null,
                      icon: const Icon(
                        Icons.cancel_outlined,
                        color: muted,
                        size: 20,
                      ),
                    ),
                ],
              ),
              color: _paper,
              padding: const EdgeInsets.all(12),
            ),
          ),
      ],
    ),
  );
  Widget twoCols(Widget a, Widget b, double width) => width < 790
      ? Column(children: [a, const SizedBox(height: 14), b])
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: a),
            const SizedBox(width: 15),
            Expanded(child: b),
          ],
        );
  Widget content() => LayoutBuilder(
    builder: (context, b) {
      return RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          padding: EdgeInsets.all(b.maxWidth < 720 ? 14 : 24),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1220),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    topContent(),
                    const SizedBox(height: 16),
                    if (error != null) ...[
                      info(error!, warning: true),
                      const SizedBox(height: 10),
                    ],
                    if (notice != null) ...[
                      info(notice!),
                      const SizedBox(height: 10),
                    ],
                    if (pending != null) ...[
                      card(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Tentativa sem confirmação',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Recupere a mesma proposta antes de trocar de organização.',
                              style: TextStyle(fontSize: 12, color: muted),
                            ),
                            const SizedBox(height: 7),
                            FilledButton(
                              onPressed: busy ? null : retrySave,
                              child: const Text('Recuperar proposta'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (domains)
                      twoCols(existingDomains(), domainPlanner(), b.maxWidth)
                    else if (b.maxWidth < 790) ...[
                      policyPanel(),
                      const SizedBox(height: 12),
                      catalogPanel(),
                      const SizedBox(height: 12),
                      providerCards(),
                    ] else
                      twoCols(
                        Column(
                          children: [
                            policyPanel(),
                            const SizedBox(height: 12),
                            providerCards(),
                          ],
                        ),
                        catalogPanel(),
                        b.maxWidth,
                      ),
                    const SizedBox(height: 15),
                    draftList(),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !locked,
    child: Scaffold(
      backgroundColor: _paper,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
              child: Row(
                children: [
                  IconButton(
                    onPressed: locked ? null : () => navigate('/assistente'),
                    icon: const Icon(Icons.arrow_back),
                    tooltip: 'Voltar ao assistente',
                  ),
                  Expanded(child: heading()),
                  IconButton(
                    onPressed: locked || loading ? null : refresh,
                    icon: const Icon(Icons.refresh),
                    tooltip: 'Atualizar',
                  ),
                  if (MediaQuery.sizeOf(context).width >= 720)
                    IconButton(
                      onPressed: locked ? null : widget.onLogout,
                      icon: const Icon(Icons.logout),
                      tooltip: 'Sair',
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: DesktopMenuFrame(
                currentPath: widget.toolPath,
                access: access,
                enabled: !locked,
                onPath: navigate,
                child: loading
                    ? skeleton()
                    : data == null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                domains
                                    ? Icons.language
                                    : Icons.auto_awesome_outlined,
                                size: 48,
                                color: muted,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                error ?? 'Área indisponível.',
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 12),
                              FilledButton(
                                onPressed: expired
                                    ? widget.onLogout
                                    : () => initialize(),
                                child: Text(
                                  expired
                                      ? 'Entrar novamente'
                                      : 'Tentar novamente',
                                ),
                              ),
                              if (choices.isNotEmpty)
                                TextButton(
                                  onPressed: pickBrand,
                                  child: const Text('Escolher organização'),
                                ),
                            ],
                          ),
                        ),
                      )
                    : content(),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
