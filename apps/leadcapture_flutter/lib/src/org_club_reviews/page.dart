import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';

const _paper = Color(0xfff3f6f3),
    _edge = Color(0xffdce6de),
    _deep = Color(0xff164431),
    _soft = Color(0xffe7f2e9);
const _gold = Color(0xffa66b1a);
JsonMap _clone(JsonMap v) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(v)) as Map);
String _date(dynamic v) {
  final d = DateTime.tryParse(str(v))?.toLocal();
  return d == null
      ? '—'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _value(dynamic v) => v == null ? '—' : v.toString().replaceAll('.', ',');
String _id() {
  final r = Random.secure();
  return 'item_${List.generate(12, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
}

class OrgClubReviewsPage extends StatefulWidget {
  const OrgClubReviewsPage({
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
  final VoidCallback onLogout;
  final ClubReviewsBackend? api;
  @override
  State<OrgClubReviewsPage> createState() => _OrgClubReviewsPageState();
}

class _OrgClubReviewsPageState extends State<OrgClubReviewsPage> {
  late final ClubReviewsBackend api = widget.api ?? HttpClubReviewsBackend();
  final search = TextEditingController();
  final List<BrandChoice> choices = [];
  BrandChoice? brand;
  WorkspaceAccess? access;
  ClubSnapshot? club;
  ClubPageData? listing;
  JsonMap? draft;
  String? error, info;
  final Set<String> invalidNumbers = {};
  bool loading = true, listLoading = false, writing = false, dirty = false;
  int _epoch = 0, _listRequest = 0, offset = 0, tab = 0, version = 0;
  late String filter = isReviews ? 'pending' : 'all';
  int editorSection = 0;
  bool get isReviews => widget.toolPath == '/avaliacoes';
  bool get ready =>
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access?.modules['catalog'] == true;
  bool get canEdit =>
      club?.mutationEnabled == true && club?.editable == true && !writing;
  String get title => isReviews ? 'Avaliações' : 'Clube de assinantes';
  @override
  void initState() {
    super.initState();
    initialize();
  }

  @override
  void dispose() {
    ++_epoch;
    ++_listRequest;
    search.dispose();
    super.dispose();
  }

  bool _valid(int e) => mounted && e == _epoch;
  String _msg(Object e) =>
      e is ApiFailure ? e.message : 'Não foi possível confirmar esta operação.';
  void _snack(String v) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(v)));
    }
  }

  Future<void> initialize([BrandChoice? selected]) async {
    final e = ++_epoch;
    ++_listRequest;
    setState(() {
      loading = true;
      listLoading = false;
      brand = null;
      access = null;
      club = null;
      draft = null;
      listing = null;
      error = null;
      info = null;
      dirty = false;
      invalidNumbers.clear();
      version++;
      offset = 0;
      filter = isReviews ? 'pending' : 'all';
      search.clear();
    });
    try {
      final set = await widget.workspace.brands(widget.session);
      if (!_valid(e)) return;
      choices
        ..clear()
        ..addAll(set.items);
      final b = set.items
          .where((x) => x.available && x.id == (selected?.id ?? set.activeId))
          .firstOrNull;
      if (b == null) {
        setState(() => error = 'Selecione uma organização ativa.');
        return;
      }
      if (selected != null) {
        await widget.workspace.activateBrand(widget.session, b.id);
      }
      final a = await widget.workspace.access(widget.session, b.id);
      if (!_valid(e)) return;
      setState(() {
        brand = b;
        access = a;
      });
      if (!ready) {
        setState(() => error = 'Esta organização não tem acesso ao catálogo.');
        return;
      }
      if (isReviews) {
        await loadList();
      } else {
        final result = await api.club(widget.session, b.id);
        if (_valid(e)) {
          setState(() {
            club = result;
            draft = _clone(result.config);
          });
        }
        if (_valid(e) && tab == 1) await loadList();
      }
    } catch (e2) {
      if (_valid(e)) setState(() => error = _msg(e2));
    } finally {
      if (_valid(e)) setState(() => loading = false);
    }
  }

  Future<void> loadList({int? nextOffset}) async {
    if (!ready || writing) return;
    final seq = ++_listRequest,
        e = _epoch,
        b = brand!.id,
        s = filter,
        q = search.text.trim(),
        at = nextOffset ?? offset;
    setState(() {
      listLoading = true;
      error = null;
      listing = null;
    });
    try {
      final data = isReviews
          ? await api.reviews(widget.session, b, s, at, q)
          : await api.members(widget.session, b, s, at, q);
      if (_valid(e) && seq == _listRequest) {
        setState(() {
          offset = at;
          listing = data;
        });
      }
    } catch (ex) {
      if (_valid(e) && seq == _listRequest) setState(() => error = _msg(ex));
    } finally {
      if (_valid(e) && seq == _listRequest) setState(() => listLoading = false);
    }
  }

  Future<bool> confirm(
    String heading,
    String body, {
    String action = 'Confirmar',
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(heading),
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
  Future<bool> canLeave() async {
    if (writing) {
      _snack('Aguarde a confirmação da operação.');
      return false;
    }
    if (!dirty) return true;
    return confirm(
      'Descartar alterações?',
      'As edições no clube ainda não estão salvas.',
      action: 'Descartar',
    );
  }

  Future<void> selectBrand() async {
    if (!await canLeave() || !mounted) return;
    final selected = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Organização ativa')),
            for (final b in choices)
              ListTile(
                leading: const Icon(Icons.business_outlined),
                title: Text(b.name),
                enabled: b.available,
                trailing: b.id == brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                onTap: b.available ? () => Navigator.pop(c, b) : null,
              ),
          ],
        ),
      ),
    );
    if (mounted && selected != null && selected.id != brand?.id) {
      await initialize(selected);
    }
  }

  Future<void> navigate(String path) async {
    await openDesktopDestination(
      context,
      path: path,
      currentPath: widget.toolPath,
      session: widget.session,
      access: access,
      enabled: ready && !writing,
      confirmLeave: () async => await canLeave() && mounted,
    );
  }

  Future<void> refresh() async {
    if (!await canLeave() || !mounted) return;
    await initialize();
  }

  dynamic getAt(String path) {
    dynamic v = draft;
    for (final p in path.split('.')) {
      if (v is! Map) return null;
      v = v[p];
    }
    return v;
  }

  void setAt(String path, dynamic next) {
    if (draft == null || !canEdit) return;
    final parts = path.split('.');
    dynamic node = draft;
    for (final p in parts.take(parts.length - 1)) {
      node = node[p];
    }
    setState(() {
      node[parts.last] = next;
      dirty = true;
      info = null;
    });
  }

  Future<void> save() async {
    if (!canEdit || !dirty || draft == null) return;
    if (invalidNumbers.isNotEmpty || str(draft!['name']).trim().isEmpty) {
      _snack('Revise os campos obrigatórios e os valores numéricos.');
      return;
    }
    final payload = _clone(draft!),
        expected = club!.revision,
        b = brand!.id,
        e = _epoch;
    final approved = await confirm(
      'Aplicar configuração do clube?',
      'Esta alteração atualiza as regras do catálogo para ${brand!.name}. Não realiza envio, cobrança nem repasse automático.',
      action: 'Aplicar configuração',
    );
    if (!approved || !_valid(e)) return;
    setState(() {
      writing = true;
      error = null;
    });
    try {
      final saved = await api.saveClub(widget.session, b, expected, payload);
      if (_valid(e)) {
        setState(() {
          club = saved;
          draft = _clone(saved.config);
          dirty = false;
          invalidNumbers.clear();
          version++;
          info = 'Configuração confirmada pelo servidor.';
        });
      }
    } catch (ex) {
      if (_valid(e)) setState(() => error = _msg(ex));
    } finally {
      if (_valid(e)) setState(() => writing = false);
    }
  }

  Future<void> changeStatus(JsonMap row, String next) async {
    if (listing?.mutationEnabled != true || writing) return;
    final target =
        (isReviews ? reviewStatusLabel : memberStatusLabel)[next] ?? next;
    final e = _epoch, b = brand!.id;
    if (!await confirm(
          isReviews ? 'Confirmar moderação?' : 'Alterar situação do membro?',
          isReviews
              ? 'A avaliação passará para “$target”. Só avaliações aprovadas aparecem no catálogo.'
              : 'O membro passará para “$target”. Esta ação não emite cobranças, mensagens ou repasses.',
          action: 'Confirmar status',
        ) ||
        !_valid(e)) {
      return;
    }
    setState(() {
      writing = true;
      error = null;
    });
    try {
      if (isReviews) {
        await api.moderate(widget.session, b, row, next);
      } else {
        await api.changeMember(widget.session, b, row, next);
      }
      if (_valid(e)) {
        _snack('Situação confirmada.');
        setState(() => writing = false);
        await loadList(nextOffset: offset);
        if (!isReviews) {
          final fresh = await api.club(widget.session, b);
          if (_valid(e)) {
            setState(() {
              if (!dirty) {
                club = fresh;
                draft = _clone(fresh.config);
                version++;
              }
            });
          }
        }
      }
    } catch (ex) {
      if (_valid(e)) {
        setState(() {
          error = _msg(ex);
          listing = null;
        });
      }
    } finally {
      if (_valid(e)) setState(() => writing = false);
    }
  }

  Widget panel(
    List<Widget> children, {
    EdgeInsets padding = const EdgeInsets.all(20),
  }) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _edge),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );
  Widget section(
    String head,
    String subtitle,
    IconData icon,
    List<Widget> children,
  ) => panel([
    Row(
      children: [
        Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: _soft,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: emerald, size: 20),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                head,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 12, color: muted),
              ),
            ],
          ),
        ),
      ],
    ),
    const SizedBox(height: 18),
    ...children,
  ]);
  Widget field(String path, String label, {int lines = 1, int max = 500}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
          key: ValueKey('club-$version-$path'),
          initialValue: str(getAt(path)),
          enabled: canEdit,
          maxLength: max,
          maxLines: lines,
          decoration: InputDecoration(labelText: label, counterText: ''),
          onChanged: (v) => setAt(path, v),
        ),
      );
  Widget numField(
    String path,
    String label, {
    required num max,
    bool nullable = true,
    bool integer = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        key: ValueKey('club-$version-$path'),
        initialValue: getAt(path) == null ? '' : _value(getAt(path)),
        enabled: canEdit,
        keyboardType: TextInputType.numberWithOptions(decimal: !integer),
        decoration: InputDecoration(
          labelText: label,
          errorText: invalidNumbers.contains(path) ? 'Valor inválido' : null,
        ),
        onChanged: (v) {
          final cleaned = v.trim().replaceAll(',', '.'),
              n = num.tryParse(cleaned);
          final valid = cleaned.isEmpty
              ? nullable
              : n != null &&
                    n.isFinite &&
                    n >= 0 &&
                    n <= max &&
                    (integer
                        ? n % 1 == 0
                        : (n * 100 - (n * 100).round()).abs() < 0.0000001);
          setState(() {
            if (valid) {
              invalidNumbers.remove(path);
            } else {
              invalidNumbers.add(path);
            }
            dirty = true;
          });
          if (valid) {
            setAt(
              path,
              cleaned.isEmpty
                  ? null
                  : integer
                  ? n!.toInt()
                  : n,
            );
          }
        },
      ),
    );
  }

  Widget toggle(String path, String label, [String? sub]) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(
      label,
      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
    ),
    subtitle: sub == null
        ? null
        : Text(sub, style: const TextStyle(fontSize: 12, color: muted)),
    value: getAt(path) == true,
    activeThumbColor: emerald,
    onChanged: canEdit ? (v) => setAt(path, v) : null,
  );
  Widget dropdown(
    String path,
    String label,
    Map<String, String> items, {
    bool nullable = false,
  }) {
    final v = getAt(path)?.toString() ?? 'none-value';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DropdownButtonFormField<String>(
        key: ValueKey('club-$version-$path'),
        initialValue: items.containsKey(v) ? v : null,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: items.entries
            .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
            .toList(),
        onChanged: !canEdit
            ? null
            : (v) => setAt(path, nullable && v == 'none-value' ? null : v),
      ),
    );
  }

  Widget metrics(Map<String, dynamic> stats, Map<String, String> labels) =>
      LayoutBuilder(
        builder: (context, c) {
          final compact = c.maxWidth < 600,
              count = c.maxWidth < 330 ? 2 : 4,
              gap = compact ? 8.0 : 12.0;
          final width = (c.maxWidth - gap * (count - 1)) / count;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final e in labels.entries)
                SizedBox(
                  width: width,
                  child: Container(
                    height: compact ? 82 : null,
                    padding: EdgeInsets.all(compact ? 8 : 14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(compact ? 13 : 20),
                      border: Border.all(color: _edge),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          height: compact ? 26 : null,
                          child: Text(
                            compact
                                ? (e.key == 'with_affiliate'
                                      ? 'Indicações'
                                      : e.key == 'joined_7d'
                                      ? 'Novos · 7d'
                                      : e.value)
                                : e.value,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: muted,
                              fontSize: compact ? 10 : 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        SizedBox(height: compact ? 2 : 6),
                        Text(
                          stats[e.key]?.toString() ?? '—',
                          style: TextStyle(
                            color: _deep,
                            fontSize: compact ? 22 : 26,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      );
  Widget items(String path, String empty) {
    final rows = List<JsonMap>.from(objects(getAt(path)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (rows.isEmpty) Text(empty, style: const TextStyle(color: muted)),
        for (final item in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _paper,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.check_circle_outline,
                        color: emerald,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Item',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remover item',
                        onPressed: canEdit
                            ? () => setAt(
                                path,
                                rows
                                    .where((r) => r['id'] != item['id'])
                                    .toList(),
                              )
                            : null,
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                  TextFormField(
                    key: ValueKey('$version-${item['id']}-title'),
                    initialValue: str(item['title']),
                    enabled: canEdit,
                    maxLength: 180,
                    decoration: const InputDecoration(
                      labelText: 'Título',
                      counterText: '',
                    ),
                    onChanged: (v) => setAt(
                      path,
                      rows
                          .map(
                            (r) =>
                                r['id'] == item['id'] ? {...r, 'title': v} : r,
                          )
                          .toList(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: ValueKey('$version-${item['id']}-description'),
                    initialValue: str(item['description']),
                    enabled: canEdit,
                    maxLength: 800,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Descrição',
                      counterText: '',
                    ),
                    onChanged: (v) => setAt(
                      path,
                      rows
                          .map(
                            (r) => r['id'] == item['id']
                                ? {...r, 'description': v}
                                : r,
                          )
                          .toList(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        OutlinedButton.icon(
          onPressed: canEdit && rows.length < 30
              ? () => setAt(path, [
                  ...rows,
                  {'id': _id(), 'title': '', 'description': ''},
                ])
              : null,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Adicionar item'),
        ),
      ],
    );
  }

  Widget editor() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final e in [
              'Identidade',
              'Benefícios',
              'Frequência',
              'Cadastro',
            ].asMap().entries)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(e.value),
                  selected: editorSection == e.key,
                  onSelected: writing
                      ? null
                      : (_) => setState(() => editorSection = e.key),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      if (editorSection == 0) ...[
        section(
          'Identidade',
          'Nome e apresentação no catálogo',
          Icons.workspace_premium_outlined,
          [
            toggle(
              'enabled',
              'Clube ativo',
              'Disponibilidade no catálogo após aplicar.',
            ),
            field('name', 'Nome do clube', max: 120),
            field('tagline', 'Tagline', max: 255),
            field('description', 'Descrição', lines: 3, max: 3000),
          ],
        ),
        const SizedBox(height: 14),
        section(
          'Banner do catálogo',
          'Mensagem, chamada e destaque',
          Icons.storefront_outlined,
          [
            field('banner.title', 'Título', max: 180),
            field('banner.subtitle', 'Subtítulo', lines: 2, max: 300),
            field('banner.cta_label', 'Botão', max: 60),
            field('banner.highlight', 'Destaque', max: 60),
          ],
        ),
      ],
      if (editorSection == 1) ...[
        section(
          'Vantagens',
          'Benefícios em cada compra',
          Icons.redeem_outlined,
          [items('benefits', 'Nenhum benefício.')],
        ),
        const SizedBox(height: 14),
        section(
          'Desconto no checkout',
          'Somente para membros elegíveis',
          Icons.percent,
          [
            toggle('discount.enabled', 'Desconto automático'),
            dropdown('discount.type', 'Tipo', {
              'percentage': 'Percentual (%)',
              'fixed': 'Valor fixo (R\$)',
            }),
            numField(
              'discount.value',
              'Valor do desconto',
              max: getAt('discount.type') == 'percentage' ? 100 : 1000000,
              nullable: false,
            ),
            numField(
              'discount.min_subtotal',
              'Subtotal mínimo (R\$)',
              max: 1000000,
            ),
            numField('discount.max_cap', 'Teto (R\$)', max: 1000000),
          ],
        ),
        const SizedBox(height: 14),
        section(
          'Frete especial',
          'Regras para membros',
          Icons.local_shipping_outlined,
          [
            toggle('shipping.free_shipping', 'Frete grátis'),
            numField(
              'shipping.free_shipping_above',
              'Frete grátis acima de (R\$)',
              max: 1000000,
            ),
            dropdown('shipping.discount_type', 'Desconto no frete', {
              'none-value': 'Nenhum',
              'percentage': 'Percentual (%)',
              'fixed': 'Fixo (R\$)',
              'free': 'Sempre grátis',
            }, nullable: true),
            numField(
              'shipping.discount_value',
              'Valor do desconto',
              max: getAt('shipping.discount_type') == 'percentage'
                  ? 100
                  : 1000000,
            ),
            field('shipping.note', 'Nota de entrega', lines: 2),
          ],
        ),
      ],
      if (editorSection == 2) ...[
        section(
          'Frequência e mensalidade',
          'Condições configuradas, não uma cobrança executada',
          Icons.event_repeat,
          [
            dropdown('frequency.billing', 'Renovação', {
              'none': 'Sem cobrança periódica',
              'monthly': 'Mensal',
              'quarterly': 'Trimestral',
              'yearly': 'Anual',
            }),
            numField(
              'frequency.membership_fee',
              'Mensalidade (R\$)',
              max: 1000000,
            ),
            numField(
              'frequency.renewal_reminder_days',
              'Lembrete (dias)',
              max: 90,
              nullable: false,
              integer: true,
            ),
            field('frequency.label', 'Rótulo para cliente', max: 180),
          ],
        ),
        const SizedBox(height: 14),
        section(
          'Garantias',
          'Compromissos com membros',
          Icons.verified_user_outlined,
          [items('guarantees', 'Sem garantias adicionais.')],
        ),
        const SizedBox(height: 14),
        section(
          'Condições especiais',
          'Privilégios definidos pelo clube',
          Icons.inventory_2_outlined,
          [items('special_conditions', 'Sem condições adicionais.')],
        ),
      ],
      if (editorSection == 3) ...[
        section(
          'Afiliados e comissões',
          'Atribuição de indicações, sem executar pagamentos',
          Icons.handshake_outlined,
          [
            toggle(
              'affiliate.track_referral',
              'Registrar afiliado no cadastro',
            ),
            toggle('affiliate.attribute_lifetime', 'Atribuição vitalícia'),
            numField(
              'affiliate.commission_boost_pct',
              'Bônus (pontos percentuais)',
              max: 50,
            ),
            field('affiliate.note', 'Nota interna', lines: 3),
          ],
        ),
        const SizedBox(height: 14),
        section(
          'Cadastro',
          'Campos obrigatórios para adesão',
          Icons.person_add_alt,
          [
            toggle('form_fields.require_email', 'E-mail obrigatório'),
            toggle('form_fields.require_cpf', 'CPF obrigatório'),
            toggle('form_fields.require_address', 'Endereço obrigatório'),
          ],
        ),
      ],
      if (canEdit) ...[
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const Key('club-save'),
            onPressed: dirty ? save : null,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Aplicar configuração'),
          ),
        ),
      ],
    ],
  );
  Widget preview() => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: _deep,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.visibility_outlined, color: Colors.white70),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'PRÉVIA DO CATÁLOGO',
                style: TextStyle(
                  fontSize: 10,
                  color: Colors.white70,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1,
                ),
              ),
            ),
            Chip(
              label: Text(getAt('enabled') == true ? 'Ativo' : 'Inativo'),
              labelStyle: const TextStyle(fontSize: 11),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text(
          str(getAt('banner.highlight')),
          style: const TextStyle(
            color: Color(0xffe6c58a),
            fontWeight: FontWeight.w700,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          str(getAt('banner.title')),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 23,
            fontWeight: FontWeight.w800,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          str(getAt('banner.subtitle')),
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
        const SizedBox(height: 15),
        if (getAt('discount.enabled') == true)
          Text(
            getAt('discount.type') == 'percentage'
                ? '${_value(getAt('discount.value'))}% de desconto'
                : 'R\$ ${_value(getAt('discount.value'))} de desconto',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
        for (final b in objects(getAt('benefits')).take(4))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.check_circle_outline,
                  color: Color(0xffb3d8bc),
                  size: 17,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    str(b['title']),
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 18),
        Container(
          width: double.infinity,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            str(getAt('banner.cta_label')),
            style: const TextStyle(color: _deep, fontWeight: FontWeight.w800),
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Prévia local • não abre formulário público',
          style: TextStyle(color: Colors.white70, fontSize: 10),
        ),
      ],
    ),
  );
  Widget clubBody() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (club != null)
        metrics(club!.stats, {
          'total': 'Membros',
          'active': 'Ativos',
          'with_affiliate': 'Com indicação',
          'joined_7d': 'Novos · 7 dias',
        }),
      const SizedBox(height: 14),
      if (club != null && !club!.mutationEnabled)
        notice(
          'Consulta liberada. Alterações dependem da habilitação deste piloto.',
        ),
      if (club != null && !club!.editable)
        notice('Regras históricas requerem revisão antes de editar.'),
      if (tab == 0 && draft != null)
        LayoutBuilder(
          builder: (c, b) => b.maxWidth >= 740
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 6, child: editor()),
                    const SizedBox(width: 18),
                    Expanded(flex: 4, child: preview()),
                  ],
                )
              : Column(
                  children: [preview(), const SizedBox(height: 14), editor()],
                ),
        ),
      if (tab == 1) listBody(),
    ],
  );
  Widget notice(String text) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: const Color(0xfffbf4e7),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline, color: _gold, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: Color(0xff775519), fontSize: 12),
          ),
        ),
      ],
    ),
  );
  Widget statusPill(String label, String status) {
    final good = ['approved', 'active'].contains(status),
        warning = ['pending', 'paused'].contains(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: good
            ? _soft
            : warning
            ? const Color(0xfffaedd9)
            : const Color(0xfff1f1f1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: good
              ? emerald
              : warning
              ? _gold
              : muted,
          fontWeight: FontWeight.w700,
          fontSize: 11,
        ),
      ),
    );
  }

  Widget reviewCard(JsonMap row) {
    final s = str(row['status']), rating = row['rating'] as int;
    return panel([
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    for (int i = 1; i <= 5; i++)
                      Icon(
                        i <= rating ? Icons.star : Icons.star_outline,
                        color: i <= rating ? _gold : const Color(0xffc9cfcb),
                        size: 17,
                      ),
                    const SizedBox(width: 8),
                    Text(
                      '$rating,0',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  str(row['customer_name']),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  str(row['product_name']),
                  style: const TextStyle(fontSize: 12, color: muted),
                ),
              ],
            ),
          ),
          statusPill(reviewStatusLabel[s] ?? s, s),
        ],
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 10,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            _date(row['created_at']),
            style: const TextStyle(fontSize: 11, color: muted),
          ),
          if (row['verified_purchase'] == true)
            const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.verified_outlined, size: 15, color: emerald),
                SizedBox(width: 4),
                Text(
                  'Verificação registrada',
                  style: TextStyle(
                    fontSize: 11,
                    color: emerald,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
        ],
      ),
      const SizedBox(height: 14),
      Text(
        row['comment'] == null || str(row['comment']).isEmpty
            ? 'Sem comentário.'
            : str(row['comment']),
        style: const TextStyle(height: 1.45, fontSize: 14),
      ),
      if (listing?.mutationEnabled == true) ...[
        const Divider(height: 25),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (s != 'approved')
              FilledButton.icon(
                onPressed: writing ? null : () => changeStatus(row, 'approved'),
                icon: const Icon(Icons.thumb_up_outlined, size: 16),
                label: const Text('Aprovar'),
              ),
            if (s != 'rejected')
              OutlinedButton.icon(
                onPressed: writing ? null : () => changeStatus(row, 'rejected'),
                icon: const Icon(Icons.thumb_down_outlined, size: 16),
                label: const Text('Rejeitar'),
              ),
            if (s != 'pending')
              TextButton(
                onPressed: writing ? null : () => changeStatus(row, 'pending'),
                child: const Text('Reabrir'),
              ),
          ],
        ),
      ],
    ]);
  }

  Widget memberCard(JsonMap r) {
    final s = str(r['status']);
    return panel([
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: _soft,
              borderRadius: BorderRadius.circular(15),
            ),
            child: const Icon(Icons.person_outline, color: emerald),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  str(r['name']),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
                Text(
                  [r['phone'], r['email']].where((e) => e != null).join(' · '),
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ),
          ),
          statusPill(memberStatusLabel[s] ?? s, s),
        ],
      ),
      const SizedBox(height: 12),
      Text(
        'Entrada: ${_date(r['joined_at'])} · ${str(r['source'], 'origem não registrada')}',
        style: const TextStyle(fontSize: 12, color: muted),
      ),
      const SizedBox(height: 5),
      Text(
        r['affiliate_name'] != null
            ? 'Indicado por ${r['affiliate_name']}'
            : r['affiliate_recorded'] == true
            ? 'Indicação registrada sem identidade confirmada'
            : 'Sem indicação registrada',
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
      if (listing?.mutationEnabled == true) ...[
        const Divider(height: 25),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (s != 'active')
              FilledButton(
                onPressed: writing ? null : () => changeStatus(r, 'active'),
                child: const Text('Reativar'),
              ),
            if (s != 'paused')
              OutlinedButton(
                onPressed: writing ? null : () => changeStatus(r, 'paused'),
                child: const Text('Pausar'),
              ),
            if (s != 'cancelled')
              TextButton(
                onPressed: writing ? null : () => changeStatus(r, 'cancelled'),
                child: const Text('Cancelar adesão'),
              ),
          ],
        ),
      ],
    ]);
  }

  Widget listBody() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (isReviews && listing != null) ...[
        metrics(listing!.stats, {
          'total': 'Avaliações',
          'pending': 'Pendentes',
          'approved': 'Aprovadas',
          'rejected': 'Rejeitadas',
        }),
        const SizedBox(height: 14),
      ],
      if (isReviews && listing?.stats['average'] != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(
            'Nota média das aprovadas: ${(listing!.stats['average'] as num).toStringAsFixed(2).replaceAll('.', ',')} / 5',
            style: const TextStyle(color: _deep, fontWeight: FontWeight.w800),
          ),
        ),
      if (listing != null && !listing!.mutationEnabled && isReviews)
        notice(
          'Consulta liberada. Moderação depende da habilitação deste piloto.',
        ),
      panel([
        TextField(
          controller: search,
          enabled: !writing,
          textInputAction: TextInputAction.search,
          maxLength: 100,
          onSubmitted: (_) => loadList(nextOffset: 0),
          decoration: InputDecoration(
            labelText: isReviews ? 'Buscar avaliação' : 'Buscar membro',
            counterText: '',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: IconButton(
              tooltip: 'Buscar',
              onPressed: writing ? null : () => loadList(nextOffset: 0),
              icon: const Icon(Icons.arrow_forward),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final e
                  in (isReviews ? reviewStatuses : memberStatuses).entries)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    key: ValueKey('filter-${e.key}'),
                    label: Text(e.value),
                    selected: filter == e.key,
                    onSelected: writing
                        ? null
                        : (_) {
                            setState(() => filter = e.key);
                            loadList(nextOffset: 0);
                          },
                  ),
                ),
            ],
          ),
        ),
      ]),
      const SizedBox(height: 14),
      if (listLoading) skeleton(),
      if (!listLoading && listing != null && listing!.rows.isEmpty)
        panel([
          const Icon(Icons.inbox_outlined, color: muted, size: 32),
          const SizedBox(height: 8),
          Text(
            isReviews
                ? 'Nenhuma avaliação neste filtro'
                : 'Nenhum membro encontrado',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          const Text(
            'Mude os filtros ou atualize a consulta.',
            style: TextStyle(color: muted),
          ),
        ]),
      if (listing != null && listing!.rows.isNotEmpty)
        LayoutBuilder(
          builder: (context, b) {
            final two = b.maxWidth >= 1000,
                width = two ? (b.maxWidth - 14) / 2 : b.maxWidth;
            return Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                for (final r in listing!.rows)
                  SizedBox(
                    width: width,
                    child: isReviews ? reviewCard(r) : memberCard(r),
                  ),
              ],
            );
          },
        ),
      if (listing != null && (offset > 0 || listing!.more))
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              OutlinedButton.icon(
                onPressed: offset == 0 || writing
                    ? null
                    : () => loadList(nextOffset: max(0, offset - 50)),
                icon: const Icon(Icons.chevron_left),
                label: const Text('Anterior'),
              ),
              Text(
                'Página ${offset ~/ 50 + 1}',
                style: const TextStyle(color: muted),
              ),
              OutlinedButton(
                onPressed: listing!.more && !writing
                    ? () => loadList(nextOffset: offset + 50)
                    : null,
                child: const Text('Próxima'),
              ),
            ],
          ),
        ),
    ],
  );
  Widget skeleton() => Column(
    children: [
      for (var i = 0; i < 3; i++)
        Container(
          height: 90,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: const Color(0xffe7ebe7),
            borderRadius: BorderRadius.circular(16),
          ),
        ),
    ],
  );
  Widget top() => Container(
    color: Colors.white,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Voltar',
          onPressed: () async {
            if (await canLeave() && mounted) {
              Navigator.of(
                context,
              ).pushReplacementNamed('/assistente', arguments: widget.session);
            }
          },
          icon: const Icon(Icons.arrow_back),
        ),
        Icon(
          isReviews ? Icons.reviews_outlined : Icons.workspace_premium_outlined,
          color: emerald,
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (MediaQuery.sizeOf(context).width < 600)
          IconButton(
            tooltip: brand?.name ?? 'Organização',
            onPressed: choices.isEmpty || writing ? null : selectBrand,
            icon: const Icon(Icons.business_outlined),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: TextButton.icon(
              onPressed: choices.isEmpty || writing ? null : selectBrand,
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
          onPressed: writing ? null : refresh,
          icon: const Icon(Icons.refresh),
        ),
        if (MediaQuery.sizeOf(context).width >= 720)
          IconButton(
            tooltip: 'Sair',
            onPressed: () async {
              if (await canLeave()) widget.onLogout();
            },
            icon: const Icon(Icons.logout),
          ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !dirty && !writing,
    onPopInvokedWithResult: (didPop, _) async {
      if (!didPop && await canLeave() && context.mounted) {
        setState(() => dirty = false);
        Navigator.of(
          context,
        ).pushReplacementNamed('/assistente', arguments: widget.session);
      }
    },
    child: Scaffold(
      backgroundColor: _paper,
      bottomNavigationBar:
          !isReviews &&
              tab == 0 &&
              dirty &&
              canEdit &&
              MediaQuery.sizeOf(context).width < 600
          ? SafeArea(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(12),
                child: FilledButton.icon(
                  key: const Key('club-save-sticky'),
                  onPressed: save,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Aplicar configuração'),
                ),
              ),
            )
          : null,
      body: SafeArea(
        child: Column(
          children: [
            top(),
            const Divider(height: 1),
            Expanded(
              child: DesktopMenuFrame(
                currentPath: widget.toolPath,
                access: access,
                enabled: ready && !writing,
                onPath: navigate,
                child: LayoutBuilder(
                  builder: (context, b) {
                    final compact = b.maxWidth < 600;
                    return SingleChildScrollView(
                      key: const Key('club-review-scroll'),
                      padding: EdgeInsets.all(compact ? 16 : 26),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1200),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isReviews
                                    ? 'Reputação e confiança'
                                    : 'Fidelização de clientes',
                                style: TextStyle(
                                  color: _deep,
                                  fontSize: compact ? 24 : 31,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.7,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                isReviews
                                    ? 'Modere avaliações reais e mantenha o catálogo confiável.'
                                    : 'Configure benefícios e acompanhe as adesões de sua organização.',
                                style: const TextStyle(
                                  color: muted,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 18),
                              if (error != null) notice(error!),
                              if (info != null)
                                Container(
                                  margin: const EdgeInsets.only(bottom: 14),
                                  child: Text(
                                    info!,
                                    style: const TextStyle(
                                      color: emerald,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              if (loading)
                                skeleton()
                              else if (!ready)
                                panel([
                                  const Text(
                                    'Acesso não confirmado',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  OutlinedButton(
                                    onPressed: refresh,
                                    child: const Text('Tentar novamente'),
                                  ),
                                ])
                              else if (isReviews)
                                listBody()
                              else ...[
                                Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    border: Border.all(color: _edge),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Row(
                                    children: [
                                      for (final e in [
                                        'Configuração',
                                        'Membros',
                                      ].asMap().entries)
                                        Expanded(
                                          child: InkWell(
                                            key: ValueKey('club-tab-${e.key}'),
                                            onTap: writing
                                                ? null
                                                : () {
                                                    setState(() => tab = e.key);
                                                    if (tab == 1) {
                                                      loadList(nextOffset: 0);
                                                    }
                                                  },
                                            child: Container(
                                              alignment: Alignment.center,
                                              padding: const EdgeInsets.all(12),
                                              decoration: BoxDecoration(
                                                color: tab == e.key
                                                    ? _soft
                                                    : Colors.white,
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                              child: Text(
                                                e.value,
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  color: tab == e.key
                                                      ? emerald
                                                      : muted,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 16),
                                if (club != null)
                                  clubBody()
                                else
                                  panel([
                                    const Text('Configuração indisponível'),
                                    OutlinedButton(
                                      onPressed: refresh,
                                      child: const Text('Atualizar'),
                                    ),
                                  ]),
                              ],
                            ],
                          ),
                        ),
                      ),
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
}
