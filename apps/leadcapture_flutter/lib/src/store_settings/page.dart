import 'dart:math';
import 'dart:convert';
import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../landing.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import '../storefront/api.dart' show publicPhoto;
import 'api.dart';
import 'freight.dart';
import 'coupons.dart';

const _paper = Color(0xfff4f7f5),
    _forest = Color(0xff164b36),
    _stroke = Color(0xffdce6df),
    _pale = Color(0xffe5f1e8);
const _tabs = ['Identidade', 'Vitrine', 'Pagamentos', 'Frete', 'Cupons'];
const _icons = [
  Icons.palette_outlined,
  Icons.storefront_outlined,
  Icons.credit_card_outlined,
  Icons.local_shipping_outlined,
  Icons.local_offer_outlined,
];
const _paths = ['/loja', '/loja', '/pagamentos', '/frete', '/cupons'];

class StoreSettingsPage extends StatefulWidget {
  const StoreSettingsPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.backend,
    required this.onLogout,
    this.initialTab = 0,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final StoreSettingsBackend backend;
  final Future<void> Function() onLogout;
  final int initialTab;
  @override
  State<StoreSettingsPage> createState() => _StoreSettingsPageState();
}

class _StoreSettingsPageState extends State<StoreSettingsPage> {
  late int tab = widget.initialTab;
  List<BrandChoice> brands = [];
  BrandChoice? brand;
  WorkspaceAccess? access;
  List<JsonMap> stores = [];
  String? storeId, error, notice;
  JsonMap? detail, payment;
  JsonMap identity = {}, prefs = {}, pay = {};
  bool loading = true, saving = false, expired = false;
  int epoch = 0;
  JsonMap? pendingSave;
  String? pendingPath;
  int formVersion = 0;
  final freightKey = GlobalKey<NativeFreightPanelState>();
  bool get ready =>
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access?.modules['catalog'] == true;
  bool get hasStore => storeId != null && detail?['store_id'] == storeId;
  bool get writable => tab == 2
      ? (payment?['mutation_enabled'] == true)
      : (detail?['mutation_enabled'] == true);
  JsonMap get edited => tab == 0
      ? identity
      : tab == 1
      ? prefs
      : pay;
  JsonMap get baseline => tab == 0
      ? object(detail?['identity'])
      : tab == 1
      ? object(detail?['preferences'])
      : {
          for (final m in objects(payment?['methods']))
            'allow_${m['type']}': m['allowed'] == true,
        };
  JsonMap get changes => {
    for (final entry in edited.entries)
      if (baseline[entry.key] != entry.value) entry.key: entry.value,
  };
  bool get dirty => tab < 3 && changes.isNotEmpty;
  @override
  void initState() {
    super.initState();
    _initialize();
  }

  @override
  void dispose() {
    epoch++;
    super.dispose();
  }

  void update(VoidCallback f) {
    if (mounted) setState(f);
  }

  String message(Object e) {
    if (e is ApiFailure) {
      if (e.status == 401) expired = true;
      return e.message;
    }
    return 'Não foi possível carregar as configurações.';
  }

  Future<void> _initialize([BrandChoice? choice]) async {
    final stamp = ++epoch;
    update(() {
      loading = true;
      error = null;
      notice = null;
      expired = false;
      brand = null;
      access = null;
      stores = [];
      storeId = null;
      detail = null;
      payment = null;
      identity = {};
      prefs = {};
      pay = {};
      pendingSave = null;
      pendingPath = null;
      formVersion++;
    });
    try {
      final list = await widget.workspace.brands(widget.session);
      if (!mounted || stamp != epoch) return;
      brands = list.items;
      final b = brands
          .where((e) => e.available && e.id == (choice?.id ?? list.activeId))
          .firstOrNull;
      if (b == null) throw const ApiFailure('Selecione uma organização ativa.');
      if (choice != null) {
        await widget.workspace.activateBrand(widget.session, b.id);
      }
      final rights = await widget.workspace.access(widget.session, b.id);
      if (!mounted || stamp != epoch) return;
      brand = b;
      access = rights;
      if (!ready) {
        throw const ApiFailure('Central indisponível nesta organização.');
      }
      await loadTab(stamp);
    } catch (e) {
      if (stamp == epoch) update(() => error = message(e));
    } finally {
      if (stamp == epoch) update(() => loading = false);
    }
  }

