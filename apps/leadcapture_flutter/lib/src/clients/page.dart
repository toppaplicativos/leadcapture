import 'dart:async';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import '../inbox/api.dart' show InboxLaunch;
import 'api.dart';
import 'controller.dart';

const _mint = Color(0xffe2f4eb),
    _accent = Color(0xff146b49),
    _paper = Color(0xfff6f7f6);
const clientStatuses = {
  'new': 'Novo',
  'contacted': 'Contatado',
  'replied': 'Respondeu',
  'negotiating': 'Negociando',
  'converted': 'Convertido',
  'lost': 'Perdido',
  'inactive': 'Inativo',
};
String _initials(String name) => name
    .trim()
    .split(RegExp(r'\s+'))
    .where((s) => s.isNotEmpty)
    .take(2)
    .map((s) => s.characters.first.toUpperCase())
    .join();
String _date(dynamic v) {
  final d = DateTime.tryParse(str(v));
  return d == null
      ? 'Sem registro'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

Color _statusColor(String s) => switch (s) {
  'converted' => _accent,
  'negotiating' => const Color(0xff856212),
  'lost' => const Color(0xffab3c3c),
  'inactive' => muted,
  _ => ink,
};
Color _typeColor(dynamic raw) {
  final v = str(raw);
  final n = RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(v)
      ? int.tryParse(v.substring(1), radix: 16)
      : null;
  return n == null ? _accent : Color(0xff000000 | n);
}

class ClientsPage extends StatefulWidget {
  const ClientsPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.backend,
    required this.onLogout,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final ClientsBackend backend;
  final Future<void> Function() onLogout;
  @override
  State<ClientsPage> createState() => _ClientsPageState();
}

class _ClientsPageState extends State<ClientsPage> {
  late final ClientsController state;
  final search = TextEditingController();
  Timer? debounce;
  @override
  void initState() {
    super.initState();
    state = ClientsController(widget.session, widget.workspace, widget.backend);
    state.initialize();
  }

  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    state.dispose();
    super.dispose();
  }

  void path(String p) => openDesktopDestination(
    context,
    path: p,
    currentPath: '/clientes',
    session: widget.session,
    access: state.access,
    enabled: !state.writing && !state.expired,
  );
  void toast(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  Future<void> chooseBrand() async {
    if (state.writing) return;
    final b = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text(
                'Organização',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
              ),
            ),
            for (final b in state.brands)
              ListTile(
                leading: const Icon(Icons.business_outlined),
                title: Text(b.name),
                enabled: b.available,
                trailing: state.brand?.id == b.id
                    ? const Icon(Icons.check, color: _accent)
                    : null,
                onTap: b.available ? () => Navigator.pop(c, b) : null,
              ),
          ],
        ),
      ),
    );
    if (mounted && b != null && b.id != state.brand?.id) {
      debounce?.cancel();
      search.clear();
      await state.initialize(b);
    }
  }

  Future<void> edit([ClientRecord? c]) async {
    if (!state.ready || state.writing || c != null && state.detailLoading) {
      return;
    }
    final b = state.brand!.id, op = state.operation();
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ClientDialog(
        client: c,
        types: state.types,
        brand: state.brand!.name,
        save: (fields) async {
          if (state.brand?.id != b) {
            throw const ApiFailure('Organização alterada.');
          }
          await state.save(fields, op, existing: c);
        },
      ),
    );
    if (mounted && ok == true) {
      toast(c == null ? 'Cliente cadastrado.' : 'Cadastro atualizado.');
    }
  }

  Future<void> archive(ClientRecord c) async {
    final b = state.brand?.id;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Arquivar cliente?'),
        content: Text(
          '“${c.name}” será removido da lista ativa de ${state.brand?.name}. O histórico não será apagado.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Arquivar'),
          ),
        ],
      ),
    );
    if (yes != true ||
        !mounted ||
        b != state.brand?.id ||
        state.selected?.id != c.id) {
      return;
    }
    try {
      await state.archive(c);
      if (mounted) toast('Cliente arquivado.');
    } catch (e) {
      if (mounted) toast(state.message(e));
    }
  }

  Future<void> types() async {
    if (!state.ready || state.writing) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AnimatedBuilder(
        animation: state,
        builder: (ctx, _) => AlertDialog(
          title: const Text('Tipos de clientes'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Organize os perfis de relacionamento da sua marca.',
                  style: TextStyle(color: muted),
                ),
                const SizedBox(height: 14),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final t in state.types)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(
                            backgroundColor: _typeColor(
                              t['color'],
                            ).withValues(alpha: .12),
                            child: Icon(
                              Icons.label_outline,
                              color: _typeColor(t['color']),
                            ),
                          ),
                          title: Text(str(t['name'])),
                          subtitle: Text(
                            str(t['description'], 'Sem descrição'),
                          ),
                          trailing: IconButton(
                            tooltip: 'Editar tipo',
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: state.writing ? null : () => editType(t),
                          ),
                        ),
                      if (state.types.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(14),
                          child: Text('Nenhum tipo cadastrado.'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: state.writing ? null : () => Navigator.pop(ctx),
              child: const Text('Fechar'),
            ),
            FilledButton.icon(
              onPressed: state.writing ? null : () => editType(),
              icon: const Icon(Icons.add),
              label: const Text('Novo tipo'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> editType([JsonMap? existing]) async {
    final op = state.operation(), b = state.brand!.id;
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _TypeDialog(
        existing: existing,
        save: (fields) async {
          if (state.brand?.id != b) {
            throw const ApiFailure('Organização alterada.');
          }
          await state.saveType(fields, op, existing: existing);
        },
      ),
    );
  }

  Future<void> filters() async {
    String status = state.status,
        type = state.type,
        city = state.city,
        tag = state.tag;
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              22,
              2,
              22,
              22 + MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Filtros de clientes',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 16),
                _select('Status', status, {
                  '': 'Todos',
                  ...clientStatuses,
                }, (v) => set(() => status = v)),
                const SizedBox(height: 10),
                _select('Tipo', type, {
                  '': 'Todos',
                  for (final t in state.types) str(t['name']): str(t['name']),
                  if (type.isNotEmpty) type: type,
                }, (v) => set(() => type = v)),
                const SizedBox(height: 10),
                _select('Cidade', city, {
                  '': 'Todas',
                  for (final t in state.cities)
                    str(t['value']): str(t['value']),
                  if (city.isNotEmpty) city: city,
                }, (v) => set(() => city = v)),
                const SizedBox(height: 10),
                TextFormField(
                  initialValue: tag,
                  decoration: const InputDecoration(
                    labelText: 'Etiqueta exata',
                  ),
                  onChanged: (v) => tag = v,
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Aplicar filtros'),
                ),
                TextButton(
                  onPressed: () {
                    status = '';
                    type = '';
                    city = '';
                    tag = '';
                    Navigator.pop(ctx, true);
                  },
                  child: const Text('Limpar filtros'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && result == true) {
      state.status = status;
      state.type = type;
      state.city = city;
      state.tag = tag.trim();
      state.load();
    }
  }

  void openConversation(JsonMap t) {
    final c = state.selected, b = state.brand;
    if (c == null || b == null || state.writing || !state.whatsapp) return;
    final phone = str(t['contact_phone']).replaceAll(RegExp(r'\D'), '');
    if (phone.isEmpty || phone != c.phone.replaceAll(RegExp(r'\D'), '')) return;
    Navigator.pushNamed(
      context,
      '/mensagens',
      arguments: InboxLaunch(widget.session, b.id, str(t['id']), phone),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: state,
    builder: (context, _) {
      final compact = MediaQuery.sizeOf(context).width < 720;
      return Scaffold(
        backgroundColor: _paper,
        body: SafeArea(
          child: Column(
            children: [
              Container(
                color: Colors.white,
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 14 : 24,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    if (compact && state.selected != null)
                      IconButton(
                        tooltip: 'Voltar à lista',
                        onPressed: state.writing
                            ? null
                            : () => state.select(null),
                        icon: const Icon(Icons.arrow_back),
                      ),
                    Expanded(
                      flex: compact ? 4 : 2,
                      child: Wordmark(size: compact ? 27 : 30),
                    ),
                    if (!compact) const Spacer(),
                    if (!compact) const DesktopMenuSwitch(),
                    Expanded(
                      flex: compact ? 3 : 1,
                      child: TextButton.icon(
                        onPressed: state.writing ? null : chooseBrand,
                        icon: const Icon(Icons.business_outlined, size: 17),
                        label: Text(
                          state.brand?.name ?? 'Organização',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Atualizar',
                      onPressed: state.writing
                          ? null
                          : () {
                              if (state.ready) {
                                state.load();
                                if (state.selected != null) {
                                  state.select(state.selected);
                                }
                              } else {
                                state.initialize();
                              }
                            },
                      icon: const Icon(Icons.refresh),
                    ),
                    if (!compact)
                      IconButton(
                        tooltip: 'Sair',
                        onPressed: state.writing ? null : widget.onLogout,
                        icon: const Icon(Icons.logout),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: DesktopMenuFrame(
                  currentPath: '/clientes',
                  access: state.access,
                  enabled: !state.writing,
                  onPath: path,
                  child: state.initializing
                      ? _skeleton()
                      : !state.ready
                      ? _unavailable()
                      : LayoutBuilder(
                          builder: (c, box) {
                            final split = box.maxWidth >= 720;
                            if (!split && state.selected != null) {
                              return _detail();
                            }
                            return Row(
                              children: [
                                Expanded(
                                  flex: split ? 5 : 1,
                                  child: _list(split),
                                ),
                                if (split) ...[
                                  const VerticalDivider(width: 1),
                                  Expanded(flex: 6, child: _detail()),
                                ],
                              ],
                            );
                          },
                        ),
                ),
              ),
              if (compact && state.selected == null && state.ready)
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _nav('Assistente', Icons.auto_awesome, '/assistente'),
                      _nav('Leads', Icons.people_outline, '/leads'),
                      _nav('Clientes', Icons.contacts_outlined, '/clientes'),
                      _nav(
                        'Mensagens',
                        Icons.chat_bubble_outline,
                        '/mensagens',
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
  Widget _nav(String label, IconData icon, String p) => Expanded(
    child: InkWell(
      onTap: p == '/clientes' ? null : () => path(p),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: p == '/clientes' ? _accent : muted),
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                color: p == '/clientes' ? _accent : muted,
                fontWeight: p == '/clientes'
                    ? FontWeight.w700
                    : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  Widget _unavailable() => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.contacts_outlined, size: 48, color: muted),
          const SizedBox(height: 10),
          Text(
            state.error ?? 'Selecione uma organização ativa.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: state.expired ? widget.onLogout : chooseBrand,
            child: Text(
              state.expired ? 'Entrar novamente' : 'Escolher organização',
            ),
          ),
          TextButton(
            onPressed: () => state.initialize(),
            child: const Text('Tentar novamente'),
          ),
        ],
      ),
    ),
  );
  Widget _skeleton() => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      for (var i = 0; i < 6; i++)
        Container(
          height: i == 0 ? 92 : 72,
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: const Color(0xffe8ece9),
            borderRadius: BorderRadius.circular(16),
          ),
        ),
    ],
  );
  Widget _list(bool split) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'RELACIONAMENTO',
              style: TextStyle(
                color: _accent,
                fontWeight: FontWeight.w800,
                fontSize: 11,
                letterSpacing: 1.6,
              ),
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Clientes',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.5,
                    ),
                  ),
                ),
                FilledButton.icon(
                  onPressed: state.writing ? null : () => edit(),
                  icon: const Icon(Icons.add, size: 19),
                  label: const Text('Novo'),
                ),
              ],
            ),
            const SizedBox(height: 5),
            const Text(
              'Sua carteira, do primeiro contato à fidelização.',
              style: TextStyle(color: muted, fontSize: 12),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                _metric(
                  'Carteira',
                  str(state.counts['total'], '–'),
                  Icons.people_outline,
                ),
                const SizedBox(width: 8),
                _metric(
                  'Convertidos',
                  str(state.counts['converted'], '–'),
                  Icons.check_circle_outline,
                ),
                const SizedBox(width: 8),
                _metric(
                  'Em contato',
                  str(state.counts['active'], '–'),
                  Icons.chat_bubble_outline,
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: search,
                    decoration: const InputDecoration(
                      hintText: 'Buscar clientes',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                    ),
                    onChanged: (v) {
                      debounce?.cancel();
                      debounce = Timer(const Duration(milliseconds: 350), () {
                        state.search = v;
                        state.load();
                      });
                    },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Filtros',
                  onPressed: state.writing ? null : filters,
                  icon: const Icon(Icons.tune),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${state.filtered} registros',
                    style: const TextStyle(fontSize: 12, color: muted),
                  ),
                ),
                TextButton.icon(
                  onPressed: state.writing ? null : types,
                  icon: const Icon(Icons.sell_outlined, size: 16),
                  label: const Text('Tipos de clientes'),
                ),
              ],
            ),
            if ([
              state.status,
              state.type,
              state.city,
              state.tag,
            ].any((x) => x.isNotEmpty))
              Wrap(
                spacing: 6,
                runSpacing: 3,
                children: [
                  for (final v in [
                    clientStatuses[state.status] ?? state.status,
                    state.type,
                    state.city,
                    state.tag,
                  ].where((x) => x.isNotEmpty))
                    Chip(label: Text(v, style: const TextStyle(fontSize: 11))),
                  TextButton(
                    onPressed: () {
                      state.status = '';
                      state.type = '';
                      state.city = '';
                      state.tag = '';
                      state.load();
                    },
                    child: const Text('Limpar'),
                  ),
                ],
              ),
          ],
        ),
      ),
      const Divider(height: 1),
      Expanded(
        child: state.loading && state.items.isEmpty
            ? _skeleton()
            : state.error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(state.error!, textAlign: TextAlign.center),
                      TextButton(
                        onPressed: () => state.load(),
                        child: const Text('Tentar novamente'),
                      ),
                    ],
                  ),
                ),
              )
            : state.items.isEmpty
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.person_search, size: 45, color: muted),
                    const SizedBox(height: 10),
                    const Text('Nenhum cliente encontrado'),
                    TextButton(
                      onPressed: () => edit(),
                      child: const Text('Cadastrar cliente'),
                    ),
                  ],
                ),
              )
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 18),
                itemCount: state.items.length + (state.more ? 1 : 0),
                itemBuilder: (context, i) {
                  if (i == state.items.length) {
                    return TextButton(
                      onPressed: state.loading
                          ? null
                          : () => state.load(append: true),
                      child: Text(
                        state.loading ? 'Carregando…' : 'Carregar mais',
                      ),
                    );
                  }
                  final c = state.items[i], active = state.selected?.id == c.id;
                  return Card(
                    elevation: 0,
                    color: active ? _mint : Colors.white,
                    margin: const EdgeInsets.only(bottom: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(
                        color: active ? const Color(0xff8ccaac) : line,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: state.writing ? null : () => state.select(c),
                      child: Padding(
                        padding: const EdgeInsets.all(13),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 23,
                              backgroundColor: active
                                  ? Colors.white
                                  : const Color(0xffeef1f0),
                              child: Text(
                                _initials(c.name),
                                style: const TextStyle(
                                  color: _accent,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    c.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    [
                                      c.type,
                                      c.city,
                                    ].where((x) => x.isNotEmpty).join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: muted,
                                    ),
                                  ),
                                  if (c.phone.isNotEmpty)
                                    Text(
                                      c.phone,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: muted,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            _status(c),
                            const Icon(
                              Icons.chevron_right,
                              size: 18,
                              color: muted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    ],
  );
  Widget _metric(String label, String value, IconData icon) => Expanded(
    child: Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: line),
      ),
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: _accent),
          const SizedBox(height: 5),
          Text(
            value,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, color: muted),
          ),
        ],
      ),
    ),
  );
  Widget _status(ClientRecord c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: _statusColor(c.status).withValues(alpha: .09),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      c.statusLabel,
      maxLines: 1,
      style: TextStyle(
        color: _statusColor(c.status),
        fontSize: 10,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
  Widget _detail() {
    final c = state.selected;
    if (c == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 70,
              height: 70,
              decoration: BoxDecoration(
                color: _mint,
                borderRadius: BorderRadius.circular(24),
              ),
              child: const Icon(Icons.person_outline, color: _accent, size: 34),
            ),
            const SizedBox(height: 14),
            const Text(
              'Seu relacionamento, em foco',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(
              'Selecione um cliente para abrir a ficha.',
              style: TextStyle(color: muted),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () => edit(),
              icon: const Icon(Icons.add),
              label: const Text('Novo cliente'),
            ),
          ],
        ),
      );
    }
    if (state.detailLoading) return _skeleton();
    if (state.detailError != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(state.detailError!),
            TextButton(
              onPressed: () => state.select(c),
              child: const Text('Atualizar ficha'),
            ),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(22),
      children: [
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 31,
                    backgroundColor: _mint,
                    child: Text(
                      _initials(c.name),
                      style: const TextStyle(
                        color: _accent,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const Spacer(),
                  _status(c),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Editar cliente',
                    onPressed: state.writing ? null : () => edit(c),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                ],
              ),
              const SizedBox(height: 15),
              Text(
                c.name,
                style: const TextStyle(
                  fontSize: 27,
                  letterSpacing: -.8,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                c.type.isEmpty ? 'Sem tipo definido' : c.type,
                style: const TextStyle(
                  color: _accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 6,
                runSpacing: 5,
                children: [
                  for (final t in c.tags)
                    Chip(label: Text(t, style: const TextStyle(fontSize: 11))),
                ],
              ),
              _pair(
                _info(Icons.phone_outlined, 'Telefone', c.phone),
                _info(Icons.mail_outline, 'E-mail', c.email),
              ),
              _info(
                Icons.location_on_outlined,
                'Endereço',
                [
                  str(c.raw['address']),
                  c.city,
                  str(c.raw['zip_code']),
                ].where((x) => x.isNotEmpty).join(' · '),
              ),
              const Divider(),
              _pair(
                _info(
                  Icons.calendar_today_outlined,
                  'Cadastro',
                  _date(c.raw['created_at']),
                ),
                _info(Icons.source_outlined, 'Origem', switch (str(
                  c.raw['source'],
                )) {
                  'manual' => 'Cadastro manual',
                  'website' => 'Loja / site',
                  'whatsapp' => 'WhatsApp',
                  'import' => 'Importação',
                  'google_places' => 'Prospecção',
                  _ => str(c.raw['source'], 'Não informada'),
                }),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: state.writing ? null : () => edit(c),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Editar cadastro'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Atendimento WhatsApp',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
              ),
              const SizedBox(height: 4),
              const Text(
                'Conversas existentes deste número nesta organização.',
                style: TextStyle(fontSize: 12, color: muted),
              ),
              const SizedBox(height: 12),
              if (!state.whatsapp)
                const Text(
                  'Módulo WhatsApp indisponível.',
                  style: TextStyle(color: muted),
                )
              else if (state.conversationLoading)
                const LinearProgressIndicator()
              else if (state.conversationError != null)
                Text(
                  state.conversationError!,
                  style: const TextStyle(color: muted),
                )
              else if (state.conversations.isEmpty)
                const Text(
                  'Nenhuma conversa com número verificado nesta organização. O cadastro não inicia mensagens.',
                  style: TextStyle(color: muted),
                )
              else
                for (final t in state.conversations)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(
                      backgroundColor: _mint,
                      child: Icon(Icons.chat_bubble_outline, color: _accent),
                    ),
                    title: Text(
                      str(t['instance_name'], 'WhatsApp'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      '${str(t['contact_phone'])} · ${_date(t['last_message_at'])}',
                    ),
                    trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                    onTap: () => openConversation(t),
                  ),
              if (state.whatsapp)
                TextButton.icon(
                  onPressed: () => path('/mensagens'),
                  icon: const Icon(Icons.forum_outlined, size: 16),
                  label: const Text('Central de atendimento'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Notas internas',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
              ),
              const SizedBox(height: 10),
              Text(
                str(c.raw['notes'], 'Nenhuma nota cadastrada.'),
                style: const TextStyle(color: muted),
              ),
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: state.writing ? null : () => edit(c),
                icon: const Icon(Icons.edit_note),
                label: const Text('Editar notas'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextButton.icon(
          onPressed: state.writing ? null : () => archive(c),
          icon: const Icon(Icons.archive_outlined, color: muted),
          label: const Text('Arquivar cliente', style: TextStyle(color: muted)),
        ),
      ],
    );
  }

  Widget _card(Widget child) => Container(
    padding: const EdgeInsets.all(19),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: line),
    ),
    child: child,
  );
  Widget _pair(Widget first, Widget second) => LayoutBuilder(
    builder: (context, box) => box.maxWidth >= 560
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: first),
              const SizedBox(width: 20),
              Expanded(child: second),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [first, second],
          ),
  );
  Widget _info(IconData icon, String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: muted),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(color: muted, fontSize: 11)),
              SelectableText(
                value.isEmpty ? 'Não informado' : value,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

Widget _select(
  String label,
  String value,
  Map<String, String> values,
  ValueChanged<String> onChange,
) => DropdownButtonFormField<String>(
  initialValue: values.containsKey(value) ? value : '',
  isExpanded: true,
  decoration: InputDecoration(labelText: label),
  items: [
    for (final x in values.entries)
      DropdownMenuItem(
        value: x.key,
        child: Text(x.value, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
  ],
  onChanged: (v) => onChange(v ?? ''),
);

class _ClientDialog extends StatefulWidget {
  const _ClientDialog({
    required this.client,
    required this.types,
    required this.brand,
    required this.save,
  });
  final ClientRecord? client;
  final List<JsonMap> types;
  final String brand;
  final Future<void> Function(JsonMap) save;
  @override
  State<_ClientDialog> createState() => _ClientDialogState();
}

class _ClientDialogState extends State<_ClientDialog> {
  final form = GlobalKey<FormState>();
  final keys = {
    'name': 'Nome completo / empresa',
    'phone': 'Telefone com DDI (se conhecido)',
    'email': 'E-mail',
    'address': 'Endereço',
    'city': 'Cidade',
    'state': 'Estado',
    'zip_code': 'CEP',
    'tags': 'Etiquetas (separadas por vírgula)',
    'notes': 'Notas internas',
  };
  late final Map<String, TextEditingController> fields;
  late String status, type;
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    fields = {
      for (final k in keys.keys)
        k: TextEditingController(
          text: k == 'tags'
              ? widget.client?.tags.join(', ') ?? ''
              : str(widget.client?.raw[k]),
        ),
    };
    status = widget.client?.status ?? 'new';
    type = widget.client?.type ?? '';
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> submit() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.save({
        for (final k in keys.keys.where((x) => x != 'tags'))
          k: fields[k]!.text.trim(),
        'tags': fields['tags']!.text
            .split(',')
            .map((x) => x.trim())
            .where((x) => x.isNotEmpty)
            .toSet()
            .toList(),
        'status': status,
        'client_type': type,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiFailure
              ? e.message
              : 'Não foi possível confirmar o cadastro.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget field(String k) => TextFormField(
    controller: fields[k],
    enabled: !busy,
    decoration: InputDecoration(labelText: keys[k]),
    maxLines: k == 'notes' ? 3 : 1,
    keyboardType: k == 'phone'
        ? TextInputType.phone
        : k == 'email'
        ? TextInputType.emailAddress
        : TextInputType.text,
    validator: (v) =>
        k == 'name' && (v ?? '').trim().isEmpty ? 'Informe o nome.' : null,
  );
  Widget formPair(BuildContext context, Widget first, Widget second) =>
      MediaQuery.sizeOf(context).width >= 670
      ? Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: first),
            const SizedBox(width: 10),
            Expanded(child: second),
          ],
        )
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [first, const SizedBox(height: 10), second],
        );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      title: Text(widget.client == null ? 'Novo cliente' : 'Editar cliente'),
      content: SizedBox(
        width: 530,
        child: Form(
          key: form,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.brand,
                  style: const TextStyle(
                    color: _accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                field('name'),
                const SizedBox(height: 10),
                formPair(context, field('phone'), field('email')),
                const SizedBox(height: 10),
                formPair(
                  context,
                  _select(
                    'Tipo de cliente',
                    type,
                    {
                      '': 'Sem tipo',
                      for (final t in widget.types)
                        str(t['name']): str(t['name']),
                      if (type.isNotEmpty) type: type,
                    },
                    (v) {
                      if (!busy) setState(() => type = v);
                    },
                  ),
                  _select(
                    'Status',
                    status,
                    {
                      ...clientStatuses,
                      if (!clientStatuses.containsKey(status)) status: status,
                    },
                    (v) {
                      if (!busy) setState(() => status = v);
                    },
                  ),
                ),
                const SizedBox(height: 10),
                field('address'),
                const SizedBox(height: 10),
                formPair(context, field('city'), field('state')),
                const SizedBox(height: 10),
                formPair(context, field('zip_code'), field('tags')),
                const SizedBox(height: 10),
                field('notes'),
                const SizedBox(height: 10),
                const Text(
                  'Salvar não envia mensagens, e-mails nem aciona automações.',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      error!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: busy ? null : submit,
          child: Text(busy ? 'Salvando…' : 'Salvar cliente'),
        ),
      ],
    ),
  );
}

