import 'dart:convert';
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/material.dart';
import '../design.dart';
import '../workspace/api.dart';
import 'format.dart';

const _paper = Color(0xfff4f7f5),
    _forest = Color(0xff174b39),
    _soft = Color(0xffe4f2e9),
    _quiet = Color(0xff647568);
const _types = <String, (String, IconData, String)>{
  'physical_product': (
    'Produto físico',
    Icons.inventory_2_outlined,
    'Item para vender e entregar',
  ),
  'digital_product': (
    'Digital',
    Icons.download_outlined,
    'Arquivo ou conteúdo',
  ),
  'service': ('Serviço', Icons.handyman_outlined, 'Entrega profissional'),
  'appointment': (
    'Agendamento',
    Icons.calendar_month_outlined,
    'Horário e atendimento',
  ),
  'bundle': ('Kit / combo', Icons.widgets_outlined, 'Combinação de ofertas'),
  'custom_quote': (
    'Orçamento',
    Icons.request_quote_outlined,
    'Venda sob consulta',
  ),
  'food': ('Alimentação', Icons.restaurant_outlined, 'Comida e bebida'),
  'course': ('Curso', Icons.school_outlined, 'Formação e aulas'),
  'event': ('Evento', Icons.event_outlined, 'Experiências e ingressos'),
  'subscription': ('Assinatura', Icons.repeat_rounded, 'Cobrança recorrente'),
  'vehicle': ('Veículo', Icons.directions_car_outlined, 'Oferta especializada'),
  'real_estate': ('Imóvel', Icons.home_work_outlined, 'Oferta especializada'),
  'consortium': ('Consórcio', Icons.groups_outlined, 'Oferta especializada'),
};
const _ctas = <String, List<String>>{
  'physical_product': ['buy', 'quote', 'whatsapp'],
  'digital_product': ['buy', 'quote'],
  'service': ['schedule', 'quote', 'whatsapp'],
  'appointment': ['schedule', 'quote'],
  'food': ['buy', 'whatsapp'],
  'custom_quote': ['quote', 'whatsapp'],
  'course': ['buy', 'quote'],
  'event': ['buy', 'schedule'],
  'bundle': ['buy', 'quote'],
  'subscription': ['subscribe', 'quote'],
  'vehicle': ['visit', 'quote', 'whatsapp'],
  'real_estate': ['visit', 'quote', 'whatsapp'],
  'consortium': ['simulate', 'quote', 'whatsapp'],
};
const _ctaLabels = {
  'buy': 'Comprar agora',
  'quote': 'Solicitar orçamento',
  'whatsapp': 'Falar no WhatsApp',
  'schedule': 'Agendar',
  'subscribe': 'Assinar',
  'visit': 'Agendar visita',
  'simulate': 'Simular',
};
const _steps = [
  ('Identidade', Icons.category_outlined),
  ('Apresentação', Icons.photo_library_outlined),
  ('Comercial', Icons.sell_outlined),
  ('Revisão', Icons.fact_check_outlined),
];

