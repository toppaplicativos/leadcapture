import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../affiliate_portal/api.dart';

typedef _Json = Map<String, dynamic>;
_Json _map(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};
List<_Json> _rows(dynamic value) => value is List
    ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : [];
String _str(dynamic v) => v is String ? v.trim() : '';
String _id(dynamic v) =>
    RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(_str(v)) ? _str(v) : '';
String _price(_Json p) {
  final n = p['price_cents'];
  return n is num && p['currency'] == 'BRL'
      ? 'R\$ ${(n / 100).toStringAsFixed(2).replaceAll('.', ',')}'
      : 'Consultar na vitrine';
}

String? _link(dynamic value) {
  final s = _str(value);
  final u = Uri.tryParse(s);
  if (u == null ||
      u.scheme != 'https' ||
      !u.hasAuthority ||
      u.userInfo.isNotEmpty ||
      u.hasFragment ||
      u.hasPort ||
      u.host == 'localhost' ||
      u.host.endsWith('.local') ||
      RegExp(
        r'^(127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.|0\.|\[)',
      ).hasMatch(u.host)) {
    return null;
  }
  if (u.queryParametersAll.entries.any(
    (e) =>
        !['ref', 'cupom'].contains(e.key) ||
        e.value.length != 1 ||
        !RegExp(r'^[A-Za-z0-9_-]{1,60}$').hasMatch(e.value.single),
  )) {
    return null;
  }
  return s;
}

const _purposes = <String, (String, int, IconData)>{
  'whatsapp_dm': ('WhatsApp conversa', 450, Icons.chat_bubble_outline),
  'whatsapp_status': ('WhatsApp status', 300, Icons.circle_outlined),
  'whatsapp_broadcast': ('WhatsApp lista', 450, Icons.forum_outlined),
  'instagram_feed': ('Instagram feed', 1000, Icons.grid_on_outlined),
  'instagram_story': ('Instagram story', 220, Icons.amp_stories_outlined),
  'instagram_reels': ('Instagram reels', 400, Icons.movie_outlined),
  'seo_link': ('Preview de link', 320, Icons.link),
};
const _kits = <String, (String, String, IconData)>{
  'catalog': (
    'Catálogo',
    'Curadoria completa da vitrine',
    Icons.storefront_outlined,
  ),
  'product': (
    'Produto',
    'Apresente uma oferta específica',
    Icons.inventory_2_outlined,
  ),
  'short': (
    'Link curto',
    'Convite direto com rastreamento',
    Icons.link_rounded,
  ),
  'program': (
    'Programa',
    'Apresente a parceria com clareza',
    Icons.handshake_outlined,
  ),
  'material': (
    'Material',
    'Arte publicada pela marca',
    Icons.photo_library_outlined,
  ),
};
const _techniques = <(String, String, IconData)>[
  (
    'Demonstração de valor',
    'Mostre um benefício verificável e convide a conferir os detalhes na vitrine.',
    Icons.lightbulb_outline,
  ),
  (
    'Prova social responsável',
    'Use avaliações reais autorizadas. Não invente resultados ou promessas.',
    Icons.verified_outlined,
  ),
  (
    'Story em três passos',
    'Contexto, benefício e convite para acessar o link rastreado.',
    Icons.auto_stories_outlined,
  ),
  (
    'Mensagem com permissão',
    'Converse apenas com quem autorizou o contato; respeite recusas e não envie repetidamente.',
    Icons.mark_chat_read_outlined,
  ),
];

class AffiliatePromotionPage extends StatefulWidget {
  const AffiliatePromotionPage({
    required this.api,
    required this.route,
    required this.navigate,
    this.focus,
    this.detail,
    super.key,
  });
  final AffiliatePortalApi api;
  final String route;
  final void Function(String) navigate;
  final String? focus, detail;
  @override
  State<AffiliatePromotionPage> createState() => _AffiliatePromotionPageState();
}

class _AffiliatePromotionPageState extends State<AffiliatePromotionPage> {
  _Json _context = {}, _analytics = {}, _guide = {};
  List<_Json> _materials = [], _products = [], _drafts = [];
  String _program = '',
      _section = 'overview',
      _search = '',
      _filter = '',
      _kit = '',
      _purpose = 'whatsapp_dm';
  String _product = '', _material = '', _notice = '';
  String? _revision, _operation;
  _Json? _pendingPayload;
  int _period = 30, _epoch = 0, _guideEpoch = 0;
  bool _loading = true,
      _error = false,
      _analyticsError = false,
      _draftError = false,
      _saving = false,
      _guideLoading = false,
      _guideError = false;
  final _copy = TextEditingController();
  final _title = TextEditingController();
  final _subtitle = TextEditingController();
  final _tags = TextEditingController();
  final _query = TextEditingController();
  @override
  void initState() {
    super.initState();
    _initialize();
  }

  @override
  void didUpdateWidget(covariant AffiliatePromotionPage old) {
    super.didUpdateWidget(old);
    if (old.api != widget.api ||
        old.route != widget.route ||
        old.detail != widget.detail ||
        old.focus != widget.focus) {
      _program = '';
      _initialize();
    }
  }

