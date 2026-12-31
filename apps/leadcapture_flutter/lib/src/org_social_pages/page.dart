import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'editor.dart';

const _ink = Color(0xff173d30);
const _green = Color(0xff1d684f);
const _bg = Color(0xfff3f6f2);
const _border = Color(0xffdbe3dd);
const _quiet = Color(0xff627169);
const _blue = Color(0xff37669a);
const _fbTabs = [
  ('Visão', Icons.space_dashboard_outlined),
  ('Criar', Icons.edit_note),
  ('Posts', Icons.view_agenda_outlined),
  ('Calendário', Icons.calendar_month_outlined),
  ('Performance', Icons.bar_chart_outlined),
  ('Automações', Icons.bolt_outlined),
  ('Mensagens', Icons.forum_outlined),
];
const _emailTabs = [
  ('Modelos', Icons.article_outlined),
  ('Rascunhos', Icons.edit_note),
  ('Histórico', Icons.history_outlined),
];

String _date(dynamic raw, {bool wall = false}) {
  final s = socialText(raw);
  if (s.isEmpty) return 'Sem data registrada';
  try {
    final parsed = DateTime.parse(s);
    final t = wall ? parsed : parsed.toUtc().subtract(const Duration(hours: 3));
    String n(int v) => v.toString().padLeft(2, '0');
    return '${n(t.day)}/${n(t.month)}/${t.year} • ${n(t.hour)}:${n(t.minute)}';
  } catch (_) {
    return 'Data não confirmada';
  }
}

String _status(dynamic v) => switch (v) {
  'published' => 'Publicado',
  'draft' => 'Rascunho legado',
  'scheduled' => 'Agendado legado',
  'publishing' => 'Em publicação',
  'failed' => 'Falhou',
  'sent' => 'Enviado',
  'delivered' => 'Entregue',
  'success' => 'Sucesso',
  'pending' => 'Pendente',
  _ => 'Status não confirmado',
};
String _emailName(String s) =>
    const {
      'followup-lead': 'Follow-up de lead',
      'agradecimento-pedido': 'Agradecimento pós-compra',
      'abandono-carrinho': 'Carrinho abandonado',
      'recuperacao-cliente': 'Recuperar cliente inativo',
      'novo-produto': 'Lançamento de produto',
      'aniversario': 'Aniversário',
      'lembrete-agendamento': 'Lembrete de agendamento',
      'status-pedido': 'Status do pedido',
      'pesquisa-satisfacao': 'Pesquisa de satisfação',
      'boas-vindas-cliente': 'Boas-vindas',
    }[s] ??
    s.replaceAll('-', ' ');
String _draftName(String s) => switch (s) {
  'facebook_post' => 'Post privado',
  'facebook_reply' => 'Resposta de teste',
  'facebook_automation' => 'Regra proposta',
  'email_template' => 'Modelo proposto',
  _ => 'Rascunho',
};

class OrgSocialPagesPage extends StatefulWidget {
  const OrgSocialPagesPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.toolPath,
    required this.onLogout,
    this.api,
    this.qa = false,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final String toolPath;
  final VoidCallback onLogout;
  final OrgSocialBackend? api;
  final bool qa;
  @override
  State<OrgSocialPagesPage> createState() => _OrgSocialPagesPageState();
}

class _OrgSocialPagesPageState extends State<OrgSocialPagesPage> {
  late final OrgSocialBackend _api = widget.api ?? HttpOrgSocialBackend();
  List<BrandChoice> _brands = [];
  BrandChoice? _brand;
  WorkspaceAccess? _access;
  SocialSnapshot? _data;
  bool _loading = true, _working = false, _expired = false;
  String? _error;
  int _epoch = 0, _tab = 0;
  String _filter = 'all', _search = '';
  bool get emails => widget.toolPath == '/emails';
  String get area => emails ? 'emails' : 'facebook';
  String get heading => emails ? 'Central de e-mails' : 'Facebook Studio';
  bool get enabled => _data?.privateEnabled == true && !_working;
  @override
  void initState() {
    super.initState();
    _initialize();
  }