/// Inspect raster headers without invoking a browser-only/unsupported ImageDescriptor.
/// The server independently validates and re-encodes the full image.
(int, int) draftPhotoDimensions(Uint8List bytes) {
  final b = ByteData.sublistView(bytes);
  bool textAt(int i, String v) =>
      i + v.length <= bytes.length &&
      String.fromCharCodes(bytes.sublist(i, i + v.length)) == v;
  int u24(int i) => bytes[i] | (bytes[i + 1] << 8) | (bytes[i + 2] << 16);
  if (bytes.length >= 24 &&
      bytes[0] == 137 &&
      textAt(1, 'PNG') &&
      textAt(12, 'IHDR')) {
    return (b.getUint32(16), b.getUint32(20));
  }
  if (bytes.length >= 4 && bytes[0] == 255 && bytes[1] == 216) {
    int i = 2;
    while (i + 3 < bytes.length) {
      if (bytes[i] != 255) break;
      while (i < bytes.length && bytes[i] == 255) {
        i++;
      }
      if (i >= bytes.length) break;
      final marker = bytes[i++];
      if (marker == 0xd9 || marker == 0xda) break;
      if (marker == 0x01 || (marker >= 0xd0 && marker <= 0xd7)) continue;
      if (i + 2 > bytes.length) break;
      final len = b.getUint16(i);
      if (len < 2 || i + len > bytes.length) break;
      if ([
            0xc0,
            0xc1,
            0xc2,
            0xc3,
            0xc5,
            0xc6,
            0xc7,
            0xc9,
            0xca,
            0xcb,
            0xcd,
            0xce,
            0xcf,
          ].contains(marker) &&
          len >= 7) {
        return (b.getUint16(i + 5), b.getUint16(i + 3));
      }
      i += len;
    }
  }
  if (bytes.length >= 30 && textAt(0, 'RIFF') && textAt(8, 'WEBP')) {
    if (textAt(12, 'VP8X')) return (u24(24) + 1, u24(27) + 1);
    if (textAt(12, 'VP8L') && bytes[20] == 0x2f) {
      final bits = b.getUint32(21, Endian.little);
      return ((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1);
    }
    if (textAt(12, 'VP8 ') &&
        bytes[23] == 0x9d &&
        bytes[24] == 0x01 &&
        bytes[25] == 0x2a) {
      return (
        b.getUint16(26, Endian.little) & 0x3fff,
        b.getUint16(28, Endian.little) & 0x3fff,
      );
    }
  }
  throw const FormatException('Use uma foto JPEG, PNG ou WebP válida.');
}

class DraftPhoto {
  const DraftPhoto({required this.name, required this.bytes, this.id});
  final String name;
  final Uint8List bytes;
  final String? id;
  JsonMap serialize() =>
      id != null ? {'existing_id': id} : {'base64': base64Encode(bytes)};
}

abstract interface class DraftPhotoPicker {
  Future<List<DraftPhoto>> pick(int maximum);
}

class PlatformDraftPhotoPicker implements DraftPhotoPicker {
  const PlatformDraftPhotoPicker();
  @override
  Future<List<DraftPhoto>> pick(int maximum) async {
    final files = await fs.openFiles(
      acceptedTypeGroups: [
        const fs.XTypeGroup(
          label: 'Imagens',
          extensions: ['jpg', 'jpeg', 'png', 'webp'],
          mimeTypes: ['image/jpeg', 'image/png', 'image/webp'],
          uniformTypeIdentifiers: [
            'public.jpeg',
            'public.png',
            'org.webmproject.webp',
          ],
        ),
      ],
    );
    if (files.length > maximum) {
      throw const FormatException('Escolha até três fotos no total.');
    }
    final photos = <DraftPhoto>[];
    for (final file in files) {
      if (await file.length() > 1572864) {
        throw const FormatException('Cada foto deve ter no máximo 1,5 MB.');
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length > 1572864) {
        throw const FormatException('Foto inválida.');
      }
      final size = draftPhotoDimensions(bytes);
      if (size.$1 <= 0 || size.$2 <= 0 || size.$1 * size.$2 > 16000000) {
        throw const FormatException(
          'A foto é muito grande. Reduza a resolução.',
        );
      }
      photos.add(DraftPhoto(name: file.name, bytes: bytes));
    }
    return photos;
  }
}

class DraftSubmission {
  const DraftSubmission({
    required this.saved,
    required this.pending,
    required this.message,
  });
  final bool saved, pending;
  final String message;
}

class DraftEditor extends StatefulWidget {
  const DraftEditor({
    super.key,
    this.product,
    this.details,
    required this.categories,
    this.brandName = 'Organização',
    this.picker = const PlatformDraftPhotoPicker(),
    this.onSubmit,
    this.onRecover,
  });
  final JsonMap? product, details;
  final List<JsonMap> categories;
  final String brandName;
  final DraftPhotoPicker picker;
  final Future<DraftSubmission> Function(JsonMap)? onSubmit;
  final Future<DraftSubmission> Function(bool retire)? onRecover;
  @override
  State<DraftEditor> createState() => _DraftEditorState();
}

class _DraftEditorState extends State<DraftEditor> {
  late final TextEditingController name,
      subtitle,
      description,
      features,
      price,
      promo,
      unit,
      seoTitle,
      seoDescription,
      minimum,
      wholesale;
  final scroll = ScrollController();
  final photos = <DraftPhoto>[];
  String type = 'physical_product', cta = 'buy';
  String? category, error;
  bool more = false,
      volume = false,
      legacyVolume = false,
      picking = false,
      dirty = false,
      closing = false;
  int step = 0;
  bool submitting = false, pending = false, invalidExistingPhoto = false;
  bool get editing => widget.product != null;
  @override
  void initState() {
    super.initState();
    final p = widget.product ?? {},
        detail = widget.details ?? {},
        pres = object(detail['presentation']),
        seo = object(pres['seo']),
        v = object(pres['native_volume']);
    final raw = str(p['type'], 'physical_product');
    type = raw == 'physical'
        ? 'physical_product'
        : (_types.containsKey(raw) ? raw : 'physical_product');
    cta = _ctas[type]!.contains(p['cta_type'])
        ? str(p['cta_type'])
        : _ctas[type]!.first;
    category = widget.categories.any((x) => x['id'] == p['category_id'])
        ? str(p['category_id'])
        : null;
    name = TextEditingController(text: str(p['name']));
    subtitle = TextEditingController(text: str(p['subtitle']));
    description = TextEditingController(text: str(p['description']));
    features = TextEditingController(
      text: p['features'] is List
          ? (p['features'] as List).map((x) => str(x)).join('\n')
          : '',
    );
    price = TextEditingController(text: displayCents(p['price_cents']));
    promo = TextEditingController(text: displayCents(p['promo_cents']));
    unit = TextEditingController(text: str(p['unit'], 'unidade'));
    seoTitle = TextEditingController(text: str(seo['meta_title']));
    seoDescription = TextEditingController(text: str(seo['meta_description']));
    minimum = TextEditingController(text: str(v['minimum'], '5'));
    wholesale = TextEditingController(text: displayCents(v['price_cents']));
    volume = v.isNotEmpty;
    legacyVolume = pres['legacy_volume'] == true;
    for (final image in objects(detail['private_gallery'])) {
      try {
        final raw = str(image['base64']);
        if (raw.length > 620000) throw const FormatException();
        photos.add(
          DraftPhoto(
            name: 'Foto do rascunho',
            bytes: base64Decode(raw),
            id: str(image['id']),
          ),
        );
      } catch (_) {
        invalidExistingPhoto = true;
        error = 'Uma foto existente não abriu. Volte e atualize a ficha.';
      }
    }
    if (type != 'physical_product' && _types.keys.toList().indexOf(type) >= 6) {
      more = true;
    }
  }

  @override
  void dispose() {
    for (final c in [
      name,
      subtitle,
      description,
      features,
      price,
      promo,
      unit,
      seoTitle,
      seoDescription,
      minimum,
      wholesale,
    ]) {
      c.dispose();
    }
    scroll.dispose();
    super.dispose();
  }

  void changed() {
    setState(() {
      dirty = true;
      error = null;
    });
  }

  void move(int n) {
    if (submitting || pending) return;
    FocusScope.of(context).unfocus();
    setState(() {
      step = n;
      error = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients) scroll.jumpTo(0);
    });
  }

  List<String> get bullets => features.text
      .split('\n')
      .map((x) => x.trim())
      .where((x) => x.isNotEmpty)
      .toList();
  String? identityError() {
    if (name.text.trim().isEmpty || name.text.length > 180) {
      return 'Informe o nome do produto.';
    }
    if (subtitle.text.length > 255) return 'Reduza o subtítulo.';
    return null;
  }

  String? presentationError() {
    if (bullets.length > 8 || bullets.any((x) => x.length > 120)) {
      return 'Use até 8 destaques de 120 caracteres.';
    }
    if (description.text.length > 5000 ||
        seoTitle.text.length > 70 ||
        seoDescription.text.length > 160) {
      return 'Confira os limites dos textos.';
    }
    if (invalidExistingPhoto ||
        widget.details?['private_gallery_state'] == 'unavailable') {
      return 'Atualize a ficha antes de editar imagens.';
    }
    if (photos.length > 3) return 'Use até três fotos.';
    return null;
  }

  String? commercialError() {
    final p = cents(price.text),
        pp = promo.text.trim().isEmpty ? null : cents(promo.text);
    if (p == null ||
        promo.text.trim().isNotEmpty && (pp == null || pp <= 0 || pp >= p)) {
      return 'Confira o preço e a promoção inferior ao preço base.';
    }
    if (unit.text.trim().isEmpty || unit.text.length > 40) {
      return 'Informe a unidade comercial.';
    }
    if (volume && !legacyVolume) {
      final m = int.tryParse(minimum.text), w = cents(wholesale.text);
      if (!['unidade', 'un', 'unit'].contains(unit.text.trim().toLowerCase()) ||
          m == null ||
          m < 2 ||
          m > 9999 ||
          w == null ||
          w <= 0 ||
          w >= (pp ?? p)) {
        return 'Atacado: mínimo de 2 unidades e valor menor que o preço atual.';
      }
    }
    return null;
  }

  Future<void> close() async {
    if (picking || closing || submitting) return;
    if (!dirty) {
      Navigator.pop(context);
      return;
    }
    closing = true;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Sair do cadastro?'),
        content: const Text(
          'As alterações deste editor ainda não foram salvas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Continuar editando'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Descartar'),
          ),
        ],
      ),
    );
    closing = false;
    if (yes == true && mounted) Navigator.pop(context);
  }

  Future<void> next() async {
    if (submitting || pending || picking) return;
    final e = switch (step) {
      0 => identityError(),
      1 => presentationError(),
      2 => commercialError(),
      _ => null,
    };
    if (e != null) {
      setState(() => error = e);
      return;
    }
    if (step < 3) {
      move(step + 1);
      return;
    }
    for (final (i, f) in [
      (0, identityError),
      (1, presentationError),
      (2, commercialError),
    ]) {
      final issue = f();
      if (issue != null) {
        move(i);
        setState(() => error = issue);
        return;
      }
    }
    final data = <String, dynamic>{
      'name': name.text.trim(),
      'description': description.text.trim(),
      'category_id': category,
      'price_cents': cents(price.text),
      'promo_cents': promo.text.trim().isEmpty ? null : cents(promo.text),
      'unit': unit.text.trim(),
      'presentation': {
        'type': type,
        'cta_type': cta,
        'subtitle': subtitle.text.trim(),
        'features': bullets,
        'seo': {
          'meta_title': seoTitle.text.trim(),
          'meta_description': seoDescription.text.trim(),
        },
        if (!legacyVolume)
          'volume': volume
              ? {
                  'minimum': int.parse(minimum.text),
                  'price_cents': cents(wholesale.text),
                }
              : null,
        'images': photos.map((x) => x.serialize()).toList(),
      },
    };
    if (widget.onSubmit == null) {
      Navigator.pop(context, data);
      return;
    }
    setState(() => submitting = true);
    try {
      final outcome = await widget.onSubmit!(data);
      if (!mounted) return;
      if (outcome.saved) {
        Navigator.pop(context, data);
        return;
      }
      setState(() {
        pending = outcome.pending;
        error = outcome.message;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          pending = true;
          error = 'Não foi possível confirmar. Verifique o recibo.';
        });
      }
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  Future<void> recover(bool retire) async {
    if (submitting || !pending || widget.onRecover == null) return;
    if (retire) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Encerrar tentativa?'),
          content: const Text(
            'O servidor recupera um rascunho já salvo ou bloqueia a tentativa sem criar outro. Seus dados permanecem neste editor.',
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
      if (yes != true || !mounted) return;
    }
    setState(() => submitting = true);
    try {
      final o = await widget.onRecover!(retire);
      if (!mounted) return;
      if (o.saved) {
        Navigator.pop(context);
        return;
      }
      setState(() {
        pending = o.pending;
        error = o.message;
      });
    } catch (_) {
      if (mounted) setState(() => error = 'Ainda não foi possível confirmar.');
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  Future<void> addPhotos() async {
    if (picking || submitting || pending || photos.length >= 3) return;
    setState(() => picking = true);
    try {
      final items = await widget.picker.pick(3 - photos.length);
      if (!mounted) return;
      if (items.length + photos.length > 3) {
        throw const FormatException('Limite de três fotos.');
      }
      if (items.isNotEmpty) {
        setState(() {
          photos.addAll(items);
          dirty = true;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is FormatException
              ? e.message
              : 'Não foi possível abrir a foto.',
        );
      }
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  void pickType(String k) {
    if (editing || submitting || pending) return;
    setState(() {
      type = k;
      cta = _ctas[k]!.first;
      volume = false;
      dirty = true;
      error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width,
        wide = width >= 1180,
        side = width >= 760;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) close();
      },
      child: Scaffold(
        backgroundColor: _paper,
        body: SafeArea(
          child: Column(
            children: [
              Container(
                color: Colors.white,
                padding: EdgeInsets.symmetric(
                  horizontal: side ? 24 : 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Voltar ao catálogo',
                      onPressed: close,
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            editing ? 'Editar produto' : 'Criar produto',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: side ? 23 : 20,
                              letterSpacing: -.6,
                            ),
                          ),
                          Text(
                            widget.brandName,
                            style: const TextStyle(color: muted, fontSize: 11),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    if (side) const Wordmark(size: 26),
                    if (side) const SizedBox(width: 22),
                    _tag('RASCUNHO', Icons.lock_outline),
                  ],
                ),
              ),
              const Divider(height: 1),
              if (!wide) _stepStrip(),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (wide) _sidebar(),
                    Expanded(
                      child: Column(
                        children: [
                          Expanded(
                            child: Scrollbar(
                              controller: scroll,
                              child: SingleChildScrollView(
                                controller: scroll,
                                padding: EdgeInsets.fromLTRB(
                                  side ? 26 : 16,
                                  side ? 24 : 18,
                                  side ? 26 : 16,
                                  24,
                                ),
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 820,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        _heading(),
                                        const SizedBox(height: 18),
                                        switch (step) {
                                          0 => _identity(),
                                          1 => _presentation(),
                                          2 => _commercial(),
                                          _ => _review(!side),
                                        },
                                        if (error != null)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 12,
                                            ),
                                            child: _errorBox(error!),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          _footer(side),
                        ],
                      ),
                    ),
                    if (side)
                      Container(
                        width: wide ? 342 : 290,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          border: Border(left: BorderSide(color: line)),
                        ),
                        child: SingleChildScrollView(
                          padding: EdgeInsets.all(wide ? 24 : 16),
                          child: _preview(),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tag(String text, IconData icon) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: _soft,
      borderRadius: BorderRadius.circular(30),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: _forest),
        const SizedBox(width: 4),
        Text(
          text,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: _forest,
            letterSpacing: .4,
          ),
        ),
      ],
    ),
  );
  Widget _stepStrip() => Container(
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
    child: Column(
      children: [
        Row(
          children: [
            for (int i = 0; i < _steps.length; i++)
              Expanded(
                child: InkWell(
                  onTap: i <= step ? () => move(i) : null,
                  borderRadius: BorderRadius.circular(9),
                  child: Column(
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: i <= step ? _forest : _paper,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          i < step ? Icons.check : _steps[i].$2,
                          size: 16,
                          color: i <= step ? Colors.white : _quiet,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        _steps[i].$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: i == step
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: i <= step ? _forest : muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: (step + 1) / 4,
            minHeight: 3,
            color: emerald,
            backgroundColor: _soft,
          ),
        ),
      ],
    ),
  );
  Widget _sidebar() => Container(
    width: 208,
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(15, 24, 15, 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'CADASTRO DE OFERTA',
          style: TextStyle(
            color: _quiet,
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.1,
          ),
        ),
        const SizedBox(height: 17),
        for (int i = 0; i < _steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: i == step ? _soft : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                leading: Icon(
                  i < step ? Icons.check_circle : _steps[i].$2,
                  color: i <= step ? _forest : _quiet,
                  size: 21,
                ),
                title: Text(
                  _steps[i].$1,
                  style: TextStyle(
                    fontWeight: i == step ? FontWeight.w800 : FontWeight.w500,
                    color: _forest,
                  ),
                ),
                subtitle: Text(
                  'Etapa 0${i + 1}',
                  style: const TextStyle(fontSize: 10, color: _quiet),
                ),
                enabled: i <= step,
                onTap: () => move(i),
              ),
            ),
          ),
        const Spacer(),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _paper,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline, color: _forest, size: 19),
              SizedBox(height: 6),
              Text(
                'Seu espaço de preparação',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
              ),
              Text(
                'O produto não entra na loja nem no PDV até a publicação.',
                style: TextStyle(fontSize: 11, color: muted),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget _heading() {
    final data = [
      (
        '01 / IDENTIDADE',
        'O que vamos oferecer?',
        'Defina o formato, nome e categoria da oferta.',
      ),
      (
        '02 / APRESENTAÇÃO',
        'Conte a história do produto',
        'Fotos, descrição e destaques constroem a apresentação.',
      ),
      (
        '03 / COMERCIAL',
        'Defina como vender',
        'Preço, promoção, quantidade e botão de ação.',
      ),
      (
        '04 / REVISÃO',
        'Pronto para guardar?',
        'Revise os dados antes de salvar o rascunho.',
      ),
    ][step];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          data.$1,
          style: const TextStyle(
            fontSize: 10,
            color: emerald,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          data.$2,
          style: const TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -.8,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 7),
        Text(data.$3, style: const TextStyle(color: muted, fontSize: 13)),
      ],
    );
  }

  Widget _panel(
    String title,
    IconData icon,
    List<Widget> children, {
    String? sub,
  }) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xffe0e7e1)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: _soft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: _forest),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  if (sub != null)
                    Text(
                      sub,
                      style: const TextStyle(color: muted, fontSize: 11),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        ...children,
      ],
    ),
  );
  Widget _field(
    TextEditingController c,
    String label, {
    String? hint,
    int max = 255,
    int lines = 1,
    TextInputType? keyboard,
    Key? key,
  }) => TextFormField(
    key: key,
    controller: c,
    maxLength: max,
    minLines: lines,
    maxLines: lines == 1 ? 1 : lines + 1,
    keyboardType: keyboard,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      counterText: '',
      alignLabelWithHint: lines > 1,
    ),
    onChanged: (_) => changed(),
  );
  Widget _space() => const SizedBox(height: 12);
  Widget _identity() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _panel(
        'Formato da oferta',
        Icons.category_outlined,
        [
          if (editing)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(_types[type]!.$2, color: emerald),
              title: Text(_types[type]!.$1),
              subtitle: const Text(
                'Formato já registrado. Mantido nesta edição.',
              ),
            )
          else ...[
            LayoutBuilder(
              builder: (c, b) {
                final columns = b.maxWidth >= 530 ? 3 : 2;
                final cardWidth = (b.maxWidth - (columns - 1) * 9) / columns;
                return Wrap(
                  spacing: 9,
                  runSpacing: 9,
                  children: [
                    for (final entry in _types.entries.take(
                      more ? _types.length : 6,
                    ))
                      SizedBox(
                        width: cardWidth,
                        child: _typeCard(entry.key, entry.value),
                      ),
                  ],
                );
              },
            ),
            TextButton.icon(
              onPressed: () => setState(() => more = !more),
              icon: Icon(more ? Icons.expand_less : Icons.expand_more),
              label: Text(
                more ? 'Mostrar principais' : 'Mais formatos de oferta',
              ),
            ),
          ],
        ],
        sub: 'Escolha o tipo que melhor representa o produto.',
      ),
      _panel('Identificação', Icons.edit_note_rounded, [
        _field(
          name,
          'Nome do produto',
          hint: 'Ex.: Kit Aurora profissional',
          max: 180,
          key: const Key('draft-name'),
        ),
        _space(),
        _field(
          subtitle,
          'Subtítulo',
          hint: 'Uma frase curta de apresentação',
          max: 255,
          key: const Key('draft-subtitle'),
        ),
        _space(),
        DropdownButtonFormField<String?>(
          initialValue: category,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Categoria'),
          items: [
            const DropdownMenuItem(
              value: null,
              child: Text('Selecione uma categoria'),
            ),
            for (final e in widget.categories)
              DropdownMenuItem(
                value: str(e['id']),
                child: Text(str(e['name']), overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) {
            setState(() {
              category = v;
              dirty = true;
            });
          },
        ),
        const SizedBox(height: 9),
        const Text(
          'Categoria pode ser definida depois, enquanto estiver em rascunho.',
          style: TextStyle(color: muted, fontSize: 11),
        ),
      ]),
    ],
  );
  Widget _typeCard(String k, (String, IconData, String) data) => Material(
    color: type == k ? _soft : Colors.white,
    borderRadius: BorderRadius.circular(13),
    child: InkWell(
      onTap: () => pickType(k),
      borderRadius: BorderRadius.circular(13),
      child: Container(
        height: 98,
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          border: Border.all(
            color: type == k ? emerald : line,
            width: type == k ? 1.6 : 1,
          ),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(data.$2, color: _forest, size: 22),
                const Spacer(),
                if (type == k)
                  const Icon(Icons.check_circle, color: emerald, size: 16),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              data.$1,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
            Text(
              data.$3,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: muted, height: 1.25),
            ),
          ],
        ),
      ),
    ),
  );
  Widget _presentation() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _panel(
        'Galeria do produto',
        Icons.photo_library_outlined,
        [
          if (photos.isEmpty)
            InkWell(
              onTap: picking ? null : addPhotos,
              borderRadius: BorderRadius.circular(16),
              child: Container(
                height: 148,
                decoration: BoxDecoration(
                  color: _paper,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xffc5d7c9)),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: _soft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        picking
                            ? Icons.hourglass_top
                            : Icons.add_photo_alternate_outlined,
                        color: _forest,
                        size: 27,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      picking ? 'Abrindo fotos…' : 'Adicionar imagens',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const Text(
                      'JPEG, PNG ou WebP · até 3 fotos',
                      style: TextStyle(fontSize: 11, color: muted),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            LayoutBuilder(
              builder: (c, b) => Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (int i = 0; i < photos.length; i++)
                    SizedBox(
                      width: (b.maxWidth - 16) / 3,
                      child: _photoTile(i),
                    ),
                  if (photos.length < 3)
                    SizedBox(
                      width: (b.maxWidth - 16) / 3,
                      child: InkWell(
                        onTap: picking ? null : addPhotos,
                        child: Container(
                          height: 100,
                          decoration: BoxDecoration(
                            color: _paper,
                            border: Border.all(color: line),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.add_photo_alternate_outlined,
                                color: emerald,
                              ),
                              Text('Adicionar', style: TextStyle(fontSize: 11)),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          const Text(
            'Fotos privadas do rascunho. A primeira é a capa da prévia. Até 1,5 MB por arquivo; nenhuma publicação automática.',
            style: TextStyle(fontSize: 11, color: muted),
          ),
          if (object(widget.details?['advanced'])['gallery'] is List &&
              (object(widget.details?['advanced'])['gallery'] as List)
                  .isNotEmpty)
            const Text(
              'A galeria publicada existente não é substituída por estas fotos.',
              style: TextStyle(fontSize: 11, color: muted),
            ),
        ],
        sub: 'Capa e galeria de apresentação.',
      ),
      _panel('Descrição e diferenciais', Icons.subject_outlined, [
        _field(
          description,
          'Descrição completa',
          hint: 'Conte o que o cliente recebe, material e benefícios.',
          max: 5000,
          lines: 4,
          key: const Key('draft-description'),
        ),
        _space(),
        _field(
          features,
          'Destaques (um por linha)',
          hint: 'Ex.: Uso profissional\nAcabamento premium',
          max: 968,
          lines: 3,
          key: const Key('draft-features'),
        ),
        const SizedBox(height: 6),
        const Text(
          'Até 8 diferenciais, com 120 caracteres cada.',
          style: TextStyle(fontSize: 11, color: muted),
        ),
      ]),
      _panel(
        'Busca e compartilhamento',
        Icons.travel_explore_outlined,
        [
          _field(
            seoTitle,
            'Título para busca',
            hint: 'Opcional · até 70 caracteres',
            max: 70,
            key: const Key('draft-seo-title'),
          ),
          _space(),
          _field(
            seoDescription,
            'Resumo para compartilhamento',
            hint: 'Opcional · até 160 caracteres',
            max: 160,
            lines: 2,
            key: const Key('draft-seo-description'),
          ),
        ],
        sub: 'Metadados para a futura página de produto.',
      ),
    ],
  );
  Widget _photoTile(int i) => Column(
    children: [
      Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              photos[i].bytes,
              width: double.infinity,
              height: 100,
              fit: BoxFit.cover,
              cacheWidth: 480,
              errorBuilder: (_, _, _) => Container(
                height: 100,
                color: _soft,
                child: const Icon(Icons.broken_image_outlined),
              ),
            ),
          ),
          Positioned(
            top: 4,
            left: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                i == 0 ? 'CAPA' : '0${i + 1}',
                style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          Positioned(
            top: 2,
            right: 2,
            child: Material(
              color: Colors.white,
              shape: const CircleBorder(),
              child: InkWell(
                onTap: () {
                  setState(() {
                    photos.removeAt(i);
                    dirty = true;
                  });
                },
                child: const Padding(
                  padding: EdgeInsets.all(5),
                  child: Icon(Icons.close, size: 16),
                ),
              ),
            ),
          ),
        ],
      ),
      if (i > 0)
        TextButton(
          onPressed: () => setState(() {
            photos.insert(0, photos.removeAt(i));
            dirty = true;
          }),
          child: const Text('Usar como capa', style: TextStyle(fontSize: 10)),
        )
      else
        const Padding(
          padding: EdgeInsets.only(top: 9),
          child: Text(
            'Capa principal',
            style: TextStyle(fontSize: 10, color: emerald),
          ),
        ),
    ],
  );
  Widget _commercial() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _panel('Preço e promoção', Icons.sell_outlined, [
        LayoutBuilder(
          builder: (c, b) => b.maxWidth > 430
              ? Row(
                  children: [
                    Expanded(child: _price()),
                    const SizedBox(width: 12),
                    Expanded(child: _promo()),
                  ],
                )
              : Column(children: [_price(), _space(), _promo()]),
        ),
        _space(),
        _field(
          unit,
          'Unidade comercial',
          max: 40,
          hint: 'Ex.: unidade, caixa, sessão',
          key: const Key('draft-unit'),
        ),
        if ((cents(price.text) ?? 0) > 0 &&
            (cents(promo.text) ?? 0) > 0 &&
            cents(promo.text)! < cents(price.text)!) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _soft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.local_offer_outlined,
                  color: emerald,
                  size: 20,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'Economia de ${money(cents(price.text)! - cents(promo.text)!)} · ${((1 - cents(promo.text)! / cents(price.text)!) * 100).round()}% de desconto',
                    style: const TextStyle(
                      color: _forest,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ]),
      if (type == 'physical_product')
        _panel('Preço por quantidade', Icons.stacked_bar_chart_outlined, [
          if (legacyVolume)
            const Text(
              'Este produto já possui faixas avançadas no web. A configuração será preservada.',
              style: TextStyle(color: muted),
            )
          else ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: volume,
              onChanged: (v) => setState(() {
                volume = v;
                dirty = true;
              }),
              title: const Text(
                'Ativar faixa de atacado',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'Preço menor a partir de uma quantidade.',
                style: TextStyle(fontSize: 11),
              ),
            ),
            if (volume) ...[
              _space(),
              _field(
                minimum,
                'Quantidade mínima',
                hint: 'Ex.: 5',
                max: 4,
                keyboard: TextInputType.number,
                key: const Key('draft-minimum'),
              ),
              _space(),
              _field(
                wholesale,
                'Preço por unidade no atacado (R\$)',
                hint: 'Ex.: 99,00',
                max: 14,
                keyboard: const TextInputType.numberWithOptions(decimal: true),
                key: const Key('draft-wholesale'),
              ),
              const SizedBox(height: 8),
              const Text(
                'Faixa válida para venda por unidade. O motor de preço existente resolverá a faixa após homologação e publicação.',
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ],
          ],
        ]),
      _panel('Ação comercial', Icons.touch_app_outlined, [
        for (final k in _ctas[type]!)
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Material(
              color: cta == k ? _soft : Colors.white,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                onTap: () => setState(() {
                  cta = k;
                  dirty = true;
                }),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    border: Border.all(color: cta == k ? emerald : line),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        cta == k
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: cta == k ? emerald : muted,
                        size: 19,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _ctaLabels[k]!,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        const Text(
          'O botão é uma configuração da oferta, não dispara venda ou mensagem nesta tela.',
          style: TextStyle(fontSize: 11, color: muted),
        ),
      ]),
      _panel('Estoque e publicação', Icons.lock_outline, [
        const Text(
          'A oferta será guardada como rascunho. Estoque, variantes, agenda e publicação devem ser concluídos antes de disponibilizá-la ao público.',
          style: TextStyle(color: muted, fontSize: 12),
        ),
      ]),
    ],
  );
  Widget _price() => _field(
    price,
    'Preço base (R\$)',
    hint: '0,00',
    max: 14,
    keyboard: const TextInputType.numberWithOptions(decimal: true),
    key: const Key('draft-price'),
  );
  Widget _promo() => _field(
    promo,
    'Promoção (R\$)',
    hint: 'Opcional',
    max: 14,
    keyboard: const TextInputType.numberWithOptions(decimal: true),
    key: const Key('draft-promo'),
  );
  Widget _review(bool showPreview) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _panel(
        'Checklist de apresentação',
        Icons.fact_check_outlined,
        [
          _check(
            'Nome e formato',
            name.text.trim().isNotEmpty,
            _types[type]!.$1,
          ),
          _check(
            'Categoria',
            category != null,
            category == null
                ? 'Pode completar depois'
                : 'Categoria selecionada',
          ),
          _check(
            'Capa e galeria',
            photos.isNotEmpty,
            '${photos.length} de 3 fotos',
          ),
          _check(
            'Descrição',
            description.text.trim().isNotEmpty,
            bullets.isEmpty ? 'Sem destaques' : '${bullets.length} destaques',
          ),
          _check(
            'Preço e ação',
            commercialError() == null,
            '${money(cents(promo.text) ?? cents(price.text))} · ${_ctaLabels[cta]}',
          ),
          _check(
            'Busca',
            seoTitle.text.trim().isNotEmpty ||
                seoDescription.text.trim().isNotEmpty,
            'Metadados opcionais',
          ),
        ],
        sub: 'Campos opcionais ficam disponíveis para completar depois.',
      ),
      if (showPreview)
        _panel('Prévia da vitrine', Icons.storefront_outlined, [
          _preview(cardOnly: true),
        ]),
      _panel('Salvar como rascunho', Icons.shield_outlined, [
        const Text(
          'Nada será ativado ou publicado. As fotos ficam privadas e o cadastro recebe um recibo de salvamento.',
          style: TextStyle(color: muted, fontSize: 13),
        ),
      ]),
    ],
  );
  Widget _check(String title, bool done, String sub) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Icon(
          done ? Icons.check_circle : Icons.radio_button_unchecked,
          color: done ? emerald : muted,
          size: 21,
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              Text(sub, style: const TextStyle(color: muted, fontSize: 11)),
            ],
          ),
        ),
        Text(
          done ? 'OK' : 'Pendente',
          style: TextStyle(
            color: done ? emerald : muted,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
  Widget _preview({bool cardOnly = false}) {
    final p = cents(price.text),
        pp = cents(promo.text),
        promoValid = pp != null && pp > 0 && p != null && pp < p;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!cardOnly) ...[
          Row(
            children: [
              const Icon(Icons.visibility_outlined, color: emerald, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Prévia da vitrine',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
              _tag('PRIVADA', Icons.lock_outline),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Acompanhe a apresentação enquanto cria.',
            style: TextStyle(color: muted, fontSize: 11),
          ),
          const SizedBox(height: 16),
        ],
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: line),
            borderRadius: BorderRadius.circular(18),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 1.22,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    photos.isEmpty
                        ? Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [Color(0xffdcece0), Color(0xffeef4ef)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                            ),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _types[type]!.$2,
                                    size: 53,
                                    color: _forest,
                                  ),
                                  const SizedBox(height: 10),
                                  const Text(
                                    'Sua imagem aqui',
                                    style: TextStyle(
                                      color: _quiet,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : Image.memory(
                            photos.first.bytes,
                            fit: BoxFit.cover,
                            cacheWidth: 520,
                            errorBuilder: (_, _, _) => const Center(
                              child: Icon(Icons.broken_image_outlined),
                            ),
                          ),
                    Positioned(
                      top: 12,
                      left: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _types[type]!.$1,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: _forest,
                          ),
                        ),
                      ),
                    ),
                    if (promoValid)
                      Positioned(
                        top: 12,
                        right: 12,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: _forest,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '-${((1 - pp / p) * 100).round()}%',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      name.text.isEmpty ? 'Nome do produto' : name.text,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.4,
                        height: 1.15,
                      ),
                    ),
                    if (subtitle.text.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Text(
                          subtitle.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: muted, fontSize: 12),
                        ),
                      ),
                    const SizedBox(height: 15),
                    if (promoValid)
                      Text(
                        money(p),
                        style: const TextStyle(
                          decoration: TextDecoration.lineThrough,
                          color: muted,
                          fontSize: 12,
                        ),
                      ),
                    Text(
                      p == null || p == 0
                          ? 'Preço a definir'
                          : money(promoValid ? pp : p),
                      style: const TextStyle(
                        color: _forest,
                        fontWeight: FontWeight.w800,
                        fontSize: 23,
                        letterSpacing: -.5,
                      ),
                    ),
                    if (volume && cents(wholesale.text) != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Text(
                          '${money(cents(wholesale.text))} a partir de ${minimum.text} un.',
                          style: const TextStyle(
                            color: emerald,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    const SizedBox(height: 13),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 12,
                        horizontal: 8,
                      ),
                      decoration: BoxDecoration(
                        color: _forest,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Text(
                        _ctaLabels[cta] ?? 'Comprar',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (description.text.trim().isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        description.text,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                    ],
                    for (final b in bullets.take(3))
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          '✓ $b',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: _forest),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (!cardOnly && seoTitle.text.trim().isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            'Prévia de busca',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _paper,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Página de produto · rascunho',
                  style: TextStyle(fontSize: 10, color: muted),
                ),
                Text(
                  seoTitle.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: emerald,
                  ),
                ),
                Text(
                  seoDescription.text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: muted),
                ),
              ],
            ),
          ),
        ],
        if (!cardOnly)
          const Padding(
            padding: EdgeInsets.only(top: 13),
            child: Text(
              'Simulação visual, não é uma página pública.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 10, color: muted),
            ),
          ),
      ],
    );
  }

  Widget _errorBox(String message) => Container(
    padding: const EdgeInsets.all(11),
    decoration: BoxDecoration(
      color: const Color(0xffffefea),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        const Icon(Icons.error_outline, color: Colors.brown, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(color: Colors.brown, fontSize: 12),
          ),
        ),
      ],
    ),
  );
  Widget _footer(bool side) => Container(
    color: Colors.white,
    padding: EdgeInsets.fromLTRB(side ? 24 : 14, 10, side ? 24 : 14, 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _errorBox(error!),
          ),
        if (pending)
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: submitting ? null : () => recover(true),
                  child: const Text('Encerrar tentativa'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: submitting ? null : () => recover(false),
                  child: const Text('Verificar recibo'),
                ),
              ),
            ],
          )
        else
          Row(
            children: [
              if (step > 0)
                OutlinedButton.icon(
                  onPressed: picking || submitting
                      ? null
                      : () => move(step - 1),
                  icon: const Icon(Icons.chevron_left, size: 18),
                  label: const Text('Voltar'),
                )
              else
                TextButton(
                  onPressed: submitting ? null : close,
                  child: const Text('Cancelar'),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: picking || submitting ? null : next,
                  icon: submitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Icon(
                          step == 3
                              ? Icons.save_outlined
                              : Icons.arrow_forward_rounded,
                          size: 19,
                        ),
                  label: Text(
                    submitting
                        ? 'Salvando…'
                        : step == 3
                        ? 'Salvar rascunho'
                        : 'Continuar',
                  ),
                ),
              ),
            ],
          ),
      ],
    ),
  );
}
