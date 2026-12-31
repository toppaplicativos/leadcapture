import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'settings_editor.dart';

const _paper = Color(0xfff5f7f5),
    _forest = Color(0xff174b39),
    _pale = Color(0xffe5f1e9),
    _ink = Color(0xff1a2822),
    _muted = Color(0xff68776f),
    _line = Color(0xffe0e7e2),
    _amber = Color(0xfffff0da),
    _warning = Color(0xff895a1d);
const _tabsIcons = {
  'overview': Icons.dashboard_outlined,
  'dispatch': Icons.route_outlined,
  'settings': Icons.tune_rounded,
  'couriers': Icons.people_alt_outlined,
  'fleet': Icons.local_shipping_outlined,
  'deliveries': Icons.delivery_dining_outlined,
  'map': Icons.map_outlined,
  'finance': Icons.account_balance_wallet_outlined,
};
const _statusLabels = {
  'order_received': 'Pedido recebido',
  'payment_pending': 'Pagamento pendente',
  'payment_approved': 'Pagamento marcado',
  'preparing': 'Em separação',
  'ready_for_dispatch': 'Pronto para despacho',
  'awaiting_courier': 'Aguardando entregador',
  'offered_to_courier': 'Oferta enviada',
  'accepted_by_courier': 'Aceito',
  'courier_to_pickup': 'Rumo à coleta',
  'courier_at_pickup': 'Na coleta',
  'picked_up': 'Coletado',
  'en_route': 'Em rota',
  'near_destination': 'Próximo do destino',
  'at_destination': 'No destino',
  'delivered': 'Entregue',
  'delivery_failed': 'Falha de entrega',
  'redelivery_needed': 'Reentrega',
  'returning_to_store': 'Retornando',
  'cancelled': 'Cancelado',
  'under_review': 'Em revisão',
  'approved': 'Aprovado',
  'pending': 'Pendente',
  'rejected': 'Recusado',
  'suspended': 'Suspenso',
  'inactive': 'Inativo',
  'available': 'Disponível',
  'busy': 'Em corrida',
  'offline': 'Offline',
  'planning': 'Planejando',
  'active': 'Ativa',
  'in_progress': 'Em andamento',
  'scheduled': 'Agendado',
  'manual': 'Manual',
  'auto': 'Automático',
  'sequential': 'Sequencial',
  'simultaneous': 'Simultâneo',
  'direct': 'Direto',
  'fixed': 'Fixo',
  'per_km': 'Por km',
  'distance_bands': 'Faixas de distância',
  'zones': 'Zonas',
  'own': 'Entrega própria',
  'pickup': 'Retirada',
  'third_party': 'Terceiros',
  'pin': 'PIN',
  'photo': 'Foto',
  'pin_and_photo': 'PIN e foto',
  'warn': 'Alertar',
  'block': 'Bloquear',
  'off': 'Desligado',
  'incomplete': 'Incompleto',
  'awaiting_documents': 'Aguardando documentos',
};
String status(dynamic x) =>
    _statusLabels[str(x)] ?? (str(x).isEmpty ? 'Não informado' : str(x));
String _n(dynamic x) => x == null ? '—' : str(x);
String _money(dynamic x) {
  final v = double.tryParse(str(x));
  return v == null || !v.isFinite
      ? '—'
      : 'R\$ ${v.toStringAsFixed(2).replaceAll('.', ',')}';
}

String _short(dynamic x) {
  final s = str(x);
  return s.isEmpty
      ? 'Sem referência'
      : '#${s.length > 14 ? '${s.substring(0, 6).toUpperCase()}…${s.substring(s.length - 4).toUpperCase()}' : s.toUpperCase()}';
}

