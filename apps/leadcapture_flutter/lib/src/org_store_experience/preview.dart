import 'package:flutter/material.dart';
import '../workspace/api.dart' show JsonMap;
import 'api.dart';

const _green = Color(0xff1d684f),
    _quiet = Color(0xff65736b),
    _paper = Color(0xfff1f4ef);
Color experienceColor(dynamic raw, [Color fallback = _green]) {
  final s = exText(raw).replaceFirst('#', '');
  final n = int.tryParse(s, radix: 16);
  if (n == null) return fallback;
  if (s.length == 6) return Color(0xff000000 | n);
  if (s.length == 8) return Color(((n & 0xff) << 24) | (n >> 8));
  if (s.length == 3) {
    final v = s.split('').map((x) => x + x).join();
    return Color(0xff000000 | int.parse(v, radix: 16));
  }
  return fallback;
}

class ExperiencePreview extends StatelessWidget {
  const ExperiencePreview({
    super.key,
    required this.doc,
    required this.identity,
    required this.tab,
    required this.clients,
    this.productPage = false,
    this.onSurface,
  });
  final JsonMap doc, identity;
  final int tab;
  final List<JsonMap> clients;
  final bool productPage;
  final ValueChanged<bool>? onSurface;
  Widget _label(String value) => Text(
    value,
    style: const TextStyle(
      fontSize: 11,
      color: _quiet,
      fontWeight: FontWeight.w600,
    ),
  );
  Widget _panel(Widget child) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xffdce5dd)),
    ),
    child: child,
  );
  Color get primary => experienceColor(identity['primary_color']);
  String get brand => exText(identity['brand_name'], 'Sua loja');
  Widget _fab(JsonMap wa, JsonMap b) {
    final p = exText(b['color_preset']);
    late Color bg, fg, edge;
    switch (p) {
      case 'brand':
        bg = primary;
        fg = Colors.white;
        edge = bg;
        break;
      case 'dark':
        bg = const Color(0xff0f172a);
        fg = Colors.white;
        edge = bg;
        break;
      case 'soft':
        bg = const Color(0xffecfdf5);
        fg = const Color(0xff047857);
        edge = const Color(0xffa7f3d0);
        break;
      case 'outline':
        bg = Colors.white;
        fg = const Color(0xff128c7e);
        edge = const Color(0xff25d366);
        break;
      case 'custom':
        bg = experienceColor(b['bg_color']);
        fg = experienceColor(b['text_color'], Colors.white);
        edge = experienceColor(b['border_color'], bg);
        break;
      default:
        bg = const Color(0xff25d366);
        fg = Colors.white;
        edge = bg;
    }
    final height = switch (b['size']) {
      'sm' => 40.0,
      'lg' => 56.0,
      _ => 48.0,
    };
    final icon = b['content'] != 'text',
        label = b['content'] != 'icon' && b['shape'] != 'circle',
        circle = !label && b['shape'] != 'rounded';
    final shadows = b['effect'] == 'none'
        ? <BoxShadow>[]
        : [
            BoxShadow(
              color: bg.withAlpha(90),
              blurRadius: b['effect'] == 'glow' ? 15 : 8,
              spreadRadius: b['effect'] == 'glow' || b['effect'] == 'pulse'
                  ? 4
                  : 0,
              offset: const Offset(0, 3),
            ),
          ];
    return Container(
      height: height,
      width: circle ? height : null,
      constraints: const BoxConstraints(maxWidth: 210),
      padding: EdgeInsets.symmetric(horizontal: circle ? 0 : 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(b['shape'] == 'rounded' ? 12 : 99),
        border: Border.all(color: edge),
        boxShadow: shadows,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon) Icon(Icons.chat_outlined, color: fg, size: 20),
          if (icon && label) const SizedBox(width: 6),
          if (label)
            Flexible(
              child: Text(
                exText(b['label']),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
                  fontWeight: FontWeight.w700,
                  fontSize: 11,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _store() {
    final a = exMap(doc['announcement']),
        t = exMap(doc['trust']),
        c = exMap(doc['conversion']),
        wa = exMap(doc['whatsapp']),
        b = exMap(wa['button']),
        d = exMap(doc['design']);
    final scope =
        wa['scope'] == 'all' ||
        wa['scope'] == 'home_only' && !productPage ||
        wa['scope'] == 'product_only' && productPage;
    final showWa = wa['enabled'] == true && wa['show_fab'] == true && scope;
    return _panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (a['enabled'] == true)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 7),
              color: primary,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      exText(a['text']).isEmpty
                          ? 'Faixa de anúncio automática'
                          : exText(a['text']),
                      style: const TextStyle(color: Colors.white, fontSize: 10),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (a['dismissible'] == true)
                    const Icon(Icons.close, color: Colors.white, size: 12),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              CircleAvatar(
                radius: 15,
                backgroundColor: primary,
                foregroundColor: Colors.white,
                child: Text(brand.isEmpty ? 'L' : brand[0].toUpperCase()),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  brand,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              const Icon(Icons.shopping_bag_outlined, size: 20),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            height: 92,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [primary, experienceColor(identity['secondary_color'])],
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  exText(identity['slogan']).isEmpty
                      ? 'Coleção da loja'
                      : exText(identity['slogan']),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
                const Spacer(),
                const Text(
                  'Prévia ilustrativa',
                  style: TextStyle(color: Colors.white, fontSize: 10),
                ),
              ],
            ),
          ),
          if (t['enabled'] == true) ...[
            const SizedBox(height: 9),
            Wrap(
              spacing: 5,
              runSpacing: 4,
              children: [
                for (final label
                    in (t['items'] as List).isEmpty
                        ? ['Frete / prazo', 'Pagamento']
                        : List<String>.from(t['items'] as List))
                  Chip(
                    avatar: const Icon(Icons.verified_outlined, size: 12),
                    label: Text(label, style: const TextStyle(fontSize: 10)),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ],
          if (d['category_carousel'] == true && !productPage) ...[
            const SizedBox(height: 9),
            Row(
              children: [
                for (final i in [1, 2, 3])
                  Expanded(
                    child: Column(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: primary.withAlpha(25),
                            borderRadius: BorderRadius.circular(
                              d['category_shape'] == 'round' ? 30 : 8,
                            ),
                          ),
                          child: Icon(
                            Icons.category_outlined,
                            color: primary,
                            size: 17,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Categoria $i',
                          style: const TextStyle(fontSize: 9, color: _quiet),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          if (!productPage && c['show_best_sellers'] == true)
            Text(
              exText(c['best_sellers_title']),
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
            ),
          if (productPage)
            const Text(
              'Produto ilustrativo',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
            ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (final i in [1, 2])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: _paper,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        children: [
                          if (c['show_product_badges'] == true)
                            const Text(
                              'Badge (ex.)',
                              style: TextStyle(
                                color: _green,
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          Icon(
                            Icons.inventory_2_outlined,
                            color: primary,
                            size: 36,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Item modelo $i',
                            style: const TextStyle(fontSize: 10),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (c['promo_ends_at'] != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '${exText(c['promo_label'])} · término proposto',
                style: const TextStyle(fontSize: 11, color: _quiet),
              ),
            ),
          if (productPage && c['show_pdp_trust'] == true)
            const Text(
              'Frete, troca e pagamento • área de confiança',
              style: TextStyle(fontSize: 10, color: _quiet),
            ),
          if (productPage && c['sticky_atc'] == true)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(8),
              color: primary,
              child: const Text(
                'Adicionar à sacola (prévia)',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white, fontSize: 11),
              ),
            ),
          if (showWa)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Align(
                alignment: wa['position'] == 'bottom-left'
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                child: _fab(wa, b),
              ),
            ),
        ],
      ),
    );
  }

  Widget _share() {
    final s = exMap(doc['share']),
        d = exMap(doc['design']),
        seo = exMap(doc['seo']);
    final title = exText(s['title']).isEmpty ? brand : exText(s['title']);
    final description = exText(s['description']).isEmpty
        ? (exText(identity['slogan']).isEmpty
              ? 'Catálogo e ofertas de $brand.'
              : exText(identity['slogan']))
        : exText(s['description']);
    return _panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 105,
            width: double.infinity,
            decoration: BoxDecoration(
              color: primary.withAlpha(24),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.image_outlined, color: primary, size: 35),
                const SizedBox(height: 4),
                Text(
                  exText(s['image_url']).isNotEmpty
                      ? 'Imagem referenciada (não carregada)'
                      : identity['catalog_image_recorded'] == true
                      ? 'Imagem registrada no catálogo'
                      : 'Imagem padrão da marca',
                  style: const TextStyle(fontSize: 10, color: _quiet),
                ),
              ],
            ),
          ),
          const SizedBox(height: 9),
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 5),
          Text(description, style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 5),
          _label('/catalogo/${exText(identity['slug'])}'),
          const Divider(height: 25),
          _label('Modelo de layout: ${exText(d['template_id'])}'),
          _label(
            'Indexação proposta: ${seo['auto_index'] == true ? 'sim' : 'não'}',
          ),
        ],
      ),
    );
  }

  Widget _pwa() {
    final p = exMap(doc['pwa']);
    return _panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (p['enabled'] == false)
            const Text(
              'Convite desativado na proposta.',
              style: TextStyle(color: _quiet),
            )
          else ...[
            CircleAvatar(
              backgroundColor: primary,
              foregroundColor: Colors.white,
              child: const Icon(Icons.install_mobile_outlined),
            ),
            const SizedBox(height: 9),
            Text(
              exText(p['title']).isEmpty
                  ? 'Instalar $brand'
                  : exText(p['title']),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 5),
            Text(exText(p['subtitle']), style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 10),
            for (final k in [
              'benefit_1',
              'benefit_2',
              'benefit_3',
              'benefit_4',
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  children: [
                    Icon(Icons.check_circle_outline, color: primary, size: 16),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        exText(p[k]),
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: primary,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                exText(p['cta_label']),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: Text(
                exText(p['dismiss_label']),
                style: const TextStyle(color: _quiet, fontSize: 11),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _client() {
    final proposed = <JsonMap>[
      ...clients.map((x) => Map<String, dynamic>.from(x)),
    ];
    for (final x in exList(doc['client_changes'], max: 30)) {
      if (x['action'] == 'create') {
        proposed.add(x);
        continue;
      }
      final i = proposed.indexWhere((r) => r['id'] == x['id']);
      if (i < 0) continue;
      if (x['action'] == 'archive') {
        proposed.removeAt(i);
      } else {
        proposed[i] = x;
      }
    }
    return _panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Como deseja comprar?',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
          ),
          const SizedBox(height: 6),
          const Text(
            'Campo ilustrativo de cadastro de compra',
            style: TextStyle(color: _quiet, fontSize: 11),
          ),
          for (final c in proposed.take(8))
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _paper,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.radio_button_unchecked,
                    color: experienceColor(c['color']),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      exText(c['name']),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (proposed.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text(
                'Nenhum tipo específico da marca.',
                style: TextStyle(color: _quiet, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          const Icon(Icons.visibility_outlined, color: _green, size: 19),
          const SizedBox(width: 7),
          const Expanded(
            child: Text(
              'Prévia ao vivo',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: const Color(0xffe3f0e7),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text(
              'Privada',
              style: TextStyle(
                color: _green,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 5),
      _label(
        'Simulação visual • componentes não acionam links, compra ou instalação.',
      ),
      const SizedBox(height: 12),
      if (tab <= 1)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Home')),
              ButtonSegment(value: true, label: Text('Produto')),
            ],
            selected: {productPage},
            onSelectionChanged: onSurface == null
                ? null
                : (s) => onSurface!(s.first),
            style: ButtonStyle(visualDensity: VisualDensity.compact),
          ),
        ),
      switch (tab) {
        2 => _share(),
        3 => _pwa(),
        4 => _client(),
        _ => _store(),
      },
      const SizedBox(height: 12),
      const Text(
        'Este conteúdo não modifica a loja pública. As regras operacionais ainda dependem de homologação.',
        style: TextStyle(color: _quiet, fontSize: 11, height: 1.4),
      ),
    ],
  );
}