  bool _current(int n) => mounted && n == _epoch;
  Future<void> _initialize([BrandChoice? target]) async {
    final n = ++_epoch;
    setState(() {
      _loading = true;
      _error = null;
      _data = null;
      _access = null;
      _brand = null;
      _expired = false;
      _filter = 'all';
      _search = '';
    });
    try {
      final set = await widget.workspace.brands(widget.session);
      if (!mounted || !_current(n)) return;
      final item = set.items
          .where((b) => b.available && b.id == (target?.id ?? set.activeId))
          .firstOrNull;
      setState(() => _brands = set.items);
      if (item == null) {
        throw const ApiFailure('Selecione uma organização ativa.');
      }
      if (target != null) {
        await widget.workspace.activateBrand(widget.session, item.id);
      }
      if (!mounted || !_current(n)) return;
      final access = await widget.workspace.access(widget.session, item.id);
      if (!mounted || !_current(n)) return;
      setState(() {
        _brand = item;
        _access = access;
      });
      if (!access.brandActive ||
          access.maintenance ||
          !emails && access.modules['facebook'] != true) {
        throw const ApiFailure('Ferramenta indisponível nesta organização.');
      }
      final data = await _api.load(widget.session, item.id, area);
      if (!mounted || !_current(n)) return;
      if (data.brand != item.id || data.area != area) {
        throw const ApiFailure('Organização não confirmada.');
      }
      setState(() => _data = data);
    } catch (e) {
      if (_current(n)) {
        setState(() {
          _error = e is ApiFailure
              ? e.message
              : 'Não foi possível carregar esta ferramenta.';
          _expired = e is ApiFailure && e.status == 401;
        });
      }
    } finally {
      if (_current(n)) setState(() => _loading = false);
    }
  }