  Future<void> loadTab(int stamp) async {
    if (tab >= 3) return;
    final b = brand!.id;
    if (tab == 2) {
      final r = await widget.backend.get(widget.session, b, '/payments');
      if (!mounted || stamp != epoch) return;
      payment = r;
      pay = {
        for (final m in objects(r['methods']))
          'allow_${m['type']}': m['allowed'] == true,
      };
      formVersion++;
    } else {
      final r = await widget.backend.get(widget.session, b, '/stores');
      if (!mounted || stamp != epoch) return;
      stores = objects(r['stores']);
      if (stores.isEmpty) {
        storeId = null;
        detail = null;
        identity = {};
        prefs = {};
        return;
      }
      if (!stores.any((x) => x['id'] == storeId)) {
        storeId = str(stores.first['id']);
      }
      final d = await widget.backend.get(widget.session, b, '/stores/$storeId');
      if (!mounted || stamp != epoch) return;
      if (d['store_id'] != storeId) {
        throw const ApiFailure('Loja diferente da selecionada.');
      }
      detail = d;
      identity = Map.of(object(d['identity']));
      prefs = Map.of(object(d['preferences']));
      formVersion++;
    }
  }

  Future<void> refresh() async {
    if (saving) return;
    if (dirty || pendingSave != null) {
      if (!await discard()) return;
    }
    final stamp = ++epoch;
    update(() {
      loading = true;
      error = null;
      notice = null;
      pendingSave = null;
      pendingPath = null;
    });
    try {
      if (!ready) {
        await _initialize();
        return;
      }
      await loadTab(stamp);
    } catch (e) {
      if (stamp == epoch) update(() => error = message(e));
    } finally {
      if (stamp == epoch) update(() => loading = false);
    }
  }

