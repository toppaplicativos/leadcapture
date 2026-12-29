import 'dart:async';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../landing.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'controller.dart';

const _bg = Color(0xfff4f7f5),
    _green = Color(0xff174b39),
    _pale = Color(0xffe4f2e9);
const labels = {
  'physical': 'Produto físico',
  'physical_product': 'Produto físico',
  'digital_product': 'Digital',
  'service': 'Serviço',
  'vehicle': 'Veículo',
  'real_estate': 'Imóvel',
  'subscription': 'Assinatura',
  'consortium': 'Consórcio',
  'food': 'Alimentação',
  'custom_quote': 'Orçamento',
  'appointment': 'Agendamento',
  'course': 'Curso',
  'event': 'Evento',
  'bundle': 'Kit / combo',
};
String statusLabel(dynamic x) => switch (str(x)) {
  'active' => 'Ativo',
  'draft' => 'Rascunho',
  _ => 'Inativo',
};
String money(dynamic x) {
  final n = int.tryParse(str(x));
  if (n == null || n.abs() > 9007199254740991) return '—';
  final whole = (n.abs() ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => '.',
  );
  return '${n < 0 ? '-' : ''}R\$ $whole,${(n.abs() % 100).toString().padLeft(2, '0')}';
}

int? cents(String x) {
  final s = x.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(s)) return null;
  final p = s.split('.');
  return int.parse(p[0]) * 100 +
      (p.length == 2 ? int.parse(p[1].padRight(2, '0')) : 0);
}

String displayCents(dynamic x) {
  final n = int.tryParse(str(x));
  return n == null ? '' : '${n ~/ 100},${(n % 100).toString().padLeft(2, '0')}';
}