  Future<void> _chooseBrand() async {
    final picked = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Escolha a organização')),
            for (final b in _brands)
              ListTile(
                enabled: b.available,
                leading: const Icon(Icons.business_outlined),
                title: Text(b.name),
                subtitle: b.available ? null : const Text('Indisponível'),
                trailing: b.id == _brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                onTap: () => Navigator.pop(c, b),
              ),
          ],
        ),
      ),
    );
    if (picked != null && mounted && picked.id != _brand?.id) {
      await _initialize(picked);
    }
  }

  void _nav(String path) => openDesktopDestination(
    context,
    path: path,
    currentPath: widget.toolPath,
    session: widget.session,
    access: _access,
    enabled: !_loading && !_working,
  );
  void _select(int tab) => setState(() {
    _tab = tab;
    _filter = 'all';
    _search = '';
  });
  void _notice(String t) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(
            12,
            0,
            12,
            MediaQuery.sizeOf(context).width < 650 ? 78 : 12,
          ),
          content: Text(t),
        ),
      );
    }
  }

  Future<void> _edit({
    required String kind,
    SocialDraftInfo? info,
    JsonMap? template,
  }) async {
    final b = _brand, n = _epoch;
    if (b == null || _working) return;
    setState(() => _working = true);
    SocialDraft? draft;
    EmailDetail? detail;
    try {
      if (info != null) {
        draft = await _api.draft(widget.session, b.id, area, info.id);
        if (draft.kind != info.kind ||
            draft.id != info.id ||
            draft.revision != info.revision) {
          throw const ApiFailure('Rascunho atualizado. Recarregue a coleção.');
        }
      }
      if (!mounted || !_current(n)) return;
      if (kind == 'email_template') {
        final slug = socialText(draft?.payload['slug'] ?? template?['slug']);
        detail = await _api.template(widget.session, b.id, slug);
      }
      if (!mounted || !_current(n)) return;
      final willSave = _data?.privateEnabled == true;
      final form = SocialDraftEditor(
        kind: kind,
        draft: draft,
        email: detail,
        brandName: b.name,
        enabled: willSave,
        save: (payload) => _api.save(widget.session, b.id, area, payload),
      );
      // The modal itself blocks the underlying page. Do not animate a loading bar while editing.
      setState(() => _working = false);
      final bool? saved;
      if (MediaQuery.sizeOf(context).width < 650) {
        saved = await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: false,
          enableDrag: false,
          isDismissible: false,
          builder: (c) => FractionallySizedBox(heightFactor: .95, child: form),
        );
      } else {
        saved = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (c) => Dialog(
            insetPadding: const EdgeInsets.all(30),
            child: SizedBox(
              width: 800,
              height: MediaQuery.sizeOf(c).height * .9,
              child: form,
            ),
          ),
        );
      }
      if (!mounted || !_current(n)) return;
      if (saved == true) {
        _notice('Rascunho privado confirmado. Nenhum envio ou publicação.');
        await _initialize(b);
        if (mounted) {
          _select(
            emails
                ? 1
                : kind == 'facebook_post'
                ? 2
                : kind == 'facebook_automation'
                ? 5
                : 6,
          );
        }
      }
    } catch (e) {
      if (_current(n)) {
        _notice(
          e is ApiFailure ? e.message : 'Não foi possível abrir o editor.',
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  final Map<String, String> _archiveOps = {};
  Future<void> _archive(SocialDraftInfo d) async {
    if (!enabled || _brand == null) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Arquivar rascunho privado?'),
        content: const Text(
          'O rascunho sairá da coleção. Nenhum post ou modelo ativo será alterado.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Arquivar'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted || !enabled || _brand == null) return;
    final b = _brand!, n = _epoch, key = '${b.id}:${d.id}:${d.revision}';
    final op = _archiveOps.putIfAbsent(key, socialOperationId);
    setState(() => _working = true);
    try {
      await _api.archive(widget.session, b.id, area, {
        'operation_id': op,
        'id': d.id,
        'revision': d.revision,
        'confirm': true,
      });
      _archiveOps.remove(key);
      if (_current(n)) {
        _notice('Rascunho arquivado.');
        await _initialize(b);
      }
    } catch (e) {
      if (_current(n)) {
        _notice(e is ApiFailure ? e.message : 'Arquivamento não confirmado.');
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Widget _header() => Container(
    color: Colors.white,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Voltar ao assistente',
          onPressed: _loading || _working ? null : () => _nav('/assistente'),
          icon: const Icon(Icons.arrow_back, size: 20),
        ),
        Icon(
          emails ? Icons.mail_outline : Icons.public,
          color: _green,
          size: 22,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                heading,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                _brand?.name ?? 'Organização',
                style: const TextStyle(fontSize: 11, color: _quiet),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        if (widget.qa) _badge('QA', _green),
        IconButton(
          tooltip: 'Trocar organização',
          onPressed: _loading || _working || _brands.isEmpty
              ? null
              : _chooseBrand,
          icon: const Icon(Icons.business_outlined),
        ),
        IconButton(
          tooltip: 'Atualizar',
          onPressed: _loading || _working ? null : () => _initialize(_brand),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
  );
  List<(String, IconData)> get _tabs => emails ? _emailTabs : _fbTabs;
  Widget _tabsWide() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Row(
      children: [
        for (var i = 0; i < _tabs.length; i++)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              selected: _tab == i,
              key: ValueKey('social-tab-$i'),
              onSelected: (_) => _select(i),
              avatar: Icon(
                _tabs[i].$2,
                size: 17,
                color: _tab == i ? _green : _quiet,
              ),
              label: Text(_tabs[i].$1),
              selectedColor: const Color(0xffd8ebdf),
              backgroundColor: Colors.white,
              side: const BorderSide(color: _border),
              showCheckmark: false,
            ),
          ),
      ],
    ),
  );
  Widget _tabsMobile() => NavigationBar(
    height: 65,
    selectedIndex: emails
        ? _tab
        : _tab > 3
        ? 4
        : _tab,
    onDestinationSelected: (i) async {
      if (emails || i < 4) {
        _select(i);
        return;
      }
      final more = await showModalBottomSheet<int>(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var k = 4; k < _tabs.length; k++)
                ListTile(
                  leading: Icon(_tabs[k].$2),
                  title: Text(_tabs[k].$1),
                  trailing: _tab == k
                      ? const Icon(Icons.check, color: _green)
                      : null,
                  onTap: () => Navigator.pop(c, k),
                ),
            ],
          ),
        ),
      );
      if (more != null && mounted) _select(more);
    },
    destinations: [
      for (var i = 0; i < (emails ? 3 : 4); i++)
        NavigationDestination(
          key: ValueKey('social-tab-$i'),
          icon: Icon(_tabs[i].$2),
          label: _tabs[i].$1,
        ),
      if (!emails)
        const NavigationDestination(
          icon: Icon(Icons.more_horiz),
          label: 'Mais',
        ),
    ],
  );
  Widget _skeleton() => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      for (final h in [140.0, 84.0, 140.0, 120.0])
        Container(
          height: h,
          margin: const EdgeInsets.only(bottom: 15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
          ),
        ),
    ],
  );
  Widget _failure() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_outlined, size: 50, color: _quiet),
          const SizedBox(height: 16),
          Text(_error ?? 'Dados indisponíveis.', textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _expired ? widget.onLogout : () => _initialize(_brand),
            child: Text(_expired ? 'Entrar novamente' : 'Tentar novamente'),
          ),
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _bg,
    body: SafeArea(
      child: Column(
        children: [
          _header(),
          const Divider(height: 1, color: _border),
          if (_working) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: DesktopMenuFrame(
              currentPath: widget.toolPath,
              access: _access,
              enabled: !_loading && !_working,
              onPath: _nav,
              child: _loading
                  ? _skeleton()
                  : _data == null
                  ? _failure()
                  : LayoutBuilder(
                      builder: (c, box) {
                        final mobile = box.maxWidth < 650;
                        return Column(
                          children: [
                            if (!mobile) _tabsWide(),
                            Expanded(
                              child: ListView(
                                key: ValueKey('social-content-$_tab'),
                                padding: EdgeInsets.all(mobile ? 14 : 22),
                                children: [
                                  Center(
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 1300,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          _hero(),
                                          const SizedBox(height: 16),
                                          ...emails
                                              ? _emailContent(box.maxWidth)
                                              : _facebookContent(box.maxWidth),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (mobile) _tabsMobile(),
                          ],
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    ),
  );
  Widget _hero() {
    final title = emails
        ? switch (_tab) {
            0 => 'Modelos da sua marca',
            1 => 'Coleção de edição',
            _ => 'Histórico de entregas',
          }
        : switch (_tab) {
            0 => 'Sua presença no Facebook',
            1 => 'Planeje conteúdo',
            2 => 'Coleção de publicações',
            3 => 'Calendário editorial',
            4 => 'Performance registrada',
            5 => 'Regras e automações',
            _ => 'Respostas preparadas',
          };
    final subtitle = emails
        ? switch (_tab) {
            0 => 'Modelos ativos, personalizações existentes e edição privada.',
            1 => 'Revise versões antes de encaminhar para homologação.',
            _ => 'Últimos 30 dias • somente contagens por modelo e status.',
          }
        : switch (_tab) {
            0 =>
              'Acompanhe os dados locais da página e organize as próximas peças.',
            1 => 'Escreva a mensagem, prepare o link e proponha uma data.',
            2 => 'Separe rascunhos privados do histórico já registrado.',
            3 => 'Propostas internas não ativam fila nem agendam publicação.',
            4 => 'Dados gravados anteriormente. Sem consulta ao Meta.',
            5 => 'Esboce gatilhos e respostas sem ativar o envio.',
            _ => 'Crie respostas genéricas de teste; caixa real não conectada.',
          };
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: emails
              ? const [_ink, _green]
              : const [Color(0xff173b44), Color(0xff28665c)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  emails ? 'COMUNICAÇÃO • E-MAIL' : 'MARKETING • FACEBOOK',
                  style: const TextStyle(
                    color: Color(0xffc8ded3),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                  ),
                ),
              ),
              const Icon(
                Icons.shield_outlined,
                color: Color(0xffe3f1e8),
                size: 22,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 26,
              fontWeight: FontWeight.w800,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            style: const TextStyle(
              color: Color(0xffdeebe4),
              fontSize: 13,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 14),
          _badge('Sem envio ou publicação', Colors.white, light: true),
        ],
      ),
    );
  }

  Widget _card(
    List<Widget> children, {
    EdgeInsets padding = const EdgeInsets.all(16),
  }) => Container(
    padding: padding,
    margin: const EdgeInsets.only(bottom: 12),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: _border),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );
  Widget _badge(String label, Color color, {bool light = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: light ? Colors.white.withAlpha(30) : color.withAlpha(17),
      borderRadius: BorderRadius.circular(30),
    ),
    child: Text(
      label,
      style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w700),
    ),
  );
  Widget _title(String title, [String? desc]) => Padding(
    padding: const EdgeInsets.only(top: 3, bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w800,
            color: _ink,
          ),
        ),
        if (desc != null)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              desc,
              style: const TextStyle(color: _quiet, fontSize: 12, height: 1.3),
            ),
          ),
      ],
    ),
  );
  Widget _empty(
    String title,
    String message, [
    IconData icon = Icons.inbox_outlined,
  ]) => _card([
    Center(
      child: Column(
        children: [
          const SizedBox(height: 8),
          Icon(icon, color: _quiet, size: 35),
          const SizedBox(height: 9),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: _quiet, fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 9),
        ],
      ),
    ),
  ]);
  Widget _info(String text) => _card([
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline, color: _green, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: _quiet, fontSize: 12, height: 1.4),
          ),
        ),
      ],
    ),
  ]);
  Widget _pilotNotice() => _data!.privateEnabled
      ? _info(
          'Rascunhos são privados, vinculados à organização e não alimentam os serviços de publicação, automação ou SMTP.',
        )
      : _info(
          'Salvamento privado ainda não homologado nesta organização. Consulte os dados existentes; nenhuma ação externa será executada.',
        );
  Widget _action(String label, IconData icon, VoidCallback? cb) =>
      FilledButton.icon(
        onPressed: cb,
        icon: Icon(icon, size: 18),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: _green,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        ),
      );
  Widget _metric(String label, String value, IconData icon) => _card([
    Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Icon(icon, color: _green, size: 20),
        _badge('Local', _quiet),
      ],
    ),
    const SizedBox(height: 13),
    Text(
      value,
      style: const TextStyle(
        fontSize: 25,
        fontWeight: FontWeight.w800,
        color: _ink,
      ),
    ),
    Text(label, style: const TextStyle(fontSize: 12, color: _quiet)),
  ]);
  Widget _metrics(double width, List<(String, String, IconData)> metrics) {
    final columns = width >= 900 ? 4 : 2,
        w = (width >= 1344 ? 1300 : width - (width < 650 ? 28 : 44));
    return Wrap(
      spacing: 10,
      runSpacing: 0,
      children: [
        for (final metric in metrics)
          SizedBox(
            width: (w - 10 * (columns - 1)) / columns,
            child: _metric(metric.$1, metric.$2, metric.$3),
          ),
      ],
    );
  }

  Widget _searchBar(List<(String, String)> filters) => _card([
    TextField(
      key: ValueKey('social-search-$_tab'),
      onChanged: (v) => setState(() => _search = v),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search),
        hintText: 'Buscar',
        filled: true,
        fillColor: _bg,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        isDense: true,
      ),
    ),
    const SizedBox(height: 10),
    Wrap(
      spacing: 7,
      runSpacing: 5,
      children: [
        for (final f in filters)
          ChoiceChip(
            label: Text(f.$2),
            selected: _filter == f.$1,
            showCheckmark: false,
            onSelected: (_) => setState(() => _filter = f.$1),
          ),
      ],
    ),
  ]);
  bool _matches(String value) =>
      value.toLowerCase().contains(_search.toLowerCase().trim());
  List<JsonMap> get _posts => socialItems(_data!.data['posts']);
  List<JsonMap> get _templates => socialItems(_data!.data['templates']);
  List<JsonMap> get _logs => socialItems(_data!.data['logs']);
  List<SocialDraftInfo> _drafts(String kind) =>
      _data!.drafts.where((d) => d.kind == kind).toList();
  String _value(dynamic v) => socialCount(v)?.toString() ?? '—';
  Widget _draftCard(SocialDraftInfo d) => _card([
    Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: const Color(0xffe4f1e8),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(Icons.edit_note, color: _green),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                d.title.isEmpty ? _draftName(d.kind) : d.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 3),
              Text(
                '${_draftName(d.kind)} • v${d.revision}',
                style: const TextStyle(color: _quiet, fontSize: 11),
              ),
            ],
          ),
        ),
        _badge('Privado', _green),
      ],
    ),
    if (d.proposedWall != null)
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          'Proposta: ${_date(d.proposedWall, wall: true)} BRT',
          style: const TextStyle(fontSize: 12, color: _quiet),
        ),
      ),
    const SizedBox(height: 10),
    Wrap(
      spacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: _working ? null : () => _edit(kind: d.kind, info: d),
          icon: const Icon(Icons.edit_outlined, size: 15),
          label: const Text('Abrir'),
        ),
        TextButton.icon(
          onPressed: enabled ? () => _archive(d) : null,
          icon: const Icon(Icons.archive_outlined, size: 15),
          label: const Text('Arquivar'),
        ),
      ],
    ),
  ]);
  Widget _postCard(JsonMap p) => _card([
    Row(
      children: [
        Expanded(
          child: Row(
            children: [
              const Icon(Icons.public, color: _blue, size: 21),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  socialText(p['type']).isEmpty
                      ? 'Publicação'
                      : socialText(p['type']).toUpperCase(),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 11,
                    color: _quiet,
                  ),
                ),
              ),
            ],
          ),
        ),
        _badge(
          _status(p['status']),
          p['status'] == 'published' ? _green : _quiet,
        ),
      ],
    ),
    const SizedBox(height: 8),
    Text(
      socialText(p['body']).isNotEmpty
          ? socialText(p['body'])
          : 'Conteúdo textual não registrado.',
      maxLines: 4,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(height: 1.35),
    ),
    if (p['media_present'] == true)
      const Padding(
        padding: EdgeInsets.only(top: 5),
        child: Text(
          'Mídia referenciada no legado; arquivo não carregado.',
          style: TextStyle(color: _quiet, fontSize: 11),
        ),
      ),
    const SizedBox(height: 8),
    Text(
      _date(p['published_at'] ?? p['scheduled_at'] ?? p['recorded_at']),
      style: const TextStyle(color: _quiet, fontSize: 11),
    ),
    if (p['status'] == 'published')
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Wrap(
          spacing: 14,
          runSpacing: 5,
          children: [
            Text(
              'Curtidas  ${_value(p['likes'])}',
              style: const TextStyle(color: _quiet, fontSize: 12),
            ),
            Text(
              'Comentários  ${_value(p['comments'])}',
              style: const TextStyle(color: _quiet, fontSize: 12),
            ),
            Text(
              'Compart.  ${_value(p['shares'])}',
              style: const TextStyle(color: _quiet, fontSize: 12),
            ),
          ],
        ),
      ),
  ]);
  List<Widget> _facebookContent(double width) {
    final c = object(_data!.data['connection']),
        posts = _posts,
        proposals = _drafts('facebook_post');
    if (_tab == 0) {
      return [
        _card([
          Row(
            children: [
              const CircleAvatar(
                backgroundColor: Color(0xffdce9f5),
                foregroundColor: _blue,
                child: Icon(Icons.public),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      socialText(c['name']).isEmpty
                          ? 'Página não registrada'
                          : socialText(c['name']),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 17,
                      ),
                    ),
                    Text(
                      socialText(c['category']).isEmpty
                          ? 'Estado local da conexão'
                          : socialText(c['category']),
                      style: const TextStyle(color: _quiet, fontSize: 12),
                    ),
                  ],
                ),
              ),
              _badge(switch (c['status']) {
                'registered' => 'Registrada',
                'review' => 'Revisar',
                'unavailable' => 'Indisponível',
                _ => 'Não conectada',
              }, _blue),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            c['status'] == 'registered'
                ? 'Conexão cadastrada; validade ao vivo não verificada.'
                : 'Conexão ou atualização Meta exige homologação.',
            style: const TextStyle(fontSize: 12, color: _quiet, height: 1.4),
          ),
          if (c['recorded_at'] != null)
            Text(
              'Último registro: ${_date(c['recorded_at'])}',
              style: const TextStyle(fontSize: 11, color: _quiet),
            ),
        ]),
        _metrics(width, [
          ('Seguidores', _value(c['followers']), Icons.people_outline),
          ('Fãs', _value(c['fans']), Icons.favorite_border),
          (
            'Registros',
            _data!.data['posts_available'] == true
                ? posts.length.toString()
                : '—',
            Icons.view_agenda_outlined,
          ),
          ('Propostas', proposals.length.toString(), Icons.edit_note),
        ]),
        _title('Próxima peça', 'Prepare um rascunho sem publicar.'),
        _card([
          const Text(
            'Crie conteúdo de texto ou link e escolha uma data interna.',
            style: TextStyle(height: 1.4),
          ),
          const SizedBox(height: 12),
          _action(
            'Nova proposta',
            Icons.add,
            enabled ? () => _edit(kind: 'facebook_post') : null,
          ),
        ]),
        _title(
          'Histórico recente',
          'Até 100 registros locais; nenhum feed externo consultado.',
        ),
        if (posts.isEmpty)
          _empty(
            'Sem registros confirmados',
            _data!.data['posts_available'] == true
                ? 'Nenhum post local encontrado.'
                : 'Tabela de histórico indisponível.',
          ),
        for (final p in posts.take(3)) _postCard(p),
        _pilotNotice(),
      ];
    }
    if (_tab == 1) {
      return [
        _title(
          'Compositor privado',
          'Texto e link; imagem/vídeo reais dependem da integração de mídia.',
        ),
        _card([
          const Icon(Icons.edit_note, color: _green, size: 36),
          const SizedBox(height: 10),
          const Text(
            'Da ideia à proposta',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
          ),
          const SizedBox(height: 6),
          const Text(
            'Defina o título interno, a mensagem, um endereço HTTPS opcional e o horário proposto (BRT). Revise antes de salvar.',
            style: TextStyle(color: _quiet, height: 1.5),
          ),
          const SizedBox(height: 14),
          _action(
            'Abrir compositor',
            Icons.add,
            enabled ? () => _edit(kind: 'facebook_post') : null,
          ),
        ]),
        _title('Peças em elaboração'),
        if (proposals.isEmpty)
          _empty(
            'Nenhuma proposta',
            'Os rascunhos confirmados aparecerão aqui.',
          ),
        for (final d in proposals) _draftCard(d),
        _pilotNotice(),
      ];
    }
    if (_tab == 2) {
      final ds = proposals
          .where(
            (d) =>
                _matches(d.title) && (_filter == 'all' || _filter == 'private'),
          )
          .toList();
      final ls = posts
          .where(
            (p) =>
                _matches(socialText(p['body'])) &&
                (_filter == 'all' ||
                    _filter == p['status'] ||
                    _filter == 'legacy'),
          )
          .toList();
      return [
        _searchBar([
          ('all', 'Tudo'),
          ('private', 'Privados'),
          ('legacy', 'Legado'),
          ('published', 'Publicados'),
          ('scheduled', 'Agendados'),
        ]),
        if (ds.isNotEmpty) _title('Rascunhos privados'),
        for (final d in ds) _draftCard(d),
        if (ls.isNotEmpty) _title('Histórico registrado'),
        for (final p in ls) _postCard(p),
        if (ds.isEmpty && ls.isEmpty)
          _empty(
            'Nenhum resultado',
            'Altere o filtro ou prepare uma nova proposta.',
          ),
        _pilotNotice(),
      ];
    }
    if (_tab == 3) {
      final plan = proposals.where((d) => d.proposedWall != null).toList()
        ..sort((a, b) => a.proposedWall!.compareTo(b.proposedWall!));
      final legacy = posts.where((p) => p['scheduled_at'] != null).toList()
        ..sort(
          (a, b) => socialText(
            a['scheduled_at'],
          ).compareTo(socialText(b['scheduled_at'])),
        );
      return [
        _title('Agenda de propostas', 'Horário de Fortaleza (UTC−3).'),
        if (plan.isEmpty)
          _empty(
            'Nenhuma proposta datada',
            'Escolha uma data no compositor.',
            Icons.calendar_month_outlined,
          ),
        for (final d in plan) _draftCard(d),
        _title(
          'Agendamento registrado',
          'A fila legada não é modificada por este Studio.',
        ),
        if (legacy.isEmpty)
          _empty(
            'Sem agendamentos registrados',
            'Nenhuma data anterior disponível.',
          ),
        for (final p in legacy)
          _card([
            Text(
              _date(p['scheduled_at']),
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: _green,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              socialText(p['body']),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            _badge(_status(p['status']), _quiet),
          ]),
        _action(
          'Propor conteúdo',
          Icons.event_available,
          enabled ? () => _edit(kind: 'facebook_post') : null,
        ),
        const SizedBox(height: 12),
        _pilotNotice(),
      ];
    }
    if (_tab == 4) {
      final published = posts.where((p) => p['status'] == 'published').toList();
      String sum(String k) {
        final nums = published
            .map((p) => socialCount(p[k]))
            .whereType<int>()
            .toList();
        return nums.isEmpty
            ? '—'
            : nums.fold<int>(0, (a, b) => a + b).toString();
      }

      final ranked =
          published.where((p) => socialCount(p['likes']) != null).toList()
            ..sort(
              (a, b) =>
                  socialCount(b['likes'])!.compareTo(socialCount(a['likes'])!),
            );
      final maxVal = ranked.isEmpty
          ? 1
          : (socialCount(ranked.first['likes']) ?? 1);
      return [
        _metrics(width, [
          ('Seguidores', _value(c['followers']), Icons.people_outline),
          ('Curtidas registradas', sum('likes'), Icons.favorite_border),
          ('Comentários regist.', sum('comments'), Icons.chat_bubble_outline),
          ('Compart. registrados', sum('shares'), Icons.share_outlined),
        ]),
        _title(
          'Comparação por publicação',
          'Curtidas gravadas no histórico local. Não é uma medição em tempo real.',
        ),
        if (ranked.isEmpty)
          _empty(
            'Métricas não disponíveis',
            'Sem curtidas registradas para comparação.',
            Icons.bar_chart_outlined,
          ),
        for (final p in ranked.take(10))
          _card([
            Text(
              socialText(p['body']).isEmpty
                  ? 'Publicação sem legenda'
                  : socialText(p['body']),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: maxVal > 0 ? (socialCount(p['likes']) ?? 0) / maxVal : 0,
              color: _green,
              backgroundColor: _bg,
              minHeight: 7,
            ),
            const SizedBox(height: 5),
            Text(
              '${_value(p['likes'])} curtidas • Alcance registrado: ${_value(p['reach'])}',
              style: const TextStyle(fontSize: 12, color: _quiet),
            ),
          ]),
        _info(
          'Somente posts registrados como publicados entram nos totais. Alcance por post não é somado, pois públicos podem se repetir.',
        ),
      ];
    }
    final kind = _tab == 5 ? 'facebook_automation' : 'facebook_reply',
        rules = _drafts(kind);
    return [
      _title(
        _tab == 5 ? 'Regras propostas' : 'Biblioteca privada de respostas',
        _tab == 5
            ? 'Defina gatilho e resposta de teste.'
            : 'Sem acesso à caixa Meta ou destinatários reais.',
      ),
      _card([
        Text(
          _tab == 5
              ? 'Simule a regra editorial'
              : 'Prepare uma resposta reutilizável',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          _tab == 5
              ? 'Ex.: comentário com dúvida frequente → resposta explicativa aprovada. A regra não será ativada.'
              : 'Ex.: dúvida de horário → resposta de atendimento. O texto fica só no Studio.',
          style: const TextStyle(color: _quiet, height: 1.4),
        ),
        const SizedBox(height: 12),
        _action(
          _tab == 5 ? 'Propor automação' : 'Preparar resposta',
          Icons.add,
          enabled ? () => _edit(kind: kind) : null,
        ),
      ]),
      if (rules.isEmpty)
        _empty(
          'Nenhuma proposta',
          'Você pode revisar rascunhos antes de homologar qualquer canal.',
        ),
      for (final d in rules) _draftCard(d),
      _pilotNotice(),
    ];
  }

  List<Widget> _emailContent(double width) {
    final ts = _templates, drafts = _drafts('email_template'), logs = _logs;
    if (_tab == 0) {
      final list = ts
          .where(
            (t) =>
                _matches(
                  '${t['slug']} ${t['subject']} ${t['description']} ${_emailName(socialText(t['slug']))}',
                ) &&
                (_filter == 'all' ||
                    _filter == 'active' && t['active'] == true ||
                    _filter == 'inactive' && t['active'] == false ||
                    _filter == 'custom' && t['overridden'] == true),
          )
          .toList();
      return [
        _metrics(width, [
          (
            'Modelos',
            _data!.data['templates_available'] == true
                ? ts.length.toString()
                : '—',
            Icons.article_outlined,
          ),
          (
            'Ativos',
            _data!.data['templates_available'] == true
                ? ts.where((t) => t['active'] == true).length.toString()
                : '—',
            Icons.check_circle_outline,
          ),
          (
            'Personalizados',
            _data!.data['templates_available'] == true
                ? ts.where((t) => t['overridden'] == true).length.toString()
                : '—',
            Icons.tune,
          ),
          ('Propostas', drafts.length.toString(), Icons.edit_note),
        ]),
        _searchBar([
          ('all', 'Todos'),
          ('active', 'Ativos'),
          ('inactive', 'Inativos'),
          ('custom', 'Personalizados'),
        ]),
        if (list.isEmpty)
          _empty(
            'Nenhum modelo',
            _data!.data['templates_available'] == true
                ? 'Nenhum resultado para este filtro.'
                : 'Catálogo de e-mails indisponível.',
          ),
        for (final t in list)
          _card([
            Row(
              children: [
                const Icon(Icons.mail_outline, color: _green, size: 23),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _emailName(socialText(t['slug'])),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                _badge(
                  t['active'] == true ? 'Ativo' : 'Inativo',
                  t['active'] == true ? _green : _quiet,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              socialText(t['subject']),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (socialText(t['description']).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(
                  socialText(t['description']),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: _quiet),
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    t['overridden'] == true
                        ? 'Versão da organização'
                        : 'Padrão de catálogo',
                    style: const TextStyle(fontSize: 11, color: _quiet),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _working
                      ? null
                      : () => _edit(kind: 'email_template', template: t),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: Text(enabled ? 'Editar proposta' : 'Visualizar'),
                ),
              ],
            ),
          ]),
        _pilotNotice(),
      ];
    }
    if (_tab == 1) {
      return [
        _title(
          'Modelos em elaboração',
          'Nenhuma edição altera diretamente o modelo utilizado pelo SMTP.',
        ),
        if (drafts.isEmpty)
          _empty(
            'Sem modelos privados',
            'Abra um modelo na aba Modelos e salve uma proposta.',
          ),
        for (final d in drafts) _draftCard(d),
        _pilotNotice(),
      ];
    }
    final sent = logs
        .where((l) => ['sent', 'success', 'delivered'].contains(l['status']))
        .fold<int>(0, (a, l) => a + (socialCount(l['total']) ?? 0));
    final failed = logs
        .where((l) => l['status'] == 'failed')
        .fold<int>(0, (a, l) => a + (socialCount(l['total']) ?? 0));
    final total = logs.fold<int>(
      0,
      (a, l) => a + (socialCount(l['total']) ?? 0),
    );
    final available = _data!.data['logs_available'] == true;
    return [
      _metrics(width, [
        (
          'Registros',
          available ? total.toString() : '—',
          Icons.receipt_long_outlined,
        ),
        (
          'Sucesso registrado',
          available ? sent.toString() : '—',
          Icons.check_circle_outline,
        ),
        (
          'Falhas registradas',
          available ? failed.toString() : '—',
          Icons.error_outline,
        ),
        (
          'Outros status',
          available ? (total - sent - failed).toString() : '—',
          Icons.help_outline,
        ),
      ]),
      _title(
        'Atividade por modelo',
        'Até 100 grupos de registros. Não inclui endereço, assunto ou destinatário.',
      ),
      if (logs.isEmpty)
        _empty(
          'Sem atividade confirmada',
          available
              ? 'Não há registros no período.'
              : 'Histórico indisponível.',
        ),
      for (final l in logs)
        _card([
          Row(
            children: [
              Expanded(
                child: Text(
                  _emailName(socialText(l['slug'])),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              _badge(
                _status(l['status']),
                ['sent', 'success', 'delivered'].contains(l['status'])
                    ? _green
                    : _quiet,
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            '${_value(l['total'])} registro(s)',
            style: const TextStyle(color: _green, fontWeight: FontWeight.w700),
          ),
          Text(
            'Último: ${_date(l['last_at'])}',
            style: const TextStyle(color: _quiet, fontSize: 12),
          ),
        ]),
      _info(
        'Envio de teste via SMTP e ativação dos modelos legados não estão habilitados no Flutter.',
      ),
    ];
  }
}