String _date(dynamic x) {
  final d = DateTime.tryParse(str(x))?.toLocal();
  return d == null
      ? '—'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String _yes(dynamic v) => v == true
    ? 'Sim'
    : v == false
    ? 'Não'
    : 'Não informado';
bool _good(String v) =>
    ['approved', 'available', 'delivered', 'active'].contains(v);
bool _alert(String v) => [
  'pending',
  'suspended',
  'delivery_failed',
  'cancelled',
  'under_review',
  'redelivery_needed',
].contains(v);

class OrgOperationsPagesPage extends StatefulWidget {
  const OrgOperationsPagesPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.toolPath,
    required this.onLogout,
    this.backend,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final String toolPath;
  final Future<void> Function() onLogout;
  final OrgOperationsBackend? backend;
  @override
  State<OrgOperationsPagesPage> createState() => _OrgOperationsPagesPageState();
}

class _OrgOperationsPagesPageState extends State<OrgOperationsPagesPage> {
  late final OrgOperationsBackend api =
      widget.backend ?? HttpOrgOperationsBackend();
  BrandChoice? brand;
  List<BrandChoice> brands = [];
  WorkspaceAccess? access;
  JsonMap? data, quote;
  String? error, actionError;
  String tab = 'overview', search = '', filter = 'all';
  int page = 1, days = 14, epoch = 0;
  bool loading = true, busy = false, quoting = false;
  AccessChange? pending;
  String? chosenDelivery, chosenCourier;
  final distance = TextEditingController(), total = TextEditingController();
  final searchControl = TextEditingController();
  final scroll = ScrollController();
  String get area => widget.toolPath == '/administrativo'
      ? 'administrative'
      : widget.toolPath == '/estoque/acessos'
      ? 'stock'
      : 'mob';
  String get canonical => area == 'mob' ? '/entregas' : widget.toolPath;
  String get label => area == 'administrative'
      ? 'Acessos administrativos'
      : area == 'stock'
      ? 'Gestores de estoque'
      : 'Entregas • Mob';
  bool get editable => data?['mutation_enabled'] == true && !busy;
  @override
  void initState() {
    super.initState();
    initialize();
  }

  @override
  void dispose() {
    epoch++;
    scroll.dispose();
    distance.dispose();
    total.dispose();
    searchControl.dispose();
    super.dispose();
  }

  void _resetSearch() {
    searchControl.clear();
    search = '';
    filter = 'all';
  }

  Future<void> initialize([BrandChoice? selected]) async {
    final n = ++epoch;
    setState(() {
      loading = true;
      brand = null;
      access = null;
      data = null;
      quote = null;
      error = null;
      pending = null;
      actionError = null;
      page = 1;
      chosenDelivery = null;
      chosenCourier = null;
    });
    try {
      final set = await widget.workspace.brands(widget.session);
      if (!mounted || n != epoch) return;
      setState(() => brands = set.items);
      final requested = selected?.id ?? set.activeId;
      final approved = set.items
          .where((b) => b.id == requested && b.available)
          .firstOrNull;
      // Never silently fall back to another tenant or select the first brand.
      if (approved == null) {
        throw const ApiFailure('Selecione uma organização ativa.');
      }
      final a = await widget.workspace.access(widget.session, approved.id);
      if (!mounted || n != epoch) return;
      if (!a.brandActive ||
          a.maintenance ||
          (area == 'stock' && !a.allows('catalog'))) {
        throw const ApiFailure('Organização ou módulo indisponível.');
      }
      // Brand is sent in every request; no global active-brand mutation.
      setState(() {
        brands = set.items;
        brand = approved;
        access = a;
      });
      await load();
    } catch (e) {
      if (mounted && n == epoch) {
        setState(() {
          loading = false;
          error = e.toString();
        });
      }
    }
  }

  Future<void> load() async {
    final b = brand;
    if (b == null) return;
    final n = ++epoch, wanted = tab;
    setState(() {
      loading = true;
      error = null;
      data = null;
      quote = null;
      chosenDelivery = null;
      chosenCourier = null;
    });
    try {
      final result = await api.read(
        widget.session,
        b.id,
        area,
        tab: wanted,
        page: page,
        days: days,
      );
      if (!mounted || n != epoch || brand?.id != b.id || tab != wanted) return;
      if (result['brand_id'] != b.id ||
          (area == 'mob' ? result['tab'] != wanted : result['area'] != area)) {
        throw const ApiFailure(
          'A organização ou seção da resposta não confere.',
        );
      }
      setState(() => data = result);
    } catch (e) {
      if (mounted && n == epoch) setState(() => error = e.toString());
    } finally {
      if (mounted && n == epoch) setState(() => loading = false);
    }
  }

  void openTab(String v) {
    if (tab == v || busy || !mobTabs.containsKey(v)) return;
    setState(() {
      tab = v;
      page = 1;
      _resetSearch();
    });
    if (scroll.hasClients) scroll.jumpTo(0);
    load();
  }

  Future<void> organize() async {
    if (busy || pending != null) return;
    final selected = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Selecionar organização')),
            for (final b in brands)
              ListTile(
                title: Text(b.name),
                leading: const Icon(Icons.business_outlined),
                enabled: b.available,
                trailing: b.id == brand?.id
                    ? const Icon(Icons.check, color: _forest)
                    : null,
                onTap: b.available ? () => Navigator.pop(c, b) : null,
              ),
          ],
        ),
      ),
    );
    if (mounted && selected != null && selected.id != brand?.id) {
      setState(() => busy = true);
      try {
        await widget.workspace.activateBrand(widget.session, selected.id);
        if (!mounted) return;
        _resetSearch();
        await initialize(selected);
      } catch (e) {
        if (mounted) setState(() => actionError = e.toString());
      } finally {
        if (mounted) setState(() => busy = false);
      }
    }
  }

  void path(String p) {
    if (busy || pending != null) return;
    openDesktopDestination(
      context,
      path: p,
      currentPath: canonical,
      session: widget.session,
      access: access,
      enabled: brand != null,
    );
  }

  Future<void> change(JsonMap row) async {
    if (!editable || row['manageable'] != true || pending != null) return;
    final block = row['blocked'] != true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(block ? 'Bloquear acesso?' : 'Restaurar acesso?'),
        content: Text(
          '${str(row['name'])} • ${brand?.name}\n\n${area == 'stock' ? 'A alteração afeta novos logins neste app de estoque; não garante encerramento de sessões já abertas.' : 'A alteração é restrita ao perfil desta organização. Não altera a conta global.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(block ? 'Bloquear' : 'Restaurar'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    pending = AccessChange(
      str(row['id']),
      str(row['revision']),
      block,
      operationId(),
    );
    await commit();
  }

  Future<void> commit() async {
    final b = brand, p = pending;
    if (b == null || p == null || busy) return;
    setState(() {
      busy = true;
      actionError = null;
    });
    try {
      final result = await api.changeAccess(widget.session, b.id, area, p);
      if (!mounted || brand?.id != b.id || pending?.operation != p.operation) {
        return;
      }
      if (result['id'] != p.id || result['blocked'] != p.blocked) {
        throw const ApiFailure('Recibo inválido.');
      }
      pending = null;
      await load();
    } catch (e) {
      if (mounted) {
        setState(() {
          actionError = e.toString();
          if (e is ApiFailure && [400, 403, 404, 409].contains(e.status)) {
            pending = null;
          }
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> reviewPending() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Conferir sem reenviar?'),
        content: const Text(
          'O servidor pode ter aplicado a operação. Esta ação encerra a tentativa nesta sessão e apenas atualiza a consulta, sem reenviar o bloqueio/restauro.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Conferir'),
          ),
        ],
      ),
    );
    if (!mounted || yes != true) return;
    setState(() {
      pending = null;
      actionError = null;
    });
    await load();
  }

  Future<void> simulate() async {
    final b = brand,
        d = double.tryParse(distance.text.replaceAll(',', '.')),
        t = double.tryParse(total.text.replaceAll(',', '.'));
    if (b == null ||
        d == null ||
        t == null ||
        !d.isFinite ||
        !t.isFinite ||
        d < 0 ||
        d > 1000 ||
        t < 0 ||
        t > 1e7) {
      setState(() => actionError = 'Informe distância e valor válidos.');
      return;
    }
    final n = epoch;
    setState(() {
      quoting = true;
      actionError = null;
      quote = null;
    });
    try {
      final result = await api.quote(widget.session, b.id, d, t);
      if (mounted && n == epoch && brand?.id == b.id) {
        setState(() => quote = result);
      }
    } catch (e) {
      if (mounted && n == epoch) setState(() => actionError = e.toString());
    } finally {
      if (mounted) setState(() => quoting = false);
    }
  }

  Widget panel(
    Widget child, {
    EdgeInsetsGeometry padding = const EdgeInsets.all(16),
  }) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _line),
    ),
    child: child,
  );
  Widget heading(String title, String subtitle, {Widget? action}) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: _ink,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: const TextStyle(color: _muted, fontSize: 12, height: 1.35),
            ),
          ],
        ),
      ),
      if (action != null) ...[const SizedBox(width: 8), action],
    ],
  );
  Widget pill(String value, {Color bg = _pale, Color fg = _forest}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(100),
        ),
        child: Text(
          value,
          style: TextStyle(
            color: fg,
            fontWeight: FontWeight.w700,
            fontSize: 11,
          ),
        ),
      );
  Widget statePill(dynamic raw) {
    final k = str(raw);
    return pill(
      status(raw),
      bg: _alert(k)
          ? _amber
          : _good(k)
          ? _pale
          : const Color(0xffeef0ee),
      fg: _alert(k)
          ? _warning
          : _good(k)
          ? _forest
          : _muted,
    );
  }

  Widget banner(IconData icon, String title, String text) => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: _pale,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: _forest),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: _forest,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                text,
                style: const TextStyle(
                  color: _forest,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget hero(bool compact) {
    final desc = area == 'administrative'
        ? 'Controle perfis e acessos do Administrativo, por organização.'
        : area == 'stock'
        ? 'Acesse o estoque nativo e acompanhe os gestores do app conectado.'
        : 'Acompanhe a operação logística, planeje sem disparar e confira a frota.';
    return Container(
      padding: EdgeInsets.all(compact ? 18 : 24),
      decoration: BoxDecoration(
        color: _forest,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                area == 'mob'
                    ? Icons.local_shipping_outlined
                    : Icons.shield_outlined,
                color: const Color(0xffbedfca),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  area == 'mob' ? 'LEADCAPTURE MOB' : 'ORGANIZAÇÃO / ACESSOS',
                  style: const TextStyle(
                    color: Color(0xffbedfca),
                    letterSpacing: 1.2,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              pill(
                'Escopo privado',
                bg: const Color(0xff32614e),
                fg: const Color(0xffeaf5ec),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            label,
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 26 : 32,
              fontWeight: FontWeight.w900,
              letterSpacing: -.7,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            desc,
            style: const TextStyle(
              color: Color(0xffd9e9df),
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget metrics(List<(String, String, IconData)> vals) => LayoutBuilder(
    builder: (c, box) {
      final small = box.maxWidth < 540;
      final columns = box.maxWidth >= 860
          ? vals.length.clamp(1, 4)
          : box.maxWidth >= 540 || vals.length == 3 && box.maxWidth >= 330
          ? 3
          : 2;
      final width = (box.maxWidth - (columns - 1) * 10) / columns;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final v in vals)
            SizedBox(
              width: width,
              child: panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(v.$3, color: _forest, size: small ? 16 : 20),
                    SizedBox(height: small ? 4 : 8),
                    Text(
                      v.$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: small ? 19 : 23,
                        fontWeight: FontWeight.w900,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      v.$1,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: _muted,
                      ),
                    ),
                  ],
                ),
                padding: EdgeInsets.all(small ? 10 : 16),
              ),
            ),
        ],
      );
    },
  );
  Widget empty(String msg) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Center(
      child: Column(
        children: [
          const Icon(Icons.inbox_outlined, color: _muted, size: 32),
          const SizedBox(height: 8),
          Text(
            msg,
            textAlign: TextAlign.center,
            style: const TextStyle(color: _muted),
          ),
        ],
      ),
    ),
  );
  Widget skeleton() => Column(
    children: [
      for (int i = 0; i < 4; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Container(
            height: i == 0 ? 95 : 65,
            decoration: BoxDecoration(
              color: const Color(0xffe5ebe7),
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
    ],
  );
  Widget fieldSearch(List<String> filters) => Column(
    children: [
      TextField(
        controller: searchControl,
        onChanged: (v) => setState(() => search = v),
        decoration: InputDecoration(
          hintText: 'Buscar nesta página',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: search.isEmpty
              ? null
              : IconButton(
                  onPressed: () {
                    searchControl.clear();
                    setState(() => search = '');
                  },
                  icon: const Icon(Icons.close),
                ),
          filled: true,
          fillColor: _paper,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
        ),
      ),
      if (filters.isNotEmpty) ...[
        const SizedBox(height: 10),
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemBuilder: (c, i) {
              final f = filters[i];
              return ChoiceChip(
                label: Text(
                  f == 'all'
                      ? 'Todos'
                      : f == 'blocked'
                      ? 'Bloqueados'
                      : f == 'unblocked'
                      ? 'Ativos'
                      : status(f),
                ),
                selected: filter == f,
                onSelected: (_) => setState(() => filter = f),
              );
            },
            separatorBuilder: (c, i) => const SizedBox(width: 7),
            itemCount: filters.length,
          ),
        ),
      ],
    ],
  );
  bool matches(JsonMap row, List<String> keys) =>
      search.isEmpty ||
      keys.any(
        (k) => str(row[k]).toLowerCase().contains(search.trim().toLowerCase()),
      );
  Widget pager() => data?['more'] != true && page == 1
      ? const SizedBox.shrink()
      : Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: 'Anterior',
              onPressed: page > 1 && !loading && !busy && pending == null
                  ? () {
                      setState(() => page--);
                      load();
                    }
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Text('Página $page'),
            IconButton(
              tooltip: 'Próxima',
              onPressed:
                  data?['more'] == true && !loading && !busy && pending == null
                  ? () {
                      setState(() => page++);
                      load();
                    }
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        );
  Widget roleCard(JsonMap r) => panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.badge_outlined, color: _forest),
        const SizedBox(height: 8),
        Text(
          str(r['name'], 'Perfil'),
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 5),
        Text(
          str(r['description'], 'Perfil ativo na organização.'),
          style: const TextStyle(color: _muted, fontSize: 12, height: 1.3),
        ),
      ],
    ),
  );
  Widget accessPage(bool compact) {
    final s = object(data?['summary']), list = objects(data?['items']);
    final filtered = list
        .where(
          (r) =>
              matches(r, ['name', 'email', 'role_name']) &&
              (filter == 'all' ||
                  (filter == 'blocked' && r['blocked'] == true) ||
                  (filter == 'unblocked' && r['blocked'] != true)),
        )
        .toList();
    final roles = objects(data?['roles']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        metrics([
          ('Acessos', _n(s['total']), Icons.people_outline),
          ('Bloqueados', _n(s['blocked']), Icons.lock_outline),
          (
            'Perfis',
            area == 'stock' ? 'Estoque' : '${roles.length}',
            Icons.badge_outlined,
          ),
        ]),
        const SizedBox(height: 14),
        if (area == 'stock') ...[
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading(
                  'Aplicativo conectado',
                  'O gestor de estoque continua separado do painel da organização.',
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () => Navigator.pushReplacementNamed(
                        context,
                        '/estoque',
                        arguments: widget.session,
                      ),
                      icon: const Icon(Icons.inventory_2_outlined),
                      label: const Text('Abrir estoque nativo'),
                    ),
                    OutlinedButton.icon(
                      onPressed: data?['brand_slug'] == null
                          ? null
                          : () async {
                              final slug = str(data?['brand_slug']);
                              if (!RegExp(
                                r'^[a-zA-Z0-9_-]{1,100}$',
                              ).hasMatch(slug)) {
                                return;
                              }
                              await Clipboard.setData(
                                ClipboardData(
                                  text:
                                      'https://app.leadcapture.online/app-estoque/${Uri.encodeComponent(slug)}',
                                ),
                              );
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Link de acesso copiado.'),
                                  ),
                                );
                              }
                            },
                      icon: const Icon(Icons.copy_outlined),
                      label: const Text('Copiar link do gestor'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        banner(
          Icons.shield_outlined,
          editable ? 'Gestão por organização' : 'Acesso em modo de leitura',
          area == 'administrative'
              ? (compact
                    ? 'Vínculos por organização. Novas contas e senhas aguardam homologação.'
                    : 'Perfis existentes e bloqueios não alteram contas globais. Criação de conta e troca de senha aguardam homologação de identidade.')
              : (compact
                    ? 'Bloqueia novos logins no estoque. Sessões já abertas não são revogadas.'
                    : 'Bloqueio de novos logins é restrito ao vínculo de estoque. Sessões já abertas exigem revogação adicional. Cadastro, exclusão e senha não são executados por este painel.'),
        ),
        const SizedBox(height: 14),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(
                area == 'stock' ? 'Gestores cadastrados' : 'Pessoas e acessos',
                'Selecione a pessoa para inspecionar o vínculo.',
              ),
              const SizedBox(height: 12),
              fieldSearch(['all', 'unblocked', 'blocked']),
              const SizedBox(height: 10),
              if (filtered.isEmpty)
                empty('Nenhum acesso nesta seleção.')
              else
                for (final r in filtered) ...[
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 2,
                      vertical: 5,
                    ),
                    leading: CircleAvatar(
                      backgroundColor: _pale,
                      foregroundColor: _forest,
                      child: Text(
                        str(r['name'], '?').trim().isEmpty
                            ? '?'
                            : str(
                                r['name'],
                              ).trim().substring(0, 1).toUpperCase(),
                      ),
                    ),
                    title: Text(
                      str(r['name']),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      '${str(r['role_name'])} • ${str(r['email'])}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: pill(
                      r['blocked'] == true ? 'Bloqueado' : 'Ativo',
                      bg: r['blocked'] == true ? _amber : _pale,
                      fg: r['blocked'] == true ? _warning : _forest,
                    ),
                    onTap: () => accessDetail(r),
                  ),
                  const Divider(height: 1),
                ],
              pager(),
            ],
          ),
        ),
        if (area == 'administrative') ...[
          const SizedBox(height: 16),
          heading(
            'Perfis disponíveis',
            'Perfis ativos retornados pelo controle de acesso.',
          ),
          const SizedBox(height: 10),
          if (roles.isEmpty)
            empty('Perfis ainda não configurados.')
          else
            LayoutBuilder(
              builder: (c, b) {
                final width = b.maxWidth < 620
                    ? b.maxWidth
                    : (b.maxWidth - 10) / 2;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final r in roles)
                      SizedBox(width: width, child: roleCard(r)),
                  ],
                );
              },
            ),
        ],
      ],
    );
  }

  void accessDetail(JsonMap r) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              heading(
                str(r['name']),
                str(r['email']),
                action: pill(r['blocked'] == true ? 'Bloqueado' : 'Ativo'),
              ),
              const SizedBox(height: 16),
              kv('Perfil', str(r['role_name'])),
              kv('Atualização', _date(r['updated_at'])),
              kv('Organização', brand?.name ?? '—'),
              const SizedBox(height: 14),
              if (r['manageable'] != true)
                const Text(
                  'Perfil protegido; nenhuma alteração é oferecida.',
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
              if (editable && r['manageable'] == true)
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(c);
                    change(r);
                  },
                  icon: Icon(
                    r['blocked'] == true
                        ? Icons.lock_open_outlined
                        : Icons.lock_outline,
                  ),
                  label: Text(
                    r['blocked'] == true
                        ? 'Restaurar acesso'
                        : 'Bloquear acesso',
                  ),
                )
              else
                const Text(
                  'Alterações não habilitadas para este vínculo.',
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget kv(String name, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            name,
            style: const TextStyle(color: _muted, fontSize: 12),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value.isEmpty ? '—' : value,
            textAlign: TextAlign.end,
            style: const TextStyle(
              color: _ink,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
        ),
      ],
    ),
  );
  Widget mobOverview() {
    final s = object(data?['summary']),
        c = object(data?['courier_summary']),
        cfg = object(data?['settings']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        metrics([
          ('Em andamento', _n(s['active']), Icons.delivery_dining),
          ('Prontas', _n(s['ready']), Icons.inventory_2_outlined),
          ('Sem entregador', _n(s['unassigned']), Icons.person_search_outlined),
          ('Atrasadas', _n(s['late']), Icons.schedule_outlined),
        ]),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, box) {
            final operation = panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  heading(
                    'Operação logística',
                    cfg.isEmpty
                        ? 'Configuração ainda não encontrada.'
                        : str(cfg['operation_name'], 'Operação Mob'),
                    action: pill(
                      cfg['enabled'] == true ? 'Ativa' : 'Desabilitada',
                    ),
                  ),
                  const SizedBox(height: 8),
                  kv('Entregadores disponíveis', _n(c['available'])),
                  kv('Vínculos aprovados', _n(c['approved'])),
                  kv('Corridas entregues', _n(s['delivered'])),
                  kv('Distribuição', status(cfg['distribution_mode'])),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () => openTab('dispatch'),
                        icon: const Icon(Icons.route_outlined),
                        label: const Text('Planejar despacho'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => openTab('settings'),
                        icon: const Icon(Icons.tune),
                        label: const Text('Configuração'),
                      ),
                    ],
                  ),
                ],
              ),
            );
            final recent = deliveryList('Corridas recentes', false);
            return box.maxWidth >= 1000
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 4, child: operation),
                      const SizedBox(width: 14),
                      Expanded(flex: 6, child: recent),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [operation, const SizedBox(height: 12), recent],
                  );
          },
        ),
      ],
    );
  }

  Widget deliveryList(String title, bool searchTools) {
    final all = objects(data?['deliveries']),
        list = all
            .where(
              (r) =>
                  matches(r, [
                    'id',
                    'order_id',
                    'customer_name',
                    'courier_name',
                  ]) &&
                  (filter == 'all' || r['status'] == filter),
            )
            .toList();
    final filters = [
      'all',
      ...all.map((r) => str(r['status'])).where((s) => s.isNotEmpty).toSet(),
    ];
    return panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading(
            title,
            'Acompanhe os registros da organização; não há envio automático.',
          ),
          if (searchTools) ...[
            const SizedBox(height: 10),
            fieldSearch(filters),
          ],
          const SizedBox(height: 10),
          if (list.isEmpty)
            empty('Nenhuma corrida encontrada.')
          else
            for (final r in list) ...[
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 0,
                  vertical: 5,
                ),
                leading: const CircleAvatar(
                  backgroundColor: _pale,
                  child: Icon(Icons.delivery_dining_outlined, color: _forest),
                ),
                title: Text(
                  str(r['customer_name']).isEmpty
                      ? _short(r['order_id'] ?? r['id'])
                      : str(r['customer_name']),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(
                  '${_short(r['order_id'] ?? r['id'])} • ${str(r['courier_name'], 'Sem entregador')}\n${_date(r['created_at'])}${r['is_late'] == true ? ' • SLA atrasado' : ''}',
                  style: const TextStyle(fontSize: 12),
                  maxLines: 3,
                ),
                trailing: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    statePill(r['status']),
                    const SizedBox(height: 4),
                    Text(
                      _money(r['delivery_fee']),
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                onTap: () => deliveryDetail(r),
              ),
              const Divider(height: 1),
            ],
          pager(),
        ],
      ),
    );
  }

  void deliveryDetail(JsonMap r) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            heading(
              'Corrida ${_short(r['id'])}',
              str(r['customer_name'], 'Cliente'),
              action: statePill(r['status']),
            ),
            const SizedBox(height: 10),
            kv('Pedido', _short(r['order_id'])),
            kv('Modalidade', status(r['modality'])),
            kv('Entregador', str(r['courier_name'], 'Não atribuído')),
            kv('Distância', '${_n(r['distance_km'])} km'),
            kv('Taxa', _money(r['delivery_fee'])),
            kv('ETA', '${_n(r['eta_minutes'])} min'),
            kv(
              'SLA',
              r['is_late'] == true
                  ? 'Atrasado'
                  : r['sla_deadline_at'] == null
                  ? 'Sem prazo'
                  : _date(r['sla_deadline_at']),
            ),
            banner(
              Icons.lock_outline,
              'Consulta da corrida',
              'Criação, atribuição, prova, mudança de status e mensagens não são acionadas nesta consulta.',
            ),
          ],
        ),
      ),
    ),
  );
  Widget dispatch() {
    final s = object(data?['summary']),
        deliveries = objects(data?['deliveries']),
        cfg = object(data?['settings']),
        couriers = objects(data?['couriers']);
    final d = deliveries.where((x) => x['id'] == chosenDelivery).firstOrNull,
        c = couriers.where((x) => x['id'] == chosenCourier).firstOrNull;
    final max = int.tryParse(str(cfg['max_concurrent_per_courier'])),
        load = int.tryParse(str(c?['active_load']));
    final candidate =
        c != null &&
        d != null &&
        d['assigned'] != true &&
        d['status'] != 'offered_to_courier' &&
        max != null &&
        load != null &&
        load < max;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        metrics([
          ('Prontas', _n(s['ready']), Icons.inventory_2_outlined),
          ('Sem atribuição', _n(s['unassigned']), Icons.person_search),
          (
            'Candidatos nesta amostra',
            '${couriers.length}',
            Icons.people_alt_outlined,
          ),
        ]),
        const SizedBox(height: 12),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(
                'Prévia de despacho',
                'Simulação local • não cria corrida, não reserva vaga e não envia oferta.',
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: chosenDelivery,
                decoration: const InputDecoration(
                  labelText: 'Corrida em fila',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final r in deliveries)
                    DropdownMenuItem(
                      value: str(r['id']),
                      child: Text(
                        '${_short(r['order_id'] ?? r['id'])}  •  ${status(r['status'])}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => chosenDelivery = v),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: chosenCourier,
                decoration: const InputDecoration(
                  labelText: 'Entregador aprovado e disponível',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final r in couriers)
                    DropdownMenuItem(
                      value: str(r['id']),
                      child: Text(
                        '${str(r['full_name'])} • ${_n(r['active_load'])} corrida(s)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => chosenCourier = v),
              ),
              const SizedBox(height: 12),
              if (d != null && c != null)
                banner(
                  candidate ? Icons.check_circle_outline : Icons.info_outline,
                  candidate ? 'Candidato em análise' : 'Validação incompleta',
                  candidate
                      ? 'Vínculo aprovado e capacidade aparente no momento da leitura. Compatibilidade, rota e reserva ainda não verificadas.'
                      : 'A corrida ou a capacidade do entregador precisa ser conferida antes do despacho.',
                ),
              const SizedBox(height: 6),
              const Text(
                'Desencadeamento de ofertas e atribuição serão habilitados após homologação integrada com Mob.',
                style: TextStyle(color: _muted, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        deliveryList('Fila de despacho', true),
      ],
    );
  }

  Future<void> openSettings(JsonMap cfg) async {
    final b = brand, client = api;
    if (b == null ||
        busy ||
        data?['settings_mutation_enabled'] != true ||
        client is! OrgOperationsSettingsBackend) {
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => MobSettingsEditor(
        current: cfg,
        session: widget.session,
        brand: b.id,
        api: client as OrgOperationsSettingsBackend,
      ),
    );
    if (mounted && saved == true && brand?.id == b.id) await load();
  }

  Widget settingsPage() {
    final cfg = object(data?['settings']), pricing = object(cfg['pricing']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(
                'Configuração da operação',
                'Parâmetros vigentes; habilitação do serviço, despacho, prova e geofence permanecem protegidos.',
                action: pill(cfg['enabled'] == true ? 'Ativa' : 'Desabilitada'),
              ),
              if (cfg.isEmpty)
                empty('Configuração não cadastrada.')
              else ...[
                kv('Operação', str(cfg['operation_name'])),
                kv('Responsável', str(cfg['logistics_manager_name'])),
                kv('Telefone de contato', str(cfg['contact_phone'])),
                kv('Origem', str(cfg['default_origin_address'])),
                kv('Preparo', '${_n(cfg['prep_time_minutes'])} min'),
                kv('Raio', '${_n(cfg['max_radius_km'])} km'),
                kv('Distribuição', status(cfg['distribution_mode'])),
                kv(
                  'Capacidade por entregador',
                  _n(cfg['max_concurrent_per_courier']),
                ),
                kv('Entrega própria', _yes(cfg['own'])),
                kv('Retirada', _yes(cfg['pickup'])),
                kv('Terceiros', _yes(cfg['third_party'])),
                const Divider(),
                kv('Modelo tarifário', status(cfg['pricing_model'])),
                kv('Taxa fixa', _money(pricing['fixed_fee'])),
                kv('Base', _money(pricing['base_fee'])),
                kv('Por km', _money(pricing['per_km'])),
                kv('Km gratuitos', _n(pricing['free_km'])),
                kv('Grátis a partir de', _money(pricing['free_above'])),
                for (final band in objects(pricing['bands']))
                  kv('Até ${_n(band['up_to_km'])} km', _money(band['fee'])),
                const Divider(),
                kv('Prova', status(cfg['proof_mode'])),
                kv('SLA padrão (min)', _n(cfg['default_sla_minutes'])),
                kv('Tentativas PIN', _n(cfg['pin_max_attempts'])),
                kv('Assinatura', _yes(cfg['require_signature'])),
                kv('OTP', _yes(cfg['require_otp'])),
                kv('Fraude geográfica', status(cfg['geo_fraud_mode'])),
                kv('Retenção GPS (dias)', _n(cfg['gps_retention_days'])),
                kv('Check-in de turno', _yes(cfg['require_shift_checkin'])),
                kv('Leitura de volume', _yes(cfg['require_package_scan'])),
                kv('Geofence automático', _yes(cfg['geofence_auto_status'])),
                kv('Geofence coleta (m)', _n(cfg['geofence_pickup_m'])),
                kv('Geofence destino (m)', _n(cfg['geofence_dropoff_m'])),
                kv(
                  'Mostrar localização ao cliente',
                  _yes(cfg['show_courier_location_to_customer']),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed:
                        data?['settings_mutation_enabled'] == true &&
                            api is OrgOperationsSettingsBackend
                        ? () => openSettings(cfg)
                        : null,
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Editar parâmetros logísticos'),
                  ),
                ),
                if (data?['settings_mutation_enabled'] != true)
                  const Text(
                    'Edição aguardando habilitação de homologação.',
                    style: TextStyle(color: _muted, fontSize: 12),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(
                'Simulador de tarifa',
                'Calcula sem gravar pedido, rota ou pagamento.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: distance,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Distância (km)',
                  prefixIcon: Icon(Icons.route),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: total,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Valor dos produtos (R\$)',
                  prefixIcon: Icon(Icons.attach_money),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: quoting ? null : simulate,
                  icon: const Icon(Icons.calculate_outlined),
                  label: Text(quoting ? 'Calculando…' : 'Simular tarifa'),
                ),
              ),
              if (quote != null) ...[
                const SizedBox(height: 12),
                banner(
                  quote?['available'] == true
                      ? Icons.check_circle_outline
                      : Icons.info_outline,
                  quote?['available'] == true
                      ? 'Estimativa: ${_money(quote?['delivery_fee'])}'
                      : 'Entrega indisponível',
                  quote?['available'] == true
                      ? 'Tempo estimado: ${_n(quote?['eta_minutes'])} min. Não é proposta de cobrança.'
                      : str(quote?['reason'], 'Sem tarifa confirmada.'),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget couriersPage() {
    final list = objects(data?['couriers'])
        .where(
          (r) =>
              matches(r, ['full_name', 'vehicle_type']) &&
              (filter == 'all' || r['status'] == filter),
        )
        .toList();
    return panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading(
            'Entregadores vinculados',
            'Vínculo nesta organização, cadastro e disponibilidade.',
          ),
          const SizedBox(height: 12),
          fieldSearch([
            'all',
            'approved',
            'pending',
            'suspended',
            'inactive',
            'rejected',
          ]),
          const SizedBox(height: 10),
          if (list.isEmpty)
            empty('Nenhum entregador nesta seleção.')
          else
            for (final r in list) ...[
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 0,
                  vertical: 5,
                ),
                leading: const CircleAvatar(
                  backgroundColor: _pale,
                  child: Icon(Icons.person_outline, color: _forest),
                ),
                title: Text(
                  str(r['full_name']),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(
                  '${status(r['cadastro_status'])} • ${status(r['ops_status'])}\n${str(r['vehicle_type'], 'Veículo não informado')} • ${_n(r['active_load'])} em andamento',
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: statePill(r['status']),
                onTap: () => showModalBottomSheet<void>(
                  context: context,
                  showDragHandle: true,
                  builder: (c) => SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          heading(
                            str(r['full_name']),
                            'Cadastro nesta operação',
                          ),
                          kv('Vínculo', status(r['status'])),
                          kv('Cadastro', status(r['cadastro_status'])),
                          kv('Disponibilidade', status(r['ops_status'])),
                          kv('Avaliação', _n(r['rating_avg'])),
                          kv('Corridas ativas', _n(r['active_load'])),
                          banner(
                            Icons.lock_outline,
                            'Sem notificação',
                            'Aprovação, rejeição, documentação e convites ainda exigem homologação de identidade e notificações.',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
            ],
          pager(),
        ],
      ),
    );
  }

  Widget fleetPage() {
    final summary = object(data?['summary']),
        vehicles = objects(data?['vehicles'])
            .where((r) => matches(r, ['label', 'make', 'model', 'type_name']))
            .toList(),
        m = objects(data?['maintenances']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        metrics([
          ('Veículos', _n(summary['total']), Icons.local_shipping_outlined),
          ('Disponíveis', _n(summary['available']), Icons.check_circle_outline),
          (
            'Indisponíveis',
            _n(summary['non_available']),
            Icons.build_circle_outlined,
          ),
        ]),
        const SizedBox(height: 12),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading('Frota', 'Cadastro e capacidade por veículo.'),
              const SizedBox(height: 10),
              fieldSearch([]),
              if (vehicles.isEmpty)
                empty('Nenhum veículo cadastrado.')
              else
                for (final v in vehicles) ...[
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 0,
                      vertical: 5,
                    ),
                    leading: const CircleAvatar(
                      backgroundColor: _pale,
                      child: Icon(
                        Icons.local_shipping_outlined,
                        color: _forest,
                      ),
                    ),
                    title: Text(
                      str(v['label']).isNotEmpty
                          ? str(v['label'])
                          : '${str(v['make'])} ${str(v['model'])}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      '${str(v['type_name'], 'Tipo não informado')} • ${_n(v['capacity_kg'])} kg • ${_n(v['capacity_m3'])} m³',
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: statePill(v['status']),
                  ),
                  const Divider(height: 1),
                ],
              pager(),
            ],
          ),
        ),
        const SizedBox(height: 12),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(
                'Manutenções previstas',
                'Até 50 agendamentos e manutenções em andamento.',
              ),
              if (m.isEmpty)
                empty('Sem manutenção prevista.')
              else
                for (final r in m) ...[
                  ListTile(
                    title: Text(str(r['vehicle_name'], 'Veículo')),
                    subtitle: Text(
                      '${str(r['kind'])} • ${_date(r['scheduled_at'])}',
                    ),
                    trailing: statePill(r['status']),
                  ),
                  const Divider(height: 1),
                ],
            ],
          ),
        ),
      ],
    );
  }

  Widget mapPage() {
    final points = objects(data?['points']), routes = objects(data?['routes']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(
                'Posições recentes',
                'Diagrama geográfico sem mapas externos. Somente pontos vinculados a entregas desta marca (15 minutos).',
                action: pill('${points.length} pontos'),
              ),
              const SizedBox(height: 12),
              if (points.isEmpty)
                empty('Sem posição recente nesta organização.')
              else ...[
                SizedBox(
                  height: 250,
                  width: double.infinity,
                  child: CustomPaint(painter: _GeoPlot(points)),
                ),
                const SizedBox(height: 12),
                for (int i = 0; i < points.length; i++)
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    leading: CircleAvatar(
                      radius: 13,
                      backgroundColor: _pale,
                      child: Text(
                        '${i + 1}',
                        style: const TextStyle(
                          color: _forest,
                          fontWeight: FontWeight.bold,
                          fontSize: 10,
                        ),
                      ),
                    ),
                    title: Text(str(points[i]['full_name'])),
                    subtitle: Text(
                      'Atualização: ${_date(points[i]['recorded_at'])}',
                    ),
                    trailing: const Icon(
                      Icons.gps_fixed,
                      color: _forest,
                      size: 16,
                    ),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(
                'Rotas em acompanhamento',
                'Rotas registradas em planejamento ou ativas.',
              ),
              if (routes.isEmpty)
                empty('Nenhuma rota ativa.')
              else
                for (final r in routes)
                  ListTile(
                    title: Text('Rota ${_short(r['id'])}'),
                    subtitle: Text(
                      '${_n(r['total_stops'])} parada(s) • ${_n(r['total_distance_km'])} km',
                    ),
                    trailing: statePill(r['status']),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  Widget financePage() {
    final s = object(data?['summary']), daily = objects(data?['daily']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final k in [7, 14, 30, 90])
              ChoiceChip(
                label: Text('$k dias'),
                selected: days == k,
                onSelected: (_) {
                  setState(() => days = k);
                  load();
                },
              ),
          ],
        ),
        const SizedBox(height: 10),
        metrics([
          ('Entregues', _n(s['delivered']), Icons.check_circle_outline),
          (
            'Taxas registradas',
            _money(s['fees_recorded']),
            Icons.receipt_long_outlined,
          ),
          (
            'Repasse registrado',
            _money(s['payouts_recorded']),
            Icons.account_balance_wallet_outlined,
          ),
          ('Repasses sem valor', _n(s['payouts_unknown']), Icons.warning_amber),
        ]),
        const SizedBox(height: 12),
        banner(
          Icons.info_outline,
          'Visão financeira operacional',
          'Taxas e repasses registrados nas corridas entregues; não são comprovantes de cobrança ou de transferência. O saldo ausente não é estimado.',
        ),
        const SizedBox(height: 12),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(
                'Histórico diário',
                'Valores operacionais por data de criação da corrida.',
              ),
              if (daily.isEmpty)
                empty('Nenhum lançamento no período.')
              else
                for (final r in daily) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      str(r['day']),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      '${_n(r['delivered'])} entregues • ${_n(r['cancelled'])} canceladas • ${_n(r['payouts_unknown'])} s/repasse',
                    ),
                    trailing: Text(
                      _money(r['fees_recorded']),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: _forest,
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                ],
            ],
          ),
        ),
      ],
    );
  }

  Widget mobContent() => switch (tab) {
    'overview' => mobOverview(),
    'dispatch' => dispatch(),
    'settings' => settingsPage(),
    'couriers' => couriersPage(),
    'fleet' => fleetPage(),
    'deliveries' => deliveryList('Corridas da organização', true),
    'map' => mapPage(),
    _ => financePage(),
  };
  Widget wideTabs() => SizedBox(
    height: 48,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: mobTabs.length,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (c, i) {
        final key = mobTabs.keys.elementAt(i);
        return ChoiceChip(
          avatar: Icon(
            _tabsIcons[key],
            size: 17,
            color: key == tab ? _forest : _muted,
          ),
          label: Text(mobTabs[key]!),
          selected: key == tab,
          onSelected: (_) => openTab(key),
        );
      },
    ),
  );
  void moreTabs() async {
    final t = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final k in ['settings', 'couriers', 'fleet', 'map', 'finance'])
              ListTile(
                title: Text(mobTabs[k]!),
                leading: Icon(_tabsIcons[k]),
                trailing: tab == k
                    ? const Icon(Icons.check, color: _forest)
                    : null,
                onTap: () => Navigator.pop(c, k),
              ),
          ],
        ),
      ),
    );
    if (mounted && t != null) openTab(t);
  }

  Widget mobileTabs() => NavigationBar(
    height: 64,
    selectedIndex: const ['overview', 'dispatch', 'deliveries'].contains(tab)
        ? const ['overview', 'dispatch', 'deliveries'].indexOf(tab)
        : 3,
    onDestinationSelected: (i) => i == 3
        ? moreTabs()
        : openTab(const ['overview', 'dispatch', 'deliveries'][i]),
    destinations: const [
      NavigationDestination(
        icon: Icon(Icons.dashboard_outlined),
        label: 'Visão',
      ),
      NavigationDestination(
        icon: Icon(Icons.route_outlined),
        label: 'Despacho',
      ),
      NavigationDestination(
        icon: Icon(Icons.delivery_dining_outlined),
        label: 'Corridas',
      ),
      NavigationDestination(icon: Icon(Icons.apps_outlined), label: 'Mais'),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 720;
    return Scaffold(
      backgroundColor: _paper,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              color: Colors.white,
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 10 : 24,
                vertical: 8,
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Voltar ao assistente',
                    onPressed: busy || pending != null
                        ? null
                        : () => Navigator.pushReplacementNamed(
                            context,
                            '/assistente',
                            arguments: widget.session,
                          ),
                    icon: const Icon(Icons.arrow_back),
                  ),
                  Expanded(
                    flex: compact ? 5 : 4,
                    child: compact
                        ? const Text(
                            'LeadCapture',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -.5,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : const Wordmark(size: 29),
                  ),
                  Expanded(
                    flex: compact ? 6 : 3,
                    child: TextButton.icon(
                      onPressed: busy || pending != null ? null : organize,
                      icon: const Icon(Icons.business_outlined, size: 17),
                      label: Text(
                        brand?.name ?? 'Organização',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Atualizar',
                    onPressed: busy || pending != null || loading
                        ? null
                        : () => brand == null ? initialize() : load(),
                    icon: const Icon(Icons.refresh),
                  ),
                  if (!compact)
                    IconButton(
                      tooltip: 'Sair',
                      onPressed: busy ? null : widget.onLogout,
                      icon: const Icon(Icons.logout),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: DesktopMenuFrame(
                currentPath: canonical,
                access: access,
                enabled: brand != null && !busy && pending == null,
                onPath: path,
                child: ListView(
                  controller: scroll,
                  padding: EdgeInsets.all(compact ? 14 : 22),
                  children: [
                    hero(compact),
                    const SizedBox(height: 14),
                    if (area == 'mob' && !compact) ...[
                      wideTabs(),
                      const SizedBox(height: 10),
                    ],
                    if (actionError != null) ...[
                      banner(Icons.info_outline, 'Atenção', actionError!),
                      const SizedBox(height: 10),
                    ],
                    if (pending != null) ...[
                      panel(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'A alteração ainda não foi confirmada. A mesma operação pode recuperar o recibo, sem repetir uma ação já confirmada.',
                              style: TextStyle(color: _muted, fontSize: 12),
                            ),
                            const SizedBox(height: 10),
                            FilledButton(
                              onPressed: busy ? null : commit,
                              child: const Text('Recuperar operação'),
                            ),
                            TextButton(
                              onPressed: busy ? null : reviewPending,
                              child: const Text('Conferir sem reenviar'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (loading)
                      skeleton()
                    else if (error != null)
                      panel(
                        Column(
                          children: [
                            const Icon(
                              Icons.error_outline,
                              size: 34,
                              color: _warning,
                            ),
                            const SizedBox(height: 10),
                            Text(error!, textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            OutlinedButton(
                              onPressed: pending != null
                                  ? null
                                  : () => brand == null ? initialize() : load(),
                              child: const Text('Tentar novamente'),
                            ),
                          ],
                        ),
                      )
                    else if (data != null)
                      area == 'mob' ? mobContent() : accessPage(compact),
                  ],
                ),
              ),
            ),
            if (area == 'mob' && compact) mobileTabs(),
          ],
        ),
      ),
    );
  }
}

class _GeoPlot extends CustomPainter {
  _GeoPlot(this.points);
  final List<JsonMap> points;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = const Color(0xffedf3ee);
    final r = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(16),
    );
    canvas.drawRRect(r, p);
    final grid = Paint()
      ..color = const Color(0xffdbe5dd)
      ..strokeWidth = 1;
    for (int i = 1; i < 8; i++) {
      canvas.drawLine(
        Offset(size.width * i / 8, 8),
        Offset(size.width * i / 8, size.height - 8),
        grid,
      );
      canvas.drawLine(
        Offset(8, size.height * i / 8),
        Offset(size.width - 8, size.height * i / 8),
        grid,
      );
    }
    final locations = <({double lat, double lng, int index})>[];
    for (int i = 0; i < points.length; i++) {
      final lat = double.tryParse(str(points[i]['lat'])),
          lng = double.tryParse(str(points[i]['lng']));
      if (lat != null &&
          lng != null &&
          lat.isFinite &&
          lng.isFinite &&
          lat.abs() <= 90 &&
          lng.abs() <= 180) {
        locations.add((lat: lat, lng: lng, index: i + 1));
      }
    }
    if (locations.isEmpty) return;
    final minLat = locations.map((v) => v.lat).reduce(math.min),
        maxLat = locations.map((v) => v.lat).reduce(math.max),
        minLng = locations.map((v) => v.lng).reduce(math.min),
        maxLng = locations.map((v) => v.lng).reduce(math.max);
    for (final l in locations) {
      final dx = maxLng == minLng ? 0.5 : (l.lng - minLng) / (maxLng - minLng),
          dy = maxLat == minLat ? 0.5 : (maxLat - l.lat) / (maxLat - minLat);
      final pt = Offset(
        22 + dx * (size.width - 44),
        22 + dy * (size.height - 44),
      );
      canvas.drawCircle(pt, 15, Paint()..color = Colors.white);
      canvas.drawCircle(pt, 12, Paint()..color = _forest);
      final label = TextPainter(
        text: TextSpan(
          text: '${l.index}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, pt - Offset(label.width / 2, label.height / 2));
      label.dispose();
    }
    final north = TextPainter(
      text: const TextSpan(
        text: 'N ↑',
        style: TextStyle(
          color: _muted,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    north.paint(canvas, const Offset(8, 8));
    north.dispose();
  }

  @override
  bool shouldRepaint(covariant _GeoPlot oldDelegate) =>
      oldDelegate.points != points;
}