  Future<bool> discard() async {
    if (freightKey.currentState?.busy == true) return false;
    if (!dirty &&
        pendingSave == null &&
        freightKey.currentState?.dirty != true) {
      return true;
    }
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Recarregar configurações?'),
            content: Text(
              pendingSave != null
                  ? 'Há uma gravação sem confirmação. Consulte o estado atual antes de uma nova alteração.'
                  : 'As alterações não salvas desta seção serão descartadas.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Continuar editando'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Recarregar'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> selectTab(int next) async {
    if (next == tab || saving || loading || !await discard()) return;
    final stamp = ++epoch;
    update(() {
      tab = next;
      loading = next < 3;
      error = null;
      notice = null;
      pendingSave = null;
      pendingPath = null;
    });
    try {
      await loadTab(stamp);
    } catch (e) {
      if (stamp == epoch) update(() => error = message(e));
    } finally {
      if (stamp == epoch) update(() => loading = false);
    }
  }

  Future<void> selectStore(String? id) async {
    if (id == null || id == storeId || saving || !await discard()) return;
    final stamp = ++epoch;
    update(() {
      storeId = id;
      loading = true;
      error = null;
      notice = null;
      pendingSave = null;
      pendingPath = null;
    });
    try {
      await loadTab(stamp);
    } catch (e) {
      if (stamp == epoch) update(() => error = message(e));
    } finally {
      if (stamp == epoch) update(() => loading = false);
    }
  }

  Future<void> organization() async {
    if (saving || loading || !await discard()) return;
    if (!mounted) return;
    final result = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Organização')),
            for (final b in brands)
              ListTile(
                enabled: b.available,
                onTap: b.available ? () => Navigator.pop(ctx, b) : null,
                leading: const Icon(Icons.business_outlined),
                title: Text(b.name),
                trailing: b.id == brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
              ),
          ],
        ),
      ),
    );
    if (mounted && result != null && result.id != brand?.id) {
      await _initialize(result);
    }
  }

  String operation() => List.generate(
    16,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  Future<void> save() async {
    if (saving || !ready || !writable || !dirty && pendingSave == null) return;
    if (pendingSave == null) {
      final ok =
          await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(
                tab == 0
                    ? 'Salvar identidade?'
                    : tab == 2
                    ? 'Salvar preferências da marca?'
                    : 'Salvar configurações da vitrine?',
              ),
              content: Text(
                tab == 0
                    ? 'Os campos da marca são sincronizados com a organização e a loja selecionada. O endereço público não muda.'
                    : tab == 2
                    ? 'As permissões de pagamento valem para todas as lojas desta marca. Nenhum gateway será conectado ou pagamento aprovado.'
                    : 'As preferências passam a valer na loja selecionada quando o piloto estiver habilitado.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Voltar'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Confirmar alterações'),
                ),
              ],
            ),
          ) ??
          false;
      if (!ok || !mounted) return;
      pendingPath = tab == 2
          ? '/payments'
          : '/stores/$storeId/${tab == 0 ? 'identity' : 'preferences'}';
      pendingSave = {
        'operation_id': operation(),
        'revision': tab == 2
            ? payment!['revision']
            : detail![tab == 0 ? 'identity_revision' : 'preferences_revision'],
        'patch': Map.of(changes),
        'confirm': true,
      };
    }
    update(() {
      saving = true;
      error = null;
      notice = null;
    });
    try {
      final r = await widget.backend.save(
        widget.session,
        brand!.id,
        pendingPath!,
        pendingSave!,
      );
      if (!mounted) return;
      if (tab == 2) {
        payment = r;
        pay = {
          for (final m in objects(r['methods']))
            'allow_${m['type']}': m['allowed'] == true,
        };
      } else {
        if (r['store_id'] != storeId) {
          throw const ApiFailure('Resposta de outra loja.');
        }
        detail = r;
        identity = Map.of(object(r['identity']));
        prefs = Map.of(object(r['preferences']));
        for (final store in stores) {
          if (store['id'] == storeId) store['name'] = identity['store_name'];
        }
      }
      update(() {
        pendingSave = null;
        pendingPath = null;
        notice = 'Configurações salvas e confirmadas.';
        formVersion++;
      });
    } catch (e) {
      if (mounted) {
        update(() {
          error = message(e);
          if (e is ApiFailure && [400, 401, 403, 409].contains(e.status)) {
            pendingSave = null;
            pendingPath = null;
          }
        });
      }
    } finally {
      update(() => saving = false);
    }
  }

  Future<void> path(String p) async {
    if (p == _paths[tab]) return;
    final n = _paths.indexOf(p);
    if (n >= 0) {
      await selectTab(n);
      return;
    }
    if (!await discard() || !mounted) return;
    await openDesktopDestination(
      context,
      path: p,
      currentPath: _paths[tab],
      session: widget.session,
      access: access,
      enabled: ready && !saving,
    );
  }

  Widget card(String title, String subtitle, List<Widget> children) =>
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: _stroke),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -.5,
              ),
            ),
            if (subtitle.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 13, color: muted),
              ),
            ],
            const SizedBox(height: 18),
            ...children,
          ],
        ),
      );
  Widget field(
    JsonMap data,
    String key,
    String label, {
    String? hint,
    int? max,
    int lines = 1,
    TextInputType? keyboard,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      key: ValueKey('$formVersion:$key'),
      initialValue: str(data[key]),
      enabled: !saving && pendingSave == null && writable,
      onChanged: (v) => update(() {
        data[key] = v;
        if (identical(data, identity) && key == 'logo_url') {
          identity.remove('logo_upload');
        }
        if (identical(data, identity) && key == 'cover_image') {
          identity.remove('cover_upload');
        }
      }),
      maxLength: max,
      maxLines: lines,
      keyboardType: keyboard,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        counterText: '',
        filled: true,
        fillColor: const Color(0xfff7f9f7),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _stroke),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _stroke),
        ),
      ),
    ),
  );
  Widget pair(Widget a, Widget b) => LayoutBuilder(
    builder: (ctx, box) => box.maxWidth >= 440
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: a),
              const SizedBox(width: 12),
              Expanded(child: b),
            ],
          )
        : Column(children: [a, b]),
  );
  Widget toggle(
    JsonMap data,
    String key,
    String label,
    String sub, {
    IconData? icon,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Container(
      decoration: BoxDecoration(
        border: Border.all(color: _stroke),
        borderRadius: BorderRadius.circular(14),
      ),
      child: SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        secondary: icon == null ? null : Icon(icon, color: _forest),
        title: Text(
          label,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
        subtitle: Text(sub, style: const TextStyle(fontSize: 12, color: muted)),
        value: data[key] == true,
        onChanged: !writable || saving || pendingSave != null
            ? null
            : (v) => update(() => data[key] = v),
      ),
    ),
  );
  Color parseColor(String key, Color fallback) {
    final x = str(identity[key]);
    return RegExp(r'^#[a-fA-F0-9]{6}$').hasMatch(x)
        ? Color(int.parse('FF${x.substring(1)}', radix: 16))
        : fallback;
  }

  Future<void> pickImage(String key, String field) async {
    if (saving || !writable || pendingSave != null) return;
    final current = epoch, id = storeId;
    try {
      final file = await fs.openFile(
        acceptedTypeGroups: [
          const fs.XTypeGroup(
            label: 'Imagens',
            extensions: ['png', 'jpg', 'jpeg', 'webp'],
            mimeTypes: ['image/png', 'image/jpeg', 'image/webp'],
          ),
        ],
      );
      if (file == null || !mounted || current != epoch || storeId != id) return;
      if (await file.length() > 1572864) {
        throw const ApiFailure('Escolha uma imagem de até 1,5 MB.');
      }
      final bytes = await file.readAsBytes();
      if (bytes.length > 1572864 || bytes.length < 8) {
        throw const ApiFailure('Imagem inválida.');
      }
      if (!mounted || current != epoch || storeId != id) return;
      update(() {
        identity[field] = object(detail?['identity'])[field] ?? '';
        identity[key] = base64Encode(bytes);
        formVersion++;
        error = null;
      });
    } catch (e) {
      if (current == epoch) update(() => error = message(e));
    }
  }

  Widget uploadButton(String key, String field, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: writable && !saving && pendingSave == null
                ? () => pickImage(key, field)
                : null,
            icon: const Icon(Icons.upload_file),
            label: Text(
              identity[key] != null ? 'Imagem selecionada (prévia)' : label,
            ),
          ),
        ),
        if (identity[key] != null)
          IconButton(
            tooltip: 'Remover imagem selecionada',
            onPressed: saving ? null : () => update(() => identity.remove(key)),
            icon: const Icon(Icons.close),
          ),
      ],
    ),
  );
  Widget identityForm() => Column(
    children: [
      card(
        'Identidade da marca',
        'A identidade acompanha a organização e é sincronizada com a loja selecionada.',
        [
          field(identity, 'brand_name', 'Nome da marca', max: 120),
          field(identity, 'store_name', 'Nome público da loja', max: 180),
          field(identity, 'slogan', 'Slogan', max: 255),
          field(identity, 'description', 'Sobre a loja', max: 500, lines: 3),
        ],
      ),
      const SizedBox(height: 14),
      card(
        'Paleta e imagens',
        'Use as cores da marca e imagens públicas já autorizadas.',
        [
          pair(
            field(
              identity,
              'primary_color',
              'Cor principal',
              hint: '#315443',
              max: 7,
            ),
            field(
              identity,
              'secondary_color',
              'Cor secundária',
              hint: '#BDE3CF',
              max: 7,
            ),
          ),
          Row(
            children: [
              for (final key in ['primary_color', 'secondary_color'])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 10, bottom: 12),
                    child: Container(
                      height: 36,
                      decoration: BoxDecoration(
                        color: parseColor(key, _forest),
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          uploadButton('logo_upload', 'logo_url', 'Enviar logotipo'),
          field(
            identity,
            'logo_url',
            'URL pública do logotipo',
            hint: 'https://…',
            max: 2048,
          ),
          uploadButton('cover_upload', 'cover_image', 'Enviar capa'),
          field(
            identity,
            'cover_image',
            'URL pública da capa',
            hint: 'https://…',
            max: 2048,
          ),
          const Text(
            'PNG, JPG ou WebP até 1,5 MB. A imagem é validada e otimizada ao salvar.',
            style: TextStyle(fontSize: 12, color: muted),
          ),
        ],
      ),
      const SizedBox(height: 14),
      card('Contato', 'Número público da marca; não envia nenhuma mensagem.', [
        field(
          identity,
          'whatsapp_phone',
          'WhatsApp comercial',
          max: 40,
          keyboard: TextInputType.phone,
        ),
      ]),
    ],
  );
  Widget preferencesForm() => Column(
    children: [
      card(
        'Funcionamento da vitrine',
        'Permita compras sem alterar o endereço ou publicar uma loja em rascunho.',
        [
          toggle(
            prefs,
            'open',
            'Loja aberta para pedidos',
            'Fechar mantém o catálogo visível e impede novos pedidos no piloto.',
            icon: Icons.storefront_outlined,
          ),
          toggle(
            prefs,
            'announcement_enabled',
            'Faixa de anúncio',
            'Mensagem no topo da vitrine.',
            icon: Icons.campaign_outlined,
          ),
          if (prefs['announcement_enabled'] == true)
            field(prefs, 'announcement_text', 'Texto do anúncio', max: 160),
          toggle(
            prefs,
            'category_carousel',
            'Navegação por categorias',
            'Exibir seleção de categorias na vitrine.',
            icon: Icons.category_outlined,
          ),
          if (prefs['category_carousel'] == true)
            DropdownButtonFormField<String>(
              initialValue:
                  [
                    'round',
                    'circle',
                    'rounded',
                    'square',
                  ].contains(prefs['category_shape'])
                  ? str(prefs['category_shape'])
                  : 'rounded',
              decoration: const InputDecoration(
                labelText: 'Formato de categorias',
              ),
              items: const [
                DropdownMenuItem(value: 'rounded', child: Text('Arredondado')),
                DropdownMenuItem(value: 'circle', child: Text('Circular')),
                DropdownMenuItem(value: 'round', child: Text('Cápsula')),
                DropdownMenuItem(value: 'square', child: Text('Quadrado')),
              ],
              onChanged: !writable || saving
                  ? null
                  : (v) => update(() => prefs['category_shape'] = v),
            ),
        ],
      ),
      const SizedBox(height: 14),
      card(
        'Experiência de compra',
        'Preferências de coleta e instalação por marca.',
        [
          toggle(
            prefs,
            'collect_email',
            'Solicitar e-mail',
            'Se ativo, o checkout nativo exige o e-mail do comprador.',
            icon: Icons.mail_outline,
          ),
          toggle(
            prefs,
            'collect_address',
            'Solicitar endereço no checkout original',
            'Entregas reais sempre exigem endereço de destino.',
            icon: Icons.location_on_outlined,
          ),
          toggle(
            prefs,
            'pwa_enabled',
            'Convite de instalação',
            'Configuração do convite da vitrine original; PWA por marca ainda em homologação.',
            icon: Icons.install_mobile_outlined,
          ),
          if (prefs['pwa_enabled'] == true) ...[
            field(prefs, 'pwa_title', 'Título do convite', max: 80),
            field(prefs, 'pwa_subtitle', 'Descrição', max: 240, lines: 2),
          ],
        ],
      ),
    ],
  );
  Widget paymentForm() {
    final rows = objects(payment?['methods']);
    const meta = {
      'pix': ('Pix', Icons.pix_outlined),
      'card': ('Cartão', Icons.credit_card_outlined),
      'boleto': ('Boleto', Icons.receipt_long_outlined),
      'wallet': (
        'Carteira / dinheiro (legado)',
        Icons.account_balance_wallet_outlined,
      ),
    };
    return Column(
      children: [
        card(
          'Métodos aceitos',
          'Preferência da marca, compartilhada por todas as suas lojas. Não ativa cobranças.',
          [
            for (final m in rows)
              toggle(
                pay,
                'allow_${m['type']}',
                meta[str(m['type'])]?.$1 ?? str(m['type']),
                m['configured'] == false
                    ? 'Método desativado na configuração técnica.'
                    : m['type'] == 'pix' || m['type'] == 'card'
                    ? 'Disponível no piloto somente se também estiver autorizado na loja.'
                    : 'Utiliza o checkout original até homologação.',
                icon: meta[str(m['type'])]?.$2,
              ),
          ],
        ),
        const SizedBox(height: 14),
        card(
          'Regras de parcelamento e tarifas',
          'Configurações técnicas já cadastradas na conta; edição avançada no gestor original.',
          [
            for (final m in rows)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  meta[str(m['type'])]?.$2 ?? Icons.payment,
                  color: _forest,
                ),
                title: Text(meta[str(m['type'])]?.$1 ?? str(m['type'])),
                subtitle: Text(
                  '${m['max_installments']}x • taxa ${m['fee_percentage']}% • juros ${m['interest_percentage']}%',
                ),
                trailing: Text(
                  'R\$ ${((m['fee_cents'] as num? ?? 0) / 100).toStringAsFixed(2).replaceAll('.', ',')}',
                ),
              ),
            const Divider(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Aprovação automática (legado)'),
              subtitle: const Text('Não alterada neste piloto.'),
              trailing: Text(
                payment?['auto_approve_orders'] == true
                    ? 'Configurada'
                    : 'Desativada',
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget img(
    String raw, {
    double? height,
    double? width,
    BoxFit fit = BoxFit.cover,
    IconData fallback = Icons.image_outlined,
    String? upload,
  }) {
    final local = upload == null ? null : identity[upload];
    final privateAsset = RegExp(
      r'^/api/storefront-native/public/brand-assets/[a-f0-9-]{36}$',
    ).hasMatch(raw);
    final url = privateAsset
        ? Uri.parse(apiOrigin)
              .resolve(
                '/api/store-settings-native/assets/${raw.split('/').last}',
              )
              .toString()
        : publicPhoto(raw);
    return Container(
      width: width,
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(color: _pale),
      child: local is String
          ? Image.memory(
              base64Decode(local),
              fit: fit,
              errorBuilder: (_, __, ___) =>
                  Center(child: Icon(fallback, color: _forest)),
            )
          : url == null
          ? Center(child: Icon(fallback, color: _forest, size: 32))
          : Image.network(
              url,
              headers: privateAsset
                  ? {
                      'Authorization': 'Bearer ${widget.session.token}',
                      'x-brand-id': brand!.id,
                    }
                  : null,
              fit: fit,
              errorBuilder: (_, __, ___) =>
                  Center(child: Icon(fallback, color: _forest)),
            ),
    );
  }

  Widget preview() {
    final color = parseColor('primary_color', _forest),
        secondary = parseColor('secondary_color', _pale),
        name = str(
          identity['store_name'],
          str(identity['brand_name'], 'Sua loja'),
        );
    final textColor = color.computeLuminance() > .48
        ? Colors.black
        : Colors.white;
    return card('Prévia da vitrine', 'Veja a identidade antes de salvar.', [
      ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: _stroke),
            borderRadius: BorderRadius.circular(15),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (prefs['announcement_enabled'] == true &&
                  str(prefs['announcement_text']).isNotEmpty)
                Container(
                  width: double.infinity,
                  color: color,
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    str(prefs['announcement_text']),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: img(
                        str(identity['logo_url']),
                        upload: 'logo_upload',
                        height: 40,
                        width: 40,
                        fit: BoxFit.contain,
                        fallback: Icons.storefront_outlined,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        name.isEmpty ? 'Sua loja' : name,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Icon(Icons.shopping_bag_outlined, color: color),
                  ],
                ),
              ),
              img(
                str(identity['cover_image']),
                upload: 'cover_upload',
                height: 128,
                width: double.infinity,
              ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      str(identity['slogan']).isEmpty
                          ? 'Conheça nossa seleção'
                          : str(identity['slogan']),
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: color,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      str(identity['description']).isEmpty
                          ? 'Produtos e serviços da sua marca.'
                          : str(identity['description']),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                    const SizedBox(height: 13),
                    if (prefs['open'] == false)
                      const Text(
                        'Loja fechada para novos pedidos',
                        style: TextStyle(
                          color: Colors.deepOrange,
                          fontSize: 12,
                        ),
                      ),
                    if (prefs['category_carousel'] != false)
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final label in ['Todos', 'Destaques'])
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: label == 'Todos'
                                    ? color
                                    : secondary.withValues(alpha: .18),
                                borderRadius: BorderRadius.circular(
                                  prefs['category_shape'] == 'square' ? 4 : 18,
                                ),
                              ),
                              child: Text(
                                label,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: label == 'Todos' ? textColor : color,
                                ),
                              ),
                            ),
                        ],
                      ),
                    const SizedBox(height: 14),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        'Explorar catálogo',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: textColor,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      if (prefs['pwa_enabled'] != false)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.install_mobile_outlined, color: _forest),
          title: Text(
            str(prefs['pwa_title']).isEmpty
                ? 'Instalar app da loja'
                : str(prefs['pwa_title']),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          subtitle: Text(
            str(prefs['pwa_subtitle']).isEmpty
                ? 'Atalho para a vitrine'
                : str(prefs['pwa_subtitle']),
            style: const TextStyle(fontSize: 12),
          ),
        ),
      Text(
        'Identidade de prévia • nenhuma compra ou instalação é iniciada aqui.',
        style: const TextStyle(fontSize: 11, color: muted),
      ),
    ]);
  }

  Widget paymentPreview() => card(
    'Status da operação',
    'A preferência não comprova conexão nem recebimento.',
    [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _pale,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Row(
          children: [
            Icon(Icons.shield_outlined, color: _forest),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Checkout nativo: piloto de pagamento manual. Sem cobranças online.',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      for (final g in objects(payment?['gateways']))
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.link, color: _forest),
          title: Text(str(g['name'])),
          subtitle: Text(
            g['environment'] == 'sandbox' ? 'Sandbox' : 'Produção cadastrada',
          ),
          trailing: Text(
            g['active'] == true ? 'Ativo' : 'Inativo',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      if (objects(payment?['gateways']).isEmpty)
        const Text(
          'Nenhum gateway cadastrado no escopo desta marca.',
          style: TextStyle(color: muted, fontSize: 13),
        ),
      if (payment?['pix'] != null)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.pix_outlined, color: _forest),
          title: Text('Pix · ${str(object(payment?['pix'])['provider'])}'),
          subtitle: Text(
            object(payment?['pix'])['enabled'] == true
                ? 'Configuração ativa'
                : 'Configuração desativada',
          ),
        ),
      const Divider(),
      TextButton.icon(
        onPressed: () => openExisting(context, '/pagamentos'),
        icon: const Icon(Icons.open_in_new, size: 16),
        label: const Text('Configuração técnica no gestor web'),
      ),
    ],
  );
  Widget section(double width) {
    if (tab == 3) {
      return NativeFreightPanel(
        key: freightKey,
        session: widget.session,
        brandId: brand!.id,
        storeId: storeId,
      );
    }
    if (tab == 4) {
      return NativeCouponPanel(session: widget.session, brandId: brand!.id);
    }
    if (tab < 2 && !hasStore) {
      return card(
        'Nenhuma loja encontrada',
        'Crie ou gerencie sua loja no gestor original.',
        [
          OutlinedButton.icon(
            onPressed: () => openExisting(context, '/loja'),
            icon: const Icon(Icons.open_in_new),
            label: const Text('Abrir gestor original'),
          ),
        ],
      );
    }
    if (tab == 2 && payment == null) return const SizedBox.shrink();
    final form = tab == 0
            ? identityForm()
            : tab == 1
            ? preferencesForm()
            : paymentForm(),
        right = tab == 2 ? paymentPreview() : preview();
    final desktop = width >= 800;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (tab < 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: DropdownButtonFormField<String>(
              key: ValueKey(storeId),
              initialValue: storeId,
              decoration: const InputDecoration(
                labelText: 'Loja selecionada',
                prefixIcon: Icon(Icons.storefront_outlined),
              ),
              items: stores
                  .map(
                    (s) => DropdownMenuItem(
                      value: str(s['id']),
                      child: Text(
                        str(s['name']),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: saving ? null : selectStore,
            ),
          ),
        if (!desktop && tab < 2)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (ctx) => SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: preview(),
                  ),
                ),
              ),
              icon: const Icon(Icons.visibility_outlined, size: 17),
              label: const Text('Ver prévia da loja'),
            ),
          ),
        if (!writable)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: const Color(0xfffff1db),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'Modo de consulta. Edição não habilitada nesta organização.',
              style: TextStyle(fontSize: 13),
            ),
          ),
        if (desktop)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: form),
              const SizedBox(width: 18),
              Expanded(flex: 4, child: right),
            ],
          )
        else ...[
          form,
          const SizedBox(height: 14),
          right,
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: Text(
                pendingSave != null
                    ? 'Gravação não confirmada'
                    : dirty
                    ? 'Alterações não salvas'
                    : 'Configurações atualizadas',
                style: const TextStyle(color: muted, fontSize: 12),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: writable && !saving && (dirty || pendingSave != null)
                  ? save
                  : null,
              icon: Icon(pendingSave != null ? Icons.refresh : Icons.check),
              label: Text(
                saving
                    ? 'Salvando…'
                    : pendingSave != null
                    ? 'Repetir consulta / salvar'
                    : 'Salvar alterações',
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget skeleton() => Column(
    children: [
      for (int i = 0; i < 3; i++)
        Container(
          height: 95,
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
          ),
        ),
    ],
  );
  @override
  Widget build(BuildContext ctx) {
    final compact = MediaQuery.sizeOf(ctx).width < 720;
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
                  Expanded(child: Wordmark(size: compact ? 26 : 30)),

                  Flexible(
                    child: TextButton.icon(
                      onPressed: saving ? null : organization,
                      icon: const Icon(Icons.business_outlined, size: 17),
                      label: Text(
                        brand?.name ?? 'Organização',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Atualizar configurações',
                    onPressed: saving || loading || tab >= 3 ? null : refresh,
                    icon: const Icon(Icons.refresh),
                  ),
                  if (!compact)
                    IconButton(
                      tooltip: 'Sair',
                      onPressed: saving ? null : widget.onLogout,
                      icon: const Icon(Icons.logout),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: DesktopMenuFrame(
                currentPath: _paths[tab],
                access: access,
                enabled: ready && !saving,
                onPath: path,
                child: LayoutBuilder(
                  builder: (ctx, box) {
                    final w = box.maxWidth;
                    return SingleChildScrollView(
                      padding: EdgeInsets.symmetric(
                        horizontal: w < 600 ? 16 : 30,
                        vertical: 24,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1260),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Central da loja',
                                style: TextStyle(
                                  fontSize: w < 600 ? 28 : 36,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -1.4,
                                ),
                              ),
                              const SizedBox(height: 5),
                              const Text(
                                'Identidade, experiência de compra e operação comercial.',
                                style: TextStyle(color: muted),
                              ),
                              const SizedBox(height: 10),
                              OutlinedButton.icon(
                                key: const Key('store-experience-native'),
                                onPressed: ready && !saving && !loading
                                    ? () => path('/loja/experiencia')
                                    : null,
                                icon: const Icon(
                                  Icons.design_services_outlined,
                                ),
                                label: const Text('Experiência da vitrine'),
                              ),
                              const SizedBox(height: 14),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  for (int i = 0; i < _tabs.length; i++)
                                    ChoiceChip(
                                      avatar: Icon(
                                        _icons[i],
                                        size: 17,
                                        color: i == tab
                                            ? Colors.white
                                            : _forest,
                                      ),
                                      label: Text(_tabs[i]),
                                      selected: i == tab,
                                      selectedColor: _forest,
                                      labelStyle: TextStyle(
                                        color: i == tab
                                            ? Colors.white
                                            : _forest,
                                        fontWeight: FontWeight.w700,
                                      ),
                                      showCheckmark: false,
                                      onSelected: ready && !saving && !loading
                                          ? (_) => selectTab(i)
                                          : null,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 20),
                              if (error != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 14),
                                  child: Text(
                                    error!,
                                    style: const TextStyle(
                                      color: Colors.redAccent,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              if (notice != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 14),
                                  child: Text(
                                    notice!,
                                    style: const TextStyle(
                                      color: _forest,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              if (loading)
                                skeleton()
                              else if (!ready)
                                card(
                                  'Organização indisponível',
                                  'Selecione uma organização para continuar.',
                                  [
                                    FilledButton(
                                      onPressed: expired
                                          ? widget.onLogout
                                          : organization,
                                      child: Text(
                                        expired
                                            ? 'Entrar novamente'
                                            : 'Selecionar organização',
                                      ),
                                    ),
                                  ],
                                )
                              else
                                section(w),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            if (ready &&
                tab < 3 &&
                writable &&
                (dirty || pendingSave != null) &&
                MediaQuery.viewInsetsOf(ctx).bottom == 0)
              Container(
                color: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        pendingSave != null
                            ? 'Consultar gravação'
                            : 'Alterações pendentes',
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: saving ? null : save,
                      icon: const Icon(Icons.check, size: 18),
                      label: Text(saving ? 'Salvando…' : 'Salvar agora'),
                    ),
                  ],
                ),
              ),
            if (compact)
              Container(
                color: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    IconButton(
                      tooltip: 'Assistente',
                      onPressed: () => path('/assistente'),
                      icon: const Icon(Icons.smart_toy_outlined),
                    ),
                    IconButton(
                      tooltip: 'Produtos',
                      onPressed: () => path('/produtos'),
                      icon: const Icon(Icons.inventory_2_outlined),
                    ),
                    IconButton(
                      tooltip: 'Pedidos',
                      onPressed: () => path('/pedidos'),
                      icon: const Icon(Icons.receipt_long_outlined),
                    ),
                    IconButton(
                      tooltip: 'Loja',
                      onPressed: () => selectTab(0),
                      icon: const Icon(Icons.storefront, color: _forest),
                    ),
                    IconButton(
                      tooltip: 'Sair',
                      onPressed: saving ? null : widget.onLogout,
                      icon: const Icon(Icons.logout),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