class CatalogPage extends StatefulWidget {
  const CatalogPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.backend,
    required this.onLogout,
    this.marker = const CatalogMarker(),
  });
  final Session session;
  final WorkspaceBackend workspace;
  final CatalogBackend backend;
  final Future<void> Function() onLogout;
  final CatalogMarker marker;
  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<CatalogPage> {
  late final CatalogController state;
  final search = TextEditingController();
  Timer? debounce;
  @override
  void initState() {
    super.initState();
    state = CatalogController(
      widget.session,
      widget.workspace,
      widget.backend,
      widget.marker,
    );
    state.initialize();
  }

  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    state.dispose();
    super.dispose();
  }

  void path(String route) => openDesktopDestination(
    context,
    path: route,
    currentPath: '/produtos',
    session: widget.session,
    access: state.access,
    enabled: state.ready && !state.busy,
  );
  Future<void> organization() async {
    if (state.busy) return;
    final b = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Organização')),
            for (final b in state.brands)
              ListTile(
                title: Text(b.name),
                leading: const Icon(Icons.business_outlined),
                trailing: b.id == state.brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                enabled: b.available,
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

  Future<void> legacy() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Gestão especializada'),
        content: const Text(
          'Ativação, imagens, estoque, variantes e configurações avançadas continuam no web. Confira a organização antes de alterar o catálogo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Abrir web'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await openExisting(context, '/produtos');
  }

  Future<void> edit([JsonMap? existing]) async {
    if (!state.canWrite) return;
    final b = state.brand?.id,
        rev = state.detail?['revision']?.toString(),
        id = existing?['id']?.toString();
    final draft = await showDialog<JsonMap>(
      context: context,
      barrierDismissible: false,
      builder: (c) => DraftEditor(
        product: existing,
        categories: objects(state.snapshot?['categories']),
      ),
    );
    if (mounted && draft != null && b == state.brand?.id) {
      await state.save(draft, id: id, revision: id == null ? null : rev);
    }
  }

  Future<void> retire() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Encerrar tentativa?'),
        content: const Text(
          'Se o servidor já salvou, o recibo será recuperado. Se não, a tentativa será bloqueada sem criar outro produto.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Encerrar'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await state.recover(retire: true);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: state,
    builder: (c, _) {
      final compact = MediaQuery.sizeOf(c).width < 720;
      return Scaffold(
        backgroundColor: _bg,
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
                    Expanded(
                      flex: compact ? 4 : 2,
                      child: Wordmark(size: compact ? 27 : 30),
                    ),
                    if (!compact) const Spacer(),
                    if (!compact) const DesktopMenuSwitch(),
                    Expanded(
                      flex: compact ? 3 : 1,
                      child: TextButton.icon(
                        onPressed: state.busy ? null : organization,
                        icon: const Icon(Icons.business_outlined, size: 17),
                        label: Text(
                          state.brand?.name ?? 'Organização',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Atualizar catálogo',
                      onPressed: state.busy || state.loading
                          ? null
                          : () => state.ready
                                ? state.refresh()
                                : state.initialize(),
                      icon: const Icon(Icons.refresh),
                    ),
                    if (!compact)
                      IconButton(
                        tooltip: 'Sair',
                        onPressed: state.busy ? null : widget.onLogout,
                        icon: const Icon(Icons.logout),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: DesktopMenuFrame(
                  currentPath: '/produtos',
                  access: state.access,
                  enabled: state.ready && !state.busy,
                  onPath: path,
                  child: state.initializing
                      ? _skeleton()
                      : !state.ready
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.inventory_2_outlined,
                                  size: 48,
                                  color: muted,
                                ),
                                Text(
                                  state.error ??
                                      'Catálogo indisponível nesta organização.',
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 16),
                                FilledButton(
                                  onPressed: state.expired
                                      ? widget.onLogout
                                      : organization,
                                  child: Text(
                                    state.expired
                                        ? 'Entrar novamente'
                                        : 'Escolher organização',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : LayoutBuilder(
                          builder: (c, bounds) => _body(bounds.maxWidth),
                        ),
                ),
              ),
              if (compact &&
                  state.ready &&
                  state.selected == null &&
                  MediaQuery.viewInsetsOf(c).bottom == 0)
                Container(
                  color: Colors.white,
                  child: Row(
                    children: [
                      _nav('Assistente', Icons.auto_awesome, '/assistente'),
                      _nav('Produtos', Icons.inventory_2_outlined, '/produtos'),
                      _nav('PDV', Icons.add_shopping_cart, '/tirar-pedido'),
                      _nav('Pedidos', Icons.receipt_long_outlined, '/pedidos'),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
  Widget _nav(String l, IconData i, String p) => Expanded(
    child: InkWell(
      onTap: () => path(p),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(i, color: p == '/produtos' ? emerald : muted),
            Text(
              l,
              style: TextStyle(
                fontSize: 10,
                color: p == '/produtos' ? emerald : muted,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  Widget _skeleton() => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      for (int i = 0; i < 7; i++)
        Container(
          height: i == 0 ? 80 : 66,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
        ),
    ],
  );
  Widget _body(double width) {
    final split = width >= 680;
    if (!split && state.selected != null) return _detail();
    return Padding(
      padding: EdgeInsets.all(split ? 24 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'CATÁLOGO  /  GESTÃO',
                      style: TextStyle(
                        color: emerald,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.4,
                      ),
                    ),
                    Text(
                      'Produtos',
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1.2,
                      ),
                    ),
                  ],
                ),
              ),
              if (state.snapshot?['mutation_enabled'] == true)
                FilledButton.icon(
                  onPressed: state.canWrite ? () => edit() : null,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(split ? 'Novo rascunho' : 'Novo'),
                ),
              if (state.snapshot?['mutation_enabled'] != true)
                OutlinedButton(
                  onPressed: legacy,
                  child: const Text('Gestão web'),
                ),
            ],
          ),
          if (split)
            const Text(
              'Organize ofertas, preços e disponibilidade sem perder o contexto da loja.',
              style: TextStyle(color: muted),
            ),
          const SizedBox(height: 14),
          if (state.pending != null || state.notice != null) _notice(),
          if (state.snapshot != null) _metrics(),
          const SizedBox(height: 12),
          TextField(
            controller: search,
            maxLength: 100,
            decoration: InputDecoration(
              counterText: '',
              prefixIcon: const Icon(Icons.search),
              hintText: split
                  ? 'Buscar produtos, categoria ou código'
                  : 'Buscar produtos',
              suffixIcon: search.text.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () {
                        debounce?.cancel();
                        search.clear();
                        state.filter(query: '');
                      },
                      icon: const Icon(Icons.close),
                    ),
            ),
            onChanged: (v) {
              debounce?.cancel();
              debounce = Timer(
                const Duration(milliseconds: 350),
                () => state.filter(query: v),
              );
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final (key, label) in [
                        ('', 'Todos'),
                        ('active', 'Ativos'),
                        ('draft', 'Rascunhos'),
                        ('inactive', 'Inativos'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 7),
                          child: ChoiceChip(
                            label: Text(label),
                            selected: state.status == key,
                            selectedColor: _pale,
                            onSelected: (_) => state.filter(state: key),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Filtrar tipo e categoria',
                onPressed: state.snapshot == null ? null : _filters,
                icon: Badge(
                  isLabelVisible:
                      state.type.isNotEmpty || state.category.isNotEmpty,
                  child: const Icon(Icons.tune),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: split
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: width > 1050 ? 7 : 6,
                        child: _list(width > 1050 ? 2 : 1),
                      ),
                      const SizedBox(width: 16),
                      Expanded(flex: 5, child: _detail()),
                    ],
                  )
                : _list(1),
          ),
        ],
      ),
    );
  }

  Widget _notice() => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: _pale,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(state.notice ?? 'Há um rascunho aguardando confirmação.'),
        if (state.pending != null)
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: state.busy ? null : () => state.recover(),
                child: const Text('Verificar'),
              ),
              TextButton(
                onPressed: state.busy ? null : retire,
                child: const Text('Encerrar tentativa'),
              ),
            ],
          ),
      ],
    ),
  );
  Widget _metrics() => Row(
    children: [
      for (final (k, l, i) in [
        ('catalog_count', 'Ofertas', Icons.inventory_2_outlined),
        ('active_count', 'Ativas', Icons.check_circle_outline),
        ('draft_count', 'Rascunhos', Icons.edit_note),
        ('attention_count', 'Estoque baixo', Icons.warning_amber_rounded),
      ])
        Expanded(
          child: Container(
            margin: EdgeInsets.only(right: k == 'attention_count' ? 0 : 7),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(i, size: 17, color: _green),
                Text(
                  str(state.snapshot?[k], '—'),
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  l,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10, color: muted),
                ),
              ],
            ),
          ),
        ),
    ],
  );
  Future<void> _filters() async {
    String t = state.type, g = state.category;
    final r = await showModalBottomSheet<(String, String)>(
      context: context,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Filtrar catálogo',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 15),
                DropdownButtonFormField<String>(
                  initialValue: t,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Tipo'),
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('Todos os tipos'),
                    ),
                    for (final e in labels.entries.where(
                      (e) => e.key != 'physical',
                    ))
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => set(() => t = v ?? ''),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: g,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Categoria'),
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('Todas as categorias'),
                    ),
                    for (final e in objects(state.snapshot?['categories']))
                      DropdownMenuItem(
                        value: str(e['id']),
                        child: Text(
                          str(e['name']),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => set(() => g = v ?? ''),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(c, (t, g)),
                    child: const Text('Aplicar filtros'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && r != null) await state.filter(offer: r.$1, group: r.$2);
  }

  Widget _list(int columns) {
    if (state.loading && state.snapshot == null) return _skeleton();
    if (state.error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(state.error!, textAlign: TextAlign.center),
            TextButton(
              onPressed: state.load,
              child: const Text('Tentar novamente'),
            ),
          ],
        ),
      );
    }
    final rows = objects(state.snapshot?['products']),
        total = int.tryParse(str(state.snapshot?['total'])) ?? 0;
    if (rows.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.inventory_2_outlined, size: 48, color: muted),
            const SizedBox(height: 12),
            const Text('Nenhuma oferta encontrada'),
            TextButton(
              onPressed: () {
                search.clear();
                state.filter(query: '', state: '', offer: '', group: '');
              },
              child: const Text('Limpar filtros'),
            ),
          ],
        ),
      );
    }
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '$total ofertas',
                style: const TextStyle(
                  color: muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (state.loading)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: columns == 1
              ? ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (c, i) => _card(rows[i]),
                )
              : GridView.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisExtent: 132,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                  ),
                  itemCount: rows.length,
                  itemBuilder: (c, i) => _card(rows[i]),
                ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: 'Página anterior',
              onPressed: state.page > 1
                  ? () => state.filter(next: state.page - 1)
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Text('Página ${state.page} de ${(total / 24).ceil()}'),
            IconButton(
              tooltip: 'Próxima página',
              onPressed: state.page * 24 < total
                  ? () => state.filter(next: state.page + 1)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ],
    );
  }

  Widget _card(JsonMap p) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(16),
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: state.busy ? null : () => state.select(str(p['id'])),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: state.selected == p['id'] ? emerald : line),
        ),
        child: Row(
          children: [
            _productIcon(p, 54),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    str(p['name']),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                      height: 1.2,
                    ),
                  ),
                  Text(
                    str(
                      p['category_name'],
                      labels[str(p['type'])] ?? 'Outra oferta',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: muted, fontSize: 11),
                  ),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        money(p['promo_cents'] ?? p['price_cents']),
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: _green,
                        ),
                      ),
                      if (p['promo_cents'] != null)
                        Text(
                          money(p['price_cents']),
                          style: const TextStyle(
                            fontSize: 10,
                            decoration: TextDecoration.lineThrough,
                            color: muted,
                          ),
                        ),
                      _badge(statusLabel(p['status']), p['status'] == 'active'),
                    ],
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: muted, size: 18),
          ],
        ),
      ),
    ),
  );
  Widget _productIcon(JsonMap p, double size) {
    final t = str(p['type']);
    final icon = switch (t) {
      'service' || 'appointment' => Icons.calendar_today_outlined,
      'digital_product' || 'course' => Icons.auto_stories_outlined,
      'bundle' => Icons.widgets_outlined,
      'food' => Icons.restaurant_outlined,
      _ => Icons.inventory_2_outlined,
    };
    final url = str(p['image_url']);
    final uri = Uri.tryParse(url), origin = Uri.parse(apiOrigin);
    // Only display images from the app's reviewed upload paths; never attach auth headers.
    final resolved = uri != null && url.isNotEmpty
        ? origin.resolveUri(uri)
        : null;
    final allowed =
        resolved != null &&
        (resolved.scheme == 'http' || resolved.scheme == 'https') &&
        resolved.host.isNotEmpty &&
        resolved.origin == origin.origin &&
        resolved.userInfo.isEmpty &&
        !resolved.hasQuery &&
        !resolved.hasFragment &&
        resolved.path.startsWith('/uploads/product-images/') &&
        !resolved.pathSegments.contains('..');
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: size,
        height: size,
        color: _pale,
        child: allowed
            ? Image.network(
                resolved.toString(),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Icon(icon, color: _green),
              )
            : Icon(icon, color: _green, size: size * .48),
      ),
    );
  }

  Widget _badge(String text, bool active) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: active ? _pale : const Color(0xfff1eee8),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 10,
        color: active ? _green : const Color(0xff775324),
        fontWeight: FontWeight.w600,
      ),
    ),
  );
  Widget _detail() {
    if (state.selected == null) {
      return Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
        ),
        child: const Center(
          child: Padding(
            padding: EdgeInsets.all(25),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.inventory_2_outlined, size: 48, color: muted),
                SizedBox(height: 12),
                Text(
                  'Selecione uma oferta',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                ),
                Text(
                  'Ficha, preço, estoque e configurações em um só lugar.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (state.detailLoading) return _skeleton();
    final d = state.detail,
        p = object(d?['product']),
        advanced = object(d?['advanced']),
        variants = objects(d?['variants']),
        tables = objects(d?['price_tables']);
    return Container(
      color: Colors.white,
      child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Voltar ao catálogo',
                onPressed: state.busy ? null : state.closeDetail,
                icon: const Icon(Icons.arrow_back),
              ),
              const Expanded(
                child: Text(
                  'Ficha da oferta',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              if (d != null)
                _badge(statusLabel(p['status']), p['status'] == 'active'),
            ],
          ),
          if (state.detailError != null) Text(state.detailError!),
          if (d != null) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _productIcon(p, 76),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        str(p['name']),
                        style: const TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.bold,
                          height: 1.15,
                        ),
                      ),
                      Text(
                        labels[str(p['type'])] ?? str(p['type']),
                        style: const TextStyle(color: muted),
                      ),
                      Text(
                        str(p['category_name'], 'Sem categoria'),
                        style: const TextStyle(color: muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (state.notice != null || state.pending != null) _notice(),
            _section('Preço e disponibilidade', [
              _kv('Preço base', money(p['price_cents'])),
              _kv('Promoção', money(p['promo_cents'])),
              _kv('Unidade', str(p['unit'], '—')),
              _kv(
                'Quantidade no catálogo',
                p['stock_quantity'] == null
                    ? 'Sem controle nesta ficha'
                    : str(p['stock_quantity']),
              ),
              _kv(
                'Limite de alerta',
                p['stock_quantity'] == null
                    ? '—'
                    : str(p['stock_threshold_low']),
              ),
              if (p['availability_mode'] == 'preorder')
                _kv('Disponibilidade', 'Pré-venda'),
              const Text(
                'Quantidade registrada no catálogo; reservas e conciliação são tratadas no estoque.',
                style: TextStyle(fontSize: 11, color: muted),
              ),
            ]),
            _section('Descrição', [
              Text(str(p['description'], 'Nenhuma descrição cadastrada.')),
            ]),
            if (advanced['gallery'] is List &&
                (advanced['gallery'] as List).isNotEmpty)
              _section('Galeria', [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final url in (advanced['gallery'] as List).take(12))
                      _productIcon({...p, 'image_url': url}, 72),
                  ],
                ),
                const Text(
                  'Imagens de origem externa ficam disponíveis no gestor web.',
                  style: TextStyle(color: muted, fontSize: 11),
                ),
              ]),
            _section('Estoque e loja', [
              _kv('Conciliação', switch (str(d['inventory_state'])) {
                'consistent' => 'Projeção consistente',
                'review' => 'Requer conferência',
                'untracked' => 'Sem controle',
                _ => 'Não verificada',
              }),
              if (d['inventory'] != null) ...[
                _kv(
                  'Registrado',
                  str(object(d['inventory'])['stock_current'], '—'),
                ),
                _kv(
                  'Reservado',
                  str(object(d['inventory'])['stock_reserved'], '—'),
                ),
                _kv(
                  'Disponível',
                  str(object(d['inventory'])['stock_available'], '—'),
                ),
              ],
              const Divider(),
              if (d['store_state'] != 'available')
                const Text(
                  'Vínculos de loja indisponíveis.',
                  style: TextStyle(color: muted, fontSize: 12),
                )
              else if (objects(d['store_links']).isEmpty)
                const Text(
                  'Nenhum vínculo explícito de loja encontrado.',
                  style: TextStyle(color: muted, fontSize: 12),
                )
              else
                for (final l in objects(d['store_links']))
                  _kv(
                    str(l['store_name']),
                    l['listing_active'] == true || l['listing_active'] == 1
                        ? 'Anúncio ativo'
                        : 'Anúncio inativo',
                  ),
              const Text(
                'Estado cadastrado, não uma verificação pública da loja.',
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ]),
            _section('Variações e preços', [
              _kv('Variações cadastradas', str(p['variant_count'], '0')),
              for (final v in variants)
                _kv(
                  str(v['name'], str(v['sku'], 'Variação')),
                  money(v['price_cents']),
                ),
              if (tables.isNotEmpty) const Divider(),
              for (final t in tables)
                _kv(
                  str(t['name']),
                  money(t['promo_cents'] ?? t['price_cents']),
                ),
              if (variants.isEmpty && tables.isEmpty)
                const Text(
                  'Sem variações ou tabelas de preço.',
                  style: TextStyle(color: muted),
                ),
            ]),
            _section('Configurações da oferta', [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (k, l) in [
                    ('configurator', 'Configurador'),
                    ('service', 'Serviço'),
                    ('bundle', 'Combo'),
                    ('volume_pricing', 'Preço por volume'),
                    ('seo', 'SEO'),
                  ])
                    if (advanced[k] == true) _badge(l, true),
                  _badge(
                    '${(advanced['gallery'] is List ? (advanced['gallery'] as List).length : 0)} imagens de galeria',
                    false,
                  ),
                ],
              ),
              const Text(
                'Edição de recursos avançados permanece no gestor web.',
                style: TextStyle(color: muted, fontSize: 12),
              ),
            ]),
            if (d['editable'] == true)
              FilledButton.icon(
                onPressed:
                    state.canWrite &&
                        (p['category_id'] == null ||
                            objects(
                              state.snapshot?['categories'],
                            ).any((x) => x['id'] == p['category_id']))
                    ? () => edit(p)
                    : null,
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Editar rascunho'),
              )
            else
              OutlinedButton(
                onPressed: legacy,
                child: const Text('Gerenciar oferta no web'),
              ),
            const SizedBox(height: 9),
            if (p['active'] == true)
              OutlinedButton.icon(
                onPressed: () => path('/tirar-pedido'),
                icon: const Icon(Icons.add_shopping_cart),
                label: const Text('Abrir PDV'),
              ),
          ],
        ],
      ),
    );
  }

  Widget _section(String title, List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(15),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
        const SizedBox(height: 8),
        ...children,
      ],
    ),
  );
  Widget _kv(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(k, style: const TextStyle(color: muted, fontSize: 12)),
        ),
        Expanded(
          child: Text(
            v,
            textAlign: TextAlign.right,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
          ),
        ),
      ],
    ),
  );
}