class _TypeDialog extends StatefulWidget {
  const _TypeDialog({required this.existing, required this.save});
  final JsonMap? existing;
  final Future<void> Function(JsonMap) save;
  @override
  State<_TypeDialog> createState() => _TypeDialogState();
}

class _TypeDialogState extends State<_TypeDialog> {
  late final TextEditingController name, description;
  late String color;
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    name = TextEditingController(text: str(widget.existing?['name']));
    description = TextEditingController(
      text: str(widget.existing?['description']),
    );
    color = str(widget.existing?['color'], '#146b49');
  }

  @override
  void dispose() {
    name.dispose();
    description.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (name.text.trim().isEmpty) {
      setState(() => error = 'Informe o nome.');
      return;
    }
    setState(() => busy = true);
    try {
      await widget.save({
        'name': name.text.trim(),
        'description': description.text.trim(),
        'color': color,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiFailure
              ? e.message
              : 'Não foi possível confirmar.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      title: Text(widget.existing == null ? 'Novo tipo' : 'Editar tipo'),
      content: SizedBox(
        width: 390,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: name,
              enabled: !busy && widget.existing == null,
              decoration: const InputDecoration(labelText: 'Nome do tipo'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: description,
              enabled: !busy,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Descrição'),
            ),
            const SizedBox(height: 12),
            const Text(
              'Cor de identificação',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final v in [
                  '#146b49',
                  '#2d66a4',
                  '#8659b7',
                  '#b07b23',
                  '#a65364',
                  '#5c6065',
                  if (![
                    '#146b49',
                    '#2d66a4',
                    '#8659b7',
                    '#b07b23',
                    '#a65364',
                    '#5c6065',
                  ].contains(color))
                    color,
                ])
                  InkWell(
                    onTap: busy ? null : () => setState(() => color = v),
                    borderRadius: BorderRadius.circular(30),
                    child: CircleAvatar(
                      backgroundColor: _typeColor(v),
                      child: v == color
                          ? const Icon(Icons.check, color: Colors.white)
                          : null,
                    ),
                  ),
              ],
            ),
            if (widget.existing != null)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'O nome permanece estável para preservar vínculos com a loja e pedidos.',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ),
            if (error != null)
              Text(error!, style: const TextStyle(color: Colors.red)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: busy ? null : submit,
          child: Text(busy ? 'Salvando…' : 'Salvar tipo'),
        ),
      ],
    ),
  );
}