  void _initialize() {
    _section = widget.route == 'links' ? 'links' : 'overview';
    _kit = '';
    _product = '';
    _material = '';
    _revision = null;
    _operation = null;
    _pendingPayload = null;
    _search = '';
    _filter = '';
    _query.clear();
    _load();
  }

  @override
  void dispose() {
    _epoch++;
    _guideEpoch++;
    _copy.dispose();
    _title.dispose();
    _subtitle.dispose();
    _tags.dispose();
    _query.dispose();
    super.dispose();
  }

  Map<String, String> get _programQuery => {
    if (_program.isNotEmpty) 'program_id': _program,
  };
  _Json? _find(List<_Json> rows, String id) {
    for (final r in rows) {
      if (r['id'] == id) return r;
    }
    return null;
  }

  _Json? get _selectedProduct => _find(_products, _product);
  _Json? get _selectedMaterial => _find(_materials, _material);
  Future<void> _load() async {
    final epoch = ++_epoch;
    ++_guideEpoch;
    setState(() {
      _loading = true;
      _error = false;
      _analyticsError = false;
      _draftError = false;
      _context = {};
      _materials = [];
      _products = [];
      _drafts = [];
      _analytics = {};
      _guide = {};
      _notice = '';
    });
    try {
      final c = _map(
        await widget.api.get('/native-promotion/context', query: _programQuery),
      );
      final out = await Future.wait([
        widget.api.get('/native-promotion/materials', query: _programQuery),
        widget.api.get('/native-promotion/products', query: _programQuery),
      ]);
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _context = c;
        _materials = _rows(_map(out[0])['materials']);
        _products = _rows(_map(out[1])['products']);
        _loading = false;
      });
      unawaited(_loadDrafts(epoch));
      if (widget.route == 'links') unawaited(_loadAnalytics(epoch));
      final d = widget.detail;
      if (d != null &&
          widget.route == 'produtos' &&
          _find(_products, d) != null) {
        unawaited(_openGuide(d));
      }
      if (d != null &&
          widget.route == 'materiais' &&
          _find(_materials, d) != null) {
        _begin('material', material: d);
      }
    } catch (_) {
      if (mounted && epoch == _epoch) {
        setState(() {
          _error = true;
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadAnalytics(int epoch) async {
    final period = _period;
    try {
      final value = _map(
        await widget.api.get(
          '/native-promotion/analytics',
          query: {..._programQuery, 'days': '$period'},
        ),
      );
      if (mounted && epoch == _epoch && period == _period) {
        setState(() {
          _analytics = value;
          _analyticsError = false;
        });
      }
    } catch (_) {
      if (mounted && epoch == _epoch && period == _period) {
        setState(() {
          _analytics = {};
          _analyticsError = true;
        });
      }
    }
  }

  Future<void> _loadDrafts(int epoch) async {
    try {
      final value = _map(
        await widget.api.get('/native-drafts', query: {'kind': 'promotion'}),
      );
      if (mounted && epoch == _epoch) {
        setState(() {
          _drafts = _rows(value['drafts']);
          _draftError = false;
        });
      }
    } catch (_) {
      if (mounted && epoch == _epoch) setState(() => _draftError = true);
    }
  }

  Future<void> _openGuide(String productId) async {
    final epoch = ++_guideEpoch;
    setState(() {
      _product = productId;
      _guide = {};
      _guideLoading = true;
      _guideError = false;
      _kit = '';
    });
    try {
      final data = _map(
        await widget.api.get(
          '/native-promotion/products/$productId/guide',
          query: _programQuery,
        ),
      );
      if (mounted && epoch == _guideEpoch) {
        setState(() {
          _guide = _map(data['guide']);
          _guideLoading = false;
        });
      }
    } catch (_) {
      if (mounted && epoch == _guideEpoch) {
        setState(() {
          _guideLoading = false;
          _guideError = true;
        });
      }
    }
  }

  String? get _selectedLink {
    if (_kit == 'program') {
      return null;
    }
    if (_kit == 'product') {
      return _link(_selectedProduct?['product_url']);
    }
    if (_kit == 'short') {
      return null; // Short-link sharing remains a preview until buyer attribution is proven.
    }
    return _link(_map(_context['links'])['catalog_url']);
  }

  void _begin(String kit, {String? product, String? material}) {
    setState(() {
      _kit = kit;
      _product = product ?? '';
      _material = material ?? '';
      _revision = null;
      _operation = null;
      _pendingPayload = null;
      _notice = '';
      _purpose = 'whatsapp_dm';
      _fill();
    });
  }

  void _fill() {
    final brand = _str(_context['brand_name']);
    final p = _selectedProduct;
    final m = _selectedMaterial;
    _title.text = p != null
        ? _str(p['name'])
        : m != null
        ? _str(m['title'])
        : _kits[_kit]?.$1 ?? 'Divulgação';
    _subtitle.text = brand.isEmpty ? 'Confira os detalhes oficiais' : brand;
    _copy.text = m != null && _str(m['copy_text']).isNotEmpty
        ? _str(m['copy_text'])
        : p != null
        ? 'Conheça ${_str(p['name'])}. Confira os detalhes e a disponibilidade na vitrine.'
        : _kit == 'program'
        ? 'Conheça a parceria e as condições oficiais antes de participar.'
        : 'Conheça a seleção da marca e confira os detalhes na vitrine.';
    _tags.text = _purpose.startsWith('instagram')
        ? '#catalogo #descobertas'
        : '';
  }

  _Json get _payload => {
    'kit': _kit,
    'purpose': _purpose,
    if (_program.isNotEmpty) 'program_id': _program,
    if (_id(_selectedProduct?['draft_product_id']).isNotEmpty)
      'product_id': _id(_selectedProduct?['draft_product_id']),
    if (_material.isNotEmpty) 'material_id': _material,
  };
  bool get _validDraft =>
      _validSelection &&
      (_kit != 'product' ||
          _id(_selectedProduct?['draft_product_id']).isNotEmpty);
  bool get _validSelection =>
      _kit.isNotEmpty &&
      (_kit != 'product' || _selectedProduct != null) &&
      (_kit != 'material' || _selectedMaterial != null);
  String get _preview => [
    _title.text.trim(),
    _subtitle.text.trim(),
    _copy.text.trim(),
    if (_selectedLink != null) _selectedLink!,
    if (_str(_context['coupon_code']).isNotEmpty)
      'Cupom: ${_str(_context['coupon_code'])}',
    _tags.text.trim(),
  ].where((s) => s.isNotEmpty).join('\n');
  String _newOperation() {
    final r = math.Random.secure();
    return List.generate(
      16,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<void> _save() async {
    if (_saving || !_validDraft) return;
    final op = _operation ?? _newOperation();
    final payload = _pendingPayload ?? _payload;
    final epoch = _epoch;
    setState(() {
      _saving = true;
      _operation = op;
      _pendingPayload = payload;
      _notice = '';
    });
    try {
      final raw = await widget.api.saveDraft(
        'promotion',
        payload,
        operationId: op,
        revision: _revision,
      );
      final d = _map(raw['draft']);
      if (d['operation_id'] != op || _str(d['revision']).isEmpty) {
        throw StateError('Recibo inválido');
      }
      if (mounted && epoch == _epoch) {
        setState(() {
          _revision = _str(d['revision']);
          _operation = null;
          _pendingPayload = null;
          _notice =
              'Configuração salva. Texto editado fica apenas nesta sessão.';
        });
      }
      if (mounted && epoch == _epoch) unawaited(_loadDrafts(epoch));
    } catch (_) {
      if (mounted && epoch == _epoch) {
        setState(
          () => _notice =
              'Confirmação não recebida. Consulte o recibo antes de reenviar.',
        );
      }
    } finally {
      if (mounted && epoch == _epoch) setState(() => _saving = false);
    }
  }

  Future<void> _recover() async {
    final op = _operation;
    if (op == null || _saving) return;
    final epoch = _epoch;
    setState(() => _saving = true);
    try {
      final result = _map(await widget.api.get('/native-drafts/receipt/$op'));
      final d = _map(result['draft']);
      if (d['operation_id'] != op || _str(d['revision']).isEmpty) {
        throw StateError('Recibo não confirmado');
      }
      if (mounted && epoch == _epoch) {
        setState(() {
          _revision = _str(d['revision']);
          _operation = null;
          _pendingPayload = null;
          _notice = 'Recibo recuperado, sem novo envio.';
        });
        unawaited(_loadDrafts(epoch));
      }
    } catch (_) {
      if (mounted && epoch == _epoch) {
        setState(
          () => _notice =
              'Recibo não localizado. Repetir a mesma operação é seguro; não crie outra.',
        );
      }
    } finally {
      if (mounted && epoch == _epoch) setState(() => _saving = false);
    }
  }

  void _restore(_Json d) {
    final p = _map(d['payload']);
    final k = _str(p['kit']), purpose = _str(p['purpose']);
    if (!_kits.containsKey(k) ||
        !_purposes.containsKey(purpose) ||
        _str(p['program_id']) != _program) {
      setState(
        () => _notice =
            'Rascunho de outro programa. Selecione o programa correspondente.',
      );
      return;
    }
    final source = _id(p['product_id']), mat = _id(p['material_id']);
    final matches = _products
        .where((p) => source.isNotEmpty && p['draft_product_id'] == source)
        .toList();
    final prod = matches.length == 1 ? _id(matches.single['id']) : '';
    if ((k == 'product' && _find(_products, prod) == null) ||
        (k == 'material' && _find(_materials, mat) == null)) {
      setState(() => _notice = 'Material ou produto não está mais liberado.');
      return;
    }
    setState(() {
      _kit = k;
      _purpose = purpose;
      _product = prod;
      _material = mat;
      _revision = _str(d['revision']);
      _operation = null;
      _pendingPayload = null;
      _notice = 'Configuração recuperada. Revise as informações atuais.';
      _fill();
    });
  }

  Future<void> _clipboard(String text) async {
    if (_program.isNotEmpty) return;
    if (text.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Copiado. Revise antes de publicar.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível copiar.')),
        );
      }
    }
  }

  Color get _accent => Theme.of(context).colorScheme.primary;
  Widget _card(Widget child, {EdgeInsets padding = const EdgeInsets.all(18)}) =>
      Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: Padding(padding: padding, child: child),
      );
  Widget _label(String a, [String? b]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        a,
        style: Theme.of(
          context,
        ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
      ),
      if (b != null) ...[
        const SizedBox(height: 4),
        Text(b, style: Theme.of(context).textTheme.bodySmall),
      ],
    ],
  );
  Widget _chip(String label, bool active, VoidCallback on) =>
      ChoiceChip(label: Text(label), selected: active, onSelected: (_) => on());
  Widget _grid(List<Widget> items, {double min = 240}) => LayoutBuilder(
    builder: (context, c) {
      final columns = (c.maxWidth / min).floor().clamp(1, 4);
      final w = (c.maxWidth - 12 * (columns - 1)) / columns;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: items.map((e) => SizedBox(width: w, child: e)).toList(),
      );
    },
  );
  Widget _sp() => const SizedBox(height: 16);
  Widget _empty(String t) => _card(
    Row(
      children: [
        Icon(Icons.info_outline, color: _accent),
        const SizedBox(width: 12),
        Expanded(child: Text(t)),
      ],
    ),
  );
  Widget _searchBox(String hint) => TextField(
    controller: _query,
    onChanged: (v) => setState(() => _search = v.toLowerCase()),
    decoration: InputDecoration(
      prefixIcon: const Icon(Icons.search),
      hintText: hint,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
    ),
  );
  Widget _visual(String type, String label) => Container(
    height: 110,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: _accent.withValues(alpha: .09),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          type == 'video'
              ? Icons.movie_creation_outlined
              : type == 'product'
              ? Icons.inventory_2_outlined
              : Icons.image_outlined,
          size: 32,
          color: _accent,
        ),
        const SizedBox(height: 5),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    ),
  );
  // Remote media is never fetched implicitly. Show actual approved image only after explicit preview action.
  Widget _approvedImage(dynamic raw, String type) {
    final u = Uri.tryParse(_str(raw));
    final remote =
        u != null &&
        u.scheme == 'https' &&
        u.host.isNotEmpty &&
        u.userInfo.isEmpty &&
        !u.hasQuery &&
        !u.hasFragment &&
        !RegExp(
          r'localhost|\.local$|^127\.|^10\.|^192\.168\.|^169\.254\.|^172\.(1[6-9]|2\d|3[01])\.|^0\.|\[',
          caseSensitive: false,
        ).hasMatch(u.host) &&
        !RegExp(
          r'private|draft|token|signed|auth',
          caseSensitive: false,
        ).hasMatch(u.path);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _visual(
          type,
          type == 'video'
              ? 'Vídeo · prévia não disponível'
              : 'Imagem publicada',
        ),
        if (remote && type != 'video')
          TextButton.icon(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Prévia publicada'),
                content: SizedBox(
                  width: 420,
                  height: 320,
                  child: Image.network(
                    u.toString(),
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) =>
                        const Center(child: Text('Imagem indisponível.')),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Fechar'),
                  ),
                ],
              ),
            ),
            icon: const Icon(Icons.visibility_outlined),
            label: const Text('Visualizar imagem'),
          ),
      ],
    );
  }

  Widget _hero(String title, String subtitle, IconData icon) => Container(
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(24),
      gradient: const LinearGradient(
        colors: [Color(0xff173c49), Color(0xff205e66)],
      ),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'CENTRAL DO AFILIADO',
                style: TextStyle(
                  color: Color(0xff94e3d3),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.3,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  height: 1.12,
                ),
              ),
              const SizedBox(height: 9),
              Text(
                subtitle,
                style: const TextStyle(color: Color(0xffd2e9ec), height: 1.4),
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Icon(icon, size: 42, color: const Color(0xff94e3d3)),
      ],
    ),
  );
  Widget _programPicker() => Wrap(
    spacing: 8,
    runSpacing: 6,
    children: [
      _chip('Geral', _program.isEmpty, () => _selectProgram('')),
      for (final p in _rows(_context['programs']))
        _chip(
          _str(p['name']),
          _program == p['id'],
          () => _selectProgram(_id(p['id'])),
        ),
    ],
  );
  void _selectProgram(String id) {
    if (id == _program || _saving || _operation != null) return;
    setState(() {
      _program = id;
      _kit = '';
      _product = '';
      _material = '';
    });
    unawaited(_load());
  }

  Widget _navigation() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final x in const [
        ('divulgacao', 'Divulgação', Icons.campaign_outlined),
        ('materiais', 'Materiais', Icons.photo_library_outlined),
        ('links', 'Links', Icons.link),
        ('produtos', 'Produtos', Icons.inventory_2_outlined),
      ])
        if (x.$1 != widget.route)
          OutlinedButton.icon(
            onPressed: () => widget.navigate(x.$1),
            icon: Icon(x.$3, size: 18),
            label: Text(x.$2),
          ),
    ],
  );
  Widget _hub() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _hero(
        'Divulgue com estratégia',
        'Escolha um kit, adapte à finalidade e acompanhe suas indicações.',
        Icons.campaign_outlined,
      ),
      _sp(),
      _navigation(),
      _sp(),
      _programPicker(),
      _sp(),
      Wrap(
        spacing: 8,
        children: [
          for (final x in const [
            ('overview', 'Visão geral'),
            ('kits', 'Kits'),
            ('techniques', 'Técnicas'),
            ('gallery', 'Galeria'),
          ])
            _chip(
              x.$2,
              _section == x.$1,
              () => setState(() => _section = x.$1),
            ),
        ],
      ),
      _sp(),
      if (_section == 'overview' || _section == 'kits') ...[
        _label(
          'Kits de divulgação',
          'Modelos manuais por finalidade, sem disparos ou IA.',
        ),
        _sp(),
        _grid(
          _kits.entries
              .where((e) => e.key != 'material')
              .map(
                (e) => _card(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(e.value.$3, color: _accent, size: 27),
                      const SizedBox(height: 12),
                      Text(
                        e.value.$1,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(e.value.$2),
                      const SizedBox(height: 12),
                      TextButton.icon(
                        onPressed: () => _begin(e.key),
                        icon: const Icon(Icons.arrow_forward),
                        label: const Text('Abrir kit'),
                      ),
                    ],
                  ),
                ),
              )
              .toList(),
        ),
        _sp(),
      ],
      if (_section == 'overview' || _section == 'techniques') ...[
        _label('Playbook de conversão'),
        _sp(),
        _grid(
          _techniques
              .map(
                (t) => _card(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(t.$3, color: _accent),
                      const SizedBox(height: 8),
                      Text(
                        t.$1,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 5),
                      Text(t.$2),
                    ],
                  ),
                ),
              )
              .toList(),
        ),
        _sp(),
      ],
      if (_section == 'overview' || _section == 'gallery') ...[
        _label(
          'Galeria autorizada',
          'Somente materiais publicados para este contexto.',
        ),
        _sp(),
        _materialGrid(_materials.take(6).toList()),
        _sp(),
      ],
      _draftPanel(),
    ],
  );
  Widget _materialGrid(List<_Json> rows) => rows.isEmpty
      ? _empty('Nenhum material publicado neste filtro.')
      : _grid(
          rows
              .map(
                (m) => _card(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _approvedImage(m['image_url'], _str(m['type'])),
                      const SizedBox(height: 10),
                      Text(
                        _str(m['title']),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        [
                          _str(m['category']),
                          _str(m['channel']),
                        ].where((s) => s.isNotEmpty).join(' · '),
                      ),
                      const SizedBox(height: 10),
                      FilledButton.tonalIcon(
                        onPressed: () =>
                            _begin('material', material: _id(m['id'])),
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Abrir Studio'),
                      ),
                    ],
                  ),
                ),
              )
              .toList(),
        );
  Widget _materialsView() {
    final cats =
        _materials
            .map((m) => _str(m['category']))
            .where((v) => v.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final filtered = _materials
        .where(
          (m) =>
              (_search.isEmpty ||
                  '${m['title']} ${m['category']} ${m['channel']}'
                      .toLowerCase()
                      .contains(_search)) &&
              (_filter.isEmpty ||
                  m['type'] == _filter ||
                  m['category'] == _filter),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _hero(
          'Biblioteca de materiais',
          'Encontre artes publicadas e transforme-as em uma divulgação.',
          Icons.photo_library_outlined,
        ),
        _sp(),
        _programPicker(),
        _sp(),
        _searchBox('Buscar material'),
        _sp(),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _chip('Todos', _filter.isEmpty, () => setState(() => _filter = '')),
            _chip(
              'Imagens',
              _filter == 'image',
              () => setState(() => _filter = 'image'),
            ),
            _chip(
              'Vídeos',
              _filter == 'video',
              () => setState(() => _filter = 'video'),
            ),
            for (final cat in cats)
              _chip(cat, _filter == cat, () => setState(() => _filter = cat)),
          ],
        ),
        _sp(),
        _label(
          '${filtered.length} materiais',
          'A galeria privada da organização não é exposta.',
        ),
        _sp(),
        _materialGrid(filtered),
        _sp(),
        _draftPanel(),
      ],
    );
  }

  Future<void> _qr(String kind, String url, {String? productId}) async {
    final epoch = _epoch;
    try {
      final r = _map(
        await widget.api.get(
          '/native-promotion/qr',
          query: {
            ..._programQuery,
            'kind': kind,
            if (productId != null) 'product_id': productId,
          },
        ),
      );
      final rows = (r['matrix'] is List
          ? (r['matrix'] as List).whereType<String>().toList()
          : <String>[]);
      if (_link(r['url']) != url ||
          rows.length < 21 ||
          rows.length > 177 ||
          (rows.length - 21) % 4 != 0 ||
          rows.any(
            (v) => v.length != rows.length || !RegExp(r'^[01]+$').hasMatch(v),
          )) {
        throw StateError('QR inválido');
      }
      if (!mounted || epoch != _epoch) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('QR rastreável'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 224,
                height: 224,
                child: CustomPaint(painter: _QrPainter(rows)),
              ),
              const SizedBox(height: 12),
              SelectableText(url, style: const TextStyle(fontSize: 12)),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Fechar'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted && epoch == _epoch) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('QR não disponível para este destino.')),
        );
      }
    }
  }

  Widget _linkCard(String title, dynamic raw, String kind) {
    final url = _link(raw);
    final canShare = url != null && _program.isEmpty && kind != 'short';
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.link, color: _accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (kind == 'short')
            Text(url ?? 'Não há link público verificado.')
          else
            SelectableText(url ?? 'Não há link público verificado.'),
          if (kind == 'short')
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Prévia: compartilhamento e QR aguardam validação da atribuição e do cupom.',
              ),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: !canShare ? null : () => _clipboard(url),
                icon: const Icon(Icons.copy_outlined),
                label: const Text('Copiar link'),
              ),
              OutlinedButton.icon(
                onPressed: !canShare ? null : () => _qr(kind, url),
                icon: const Icon(Icons.qr_code_2),
                label: const Text('Ver QR'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, dynamic value) => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 7),
        Text(
          value == null ? '—' : '$value',
          style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800),
        ),
      ],
    ),
  );
  Widget _analyticsPanel() {
    if (_analyticsError) {
      return _empty('Análise indisponível. Não há confirmação dos números.');
    }
    if (_analytics.isEmpty) return const LinearProgressIndicator();
    final rate = _analytics['conversion_rate'];
    final series = _rows(_analytics['series']);
    final max = series.fold<num>(
      1,
      (m, r) => math.max(m, r['clicks'] is num ? r['clicks'] as num : 0),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _grid([
          _metric('Cliques', _analytics['clicks_period']),
          _metric('Vendas atribuídas', _analytics['attributed_sales']),
          _metric(
            'Taxa de atribuição',
            rate is num ? '${(rate * 100).toStringAsFixed(1)}%' : null,
          ),
        ], min: 145),
        _sp(),
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label(
                'Evolução de cliques',
                'Registros atribuídos, não receita ou comissão confirmada.',
              ),
              const SizedBox(height: 12),
              if (series.isEmpty)
                const Text('Sem registros de clique no período.')
              else
                for (final r in series.take(14))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 90,
                          child: Text(
                            _str(r['day']),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        Expanded(
                          child: LinearProgressIndicator(
                            value: r['clicks'] is num
                                ? ((r['clicks'] as num) / max).toDouble()
                                : 0,
                            minHeight: 9,
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text('${r['clicks'] ?? '—'}'),
                      ],
                    ),
                  ),
            ],
          ),
        ),
        _sp(),
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label('Cliques por destino'),
              for (final row in _rows(_analytics['by_type']))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_str(row['link_type'])),
                  trailing: Text('${row['clicks'] ?? '—'}'),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _linksView() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _hero(
        'Central de links',
        'Seus destinos rastreáveis, produtos e desempenho atribuído.',
        Icons.link_rounded,
      ),
      _sp(),
      _programPicker(),
      _sp(),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final x in const [
            ('links', 'Meus links'),
            ('products', 'Produtos'),
            ('analytics', 'Análise'),
          ])
            _chip(
              x.$2,
              _section == x.$1,
              () => setState(() => _section = x.$1),
            ),
        ],
      ),
      _sp(),
      if (_section == 'links') ...[
        _grid([
          _linkCard(
            'Catálogo',
            _map(_context['links'])['catalog_url'],
            'catalog',
          ),
          _linkCard(
            'Link curto',
            _map(_context['links'])['short_url'],
            'short',
          ),
        ]),
        _sp(),
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label('Código e cupom'),
              const SizedBox(height: 8),
              SelectableText(
                'Código: ${_str(_context['code']).isEmpty ? 'Não liberado' : _context['code']}',
              ),
              SelectableText(
                'Cupom: ${_str(_context['coupon_code']).isEmpty ? 'Não liberado' : _context['coupon_code']}',
              ),
              const SizedBox(height: 8),
              const Text(
                'Domínios auxiliares ainda não homologados. Links de programa são somente prévias até validar atribuição.',
              ),
            ],
          ),
        ),
      ],
      if (_section == 'products') ...[
        _searchBox('Buscar produto'),
        _sp(),
        _productGrid(linksOnly: true),
      ],
      if (_section == 'analytics') ...[
        _label('Período'),
        _sp(),
        Wrap(
          spacing: 8,
          children: [
            for (final d in [7, 30, 90])
              _chip('$d dias', _period == d, () {
                setState(() {
                  _period = d;
                  _analytics = {};
                  _analyticsError = false;
                });
                unawaited(_loadAnalytics(_epoch));
              }),
          ],
        ),
        _sp(),
        _analyticsPanel(),
      ],
    ],
  );
  Widget _productGrid({bool linksOnly = false}) {
    final rows = _products
        .where(
          (p) =>
              _search.isEmpty ||
              '${p['name']} ${p['category']}'.toLowerCase().contains(_search),
        )
        .toList();
    return rows.isEmpty
        ? _empty('Nenhum produto público disponível neste contexto.')
        : _grid(
            rows
                .map(
                  (p) => _card(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _approvedImage(p['image_url'], 'product'),
                        const SizedBox(height: 10),
                        Text(
                          _str(p['category']),
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                        Text(
                          _str(p['name']),
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          _price(p),
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: _accent,
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (!linksOnly)
                          OutlinedButton.icon(
                            onPressed: () => _openGuide(_id(p['id'])),
                            icon: const Icon(Icons.menu_book_outlined),
                            label: Text(
                              p['has_guide'] == true
                                  ? 'Guia de venda'
                                  : 'Consultar detalhes',
                            ),
                          ),
                        FilledButton.tonalIcon(
                          onPressed: () =>
                              _begin('product', product: _id(p['id'])),
                          icon: const Icon(Icons.edit_outlined),
                          label: const Text('Criar kit'),
                        ),
                        if (linksOnly)
                          TextButton.icon(
                            onPressed:
                                _link(p['product_url']) == null ||
                                    _program.isNotEmpty
                                ? null
                                : () => _clipboard(_link(p['product_url'])!),
                            icon: const Icon(Icons.copy),
                            label: const Text('Copiar link'),
                          ),
                        if (linksOnly)
                          TextButton.icon(
                            onPressed:
                                _link(p['product_url']) == null ||
                                    _program.isNotEmpty
                                ? null
                                : () => _qr(
                                    'product',
                                    _link(p['product_url'])!,
                                    productId: _id(p['id']),
                                  ),
                            icon: const Icon(Icons.qr_code_2),
                            label: const Text('Ver QR do produto'),
                          ),
                      ],
                    ),
                  ),
                )
                .toList(),
          );
  }

  Widget _productView() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _hero(
        'Catálogo de produtos',
        'Estude as ofertas publicadas e prepare apresentações responsáveis.',
        Icons.inventory_2_outlined,
      ),
      _sp(),
      _programPicker(),
      _sp(),
      _searchBox('Buscar produto ou categoria'),
      _sp(),
      _label('${_products.length} ofertas publicadas'),
      _sp(),
      _productGrid(),
    ],
  );
  Widget _guideView() {
    final p = _selectedProduct!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _product = ''),
            icon: const Icon(Icons.arrow_back),
            label: const Text('Catálogo'),
          ),
        ),
        _hero(_str(p['name']), _price(p), Icons.menu_book_outlined),
        _sp(),
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_str(p['description'])),
              const SizedBox(height: 10),
              FilledButton.tonalIcon(
                onPressed: () => _begin('product', product: _product),
                icon: const Icon(Icons.campaign_outlined),
                label: const Text('Preparar divulgação'),
              ),
            ],
          ),
        ),
        _sp(),
        if (_guideLoading)
          const LinearProgressIndicator()
        else if (_guideError || _guide.isEmpty)
          _empty(
            'Guia não disponível. Consulte os detalhes oficiais; nenhuma informação foi gerada.',
          )
        else ...[
          _card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _label(_str(_guide['headline']), _str(_guide['summary'])),
                const SizedBox(height: 10),
                Text('Público ideal: ${_str(_guide['ideal_audience'])}'),
              ],
            ),
          ),
          _sp(),
          _grid([
            for (final x in const [
              ('strong_points', 'Pontos fortes'),
              ('how_to_sell', 'Como vender'),
              ('tips', 'Dicas rápidas'),
              ('keywords', 'Palavras-chave'),
            ])
              _card(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _label(x.$2),
                    for (final v
                        in ((_guide[x.$1] as List?) ?? []).whereType<String>())
                      Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Text('• $v'),
                      ),
                  ],
                ),
              ),
            _card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _label('Objeções e respostas'),
                  for (final o in _rows(_guide['objections']))
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text('${o['objection']}\n${o['response']}'),
                    ),
                ],
              ),
            ),
            _card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _label('Ideias de mensagem'),
                  for (final p
                      in ((_guide['pitch_ideas'] as List?) ?? [])
                          .whereType<String>())
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(p),
                    ),
                  const SizedBox(height: 8),
                  Text(_str(_guide['commission_angle'])),
                ],
              ),
            ),
          ]),
        ],
      ],
    );
  }

  Widget _draftPanel() => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label(
          'Rascunhos privados',
          'Retome o kit, finalidade e referências; texto livre não é enviado ao servidor.',
        ),
        const SizedBox(height: 8),
        if (_draftError)
          const Text('Histórico temporariamente indisponível.')
        else if (_drafts.isEmpty)
          const Text('Nenhum rascunho salvo.'),
        for (final d in _drafts.take(8))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: Text(
              _kits[_str(_map(d['payload'])['kit'])]?.$1 ?? 'Configuração',
            ),
            subtitle: Text(
              _purposes[_str(_map(d['payload'])['purpose'])]?.$1 ?? '',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _restore(d),
          ),
        if (_notice.isNotEmpty && _kit.isEmpty) Text(_notice),
      ],
    ),
  );
  Widget _editor() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _saving || _operation != null
              ? null
              : () => setState(() {
                  _kit = '';
                  _product = '';
                  _material = '';
                }),
          icon: const Icon(Icons.arrow_back),
          label: const Text('Voltar'),
        ),
      ),
      _hero(
        'Studio de divulgação',
        '${_kits[_kit]?.$1 ?? ''} · preparação manual, sem envio',
        Icons.draw_outlined,
      ),
      _sp(),
      LayoutBuilder(
        builder: (context, c) {
          final editor = _card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _label('Finalidade e composição'),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _purpose,
                  decoration: const InputDecoration(labelText: 'Destino'),
                  isExpanded: true,
                  items: _purposes.entries
                      .map(
                        (e) => DropdownMenuItem(
                          value: e.key,
                          child: Text(e.value.$1),
                        ),
                      )
                      .toList(),
                  onChanged: _operation != null
                      ? null
                      : (v) => setState(() {
                          _purpose = v!;
                        }),
                ),
                if (_kit == 'product') ...[
                  _sp(),
                  DropdownButtonFormField<String>(
                    initialValue: _product.isEmpty ? null : _product,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Produto publicado',
                    ),
                    items: _products
                        .map(
                          (p) => DropdownMenuItem(
                            value: _id(p['id']),
                            child: Text(
                              _str(p['name']),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: _operation != null
                        ? null
                        : (v) => setState(() {
                            _product = v ?? '';
                            _fill();
                          }),
                  ),
                ],
                if (_kit == 'material' && _selectedMaterial != null) ...[
                  _sp(),
                  _approvedImage(
                    _selectedMaterial!['image_url'],
                    _str(_selectedMaterial!['type']),
                  ),
                ],
                _sp(),
                for (final item in [
                  (_title, 'Título', 1),
                  (_subtitle, 'Subtítulo', 1),
                  (_copy, 'Texto', 4),
                  (_tags, 'Hashtags', 1),
                ]) ...[
                  TextField(
                    controller: item.$1,
                    maxLines: item.$3,
                    maxLength: item.$3 == 4 ? 1200 : 180,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: item.$2,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                const Text(
                  'Não inclua dados pessoais. Texto livre fica apenas nesta sessão. O rascunho salva somente finalidade e referências.',
                ),
              ],
            ),
          );
          final preview = _card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _label('Prévia do destino'),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(_purposes[_purpose]!.$3, color: _accent),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _purposes[_purpose]!.$1,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SelectableText(_preview),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${_preview.length} / ${_purposes[_purpose]!.$2} caracteres',
                  style: TextStyle(
                    color: _preview.length > _purposes[_purpose]!.$2
                        ? Theme.of(context).colorScheme.error
                        : _accent,
                  ),
                ),
                if (_program.isNotEmpty)
                  const Text(
                    'Programa selecionado: prévia somente, atribuição ainda não homologada.',
                  ),
                if (_selectedLink == null)
                  const Text(
                    'Sem link rastreável verificado. Não divulgue até conferir.',
                  ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed:
                      _program.isEmpty &&
                          _validSelection &&
                          _selectedLink != null &&
                          _preview.length <= _purposes[_purpose]!.$2
                      ? () => _clipboard(_preview)
                      : null,
                  icon: const Icon(Icons.copy),
                  label: const Text('Copiar kit manual'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _saving || !_validDraft || _operation != null
                      ? null
                      : _save,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Salvar configuração'),
                ),
                if (_operation != null) ...[
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: _saving ? null : _recover,
                    child: const Text('Consultar recibo'),
                  ),
                  TextButton(
                    onPressed: _saving ? null : _save,
                    child: const Text('Repetir mesma operação'),
                  ),
                ],
                if (_notice.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_notice),
                  ),
                const SizedBox(height: 12),
                const Text(
                  'IA, publicação, disparos, downloads de vídeo não estão ativados neste piloto.',
                ),
              ],
            ),
          );
          return c.maxWidth >= 770
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 6, child: editor),
                    const SizedBox(width: 16),
                    Expanded(flex: 5, child: preview),
                  ],
                )
              : Column(children: [editor, _sp(), preview]);
        },
      ),
      _sp(),
      _draftPanel(),
    ],
  );
  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            for (final h in [100.0, 45.0, 130.0, 130.0]) ...[
              Container(
                height: h,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              const SizedBox(height: 14),
            ],
            const LinearProgressIndicator(),
          ],
        ),
      );
    }
    if (_error) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Não foi possível carregar a central.'),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: _load,
              child: const Text('Tentar novamente'),
            ),
          ],
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: _kit.isNotEmpty
              ? _editor()
              : widget.route == 'materiais'
              ? _materialsView()
              : widget.route == 'links'
              ? _linksView()
              : widget.route == 'produtos'
              ? (_product.isNotEmpty && _selectedProduct != null
                    ? _guideView()
                    : _productView())
              : _hub(),
        ),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.matrix);
  final List<String> matrix;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final scale = (math.min(size.width, size.height) / (matrix.length + 8))
        .floorToDouble();
    final left = (size.width - scale * matrix.length) / 2;
    final top = (size.height - scale * matrix.length) / 2;
    final paint = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var y = 0; y < matrix.length; y++) {
      for (var x = 0; x < matrix.length; x++) {
        if (matrix[y][x] == '1') {
          canvas.drawRect(
            Rect.fromLTWH(left + x * scale, top + y * scale, scale, scale),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) =>
      oldDelegate.matrix != matrix;
}