class DraftEditor extends StatefulWidget {
  const DraftEditor({super.key, this.product, required this.categories});
  final JsonMap? product;
  final List<JsonMap> categories;
  @override
  State<DraftEditor> createState() => _DraftEditorState();
}

class _DraftEditorState extends State<DraftEditor> {
  late final TextEditingController name, desc, price, promo, unit;
  String? category, error;
  final form = GlobalKey<FormState>();
  @override
  void initState() {
    super.initState();
    final p = widget.product ?? {};
    name = TextEditingController(text: str(p['name']));
    desc = TextEditingController(text: str(p['description']));
    price = TextEditingController(text: displayCents(p['price_cents']));
    promo = TextEditingController(text: displayCents(p['promo_cents']));
    unit = TextEditingController(text: str(p['unit'], 'unidade'));
    category = widget.categories.any((x) => x['id'] == p['category_id'])
        ? str(p['category_id'])
        : null;
  }

  @override
  void dispose() {
    for (final c in [name, desc, price, promo, unit]) {
      c.dispose();
    }
    super.dispose();
  }

  void save() {
    final p = cents(price.text),
        pp = promo.text.trim().isEmpty ? null : cents(promo.text);
    if (!form.currentState!.validate() ||
        p == null ||
        promo.text.trim().isNotEmpty && (pp == null || pp <= 0 || pp >= p)) {
      setState(
        () => error = 'Confira nome, preço e promoção inferior ao preço base.',
      );
      return;
    }
    Navigator.pop(context, {
      'name': name.text.trim(),
      'description': desc.text.trim(),
      'category_id': category,
      'price_cents': p,
      'promo_cents': pp,
      'unit': unit.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(16),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.product == null
                          ? 'Novo rascunho'
                          : 'Editar rascunho',
                      style: const TextStyle(
                        fontSize: 23,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Fechar',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const Text(
                'Produto físico · não será publicado',
                style: TextStyle(color: muted),
              ),
              const SizedBox(height: 18),
              TextFormField(
                controller: name,
                maxLength: 180,
                decoration: const InputDecoration(
                  labelText: 'Nome do produto',
                  counterText: '',
                ),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'Informe o nome' : null,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: category,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Categoria'),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('Sem categoria'),
                  ),
                  for (final e in widget.categories)
                    DropdownMenuItem(
                      value: str(e['id']),
                      child: Text(
                        str(e['name']),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => category = v),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: price,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Preço (R\$)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: promo,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Promoção (R\$)',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: unit,
                maxLength: 40,
                decoration: const InputDecoration(
                  labelText: 'Unidade',
                  counterText: '',
                ),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'Informe a unidade' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: desc,
                maxLength: 5000,
                minLines: 3,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Descrição',
                  alignLabelWithHint: true,
                  counterText: '',
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    error!,
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: save,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Salvar sem publicar'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
