part of 'page.dart';

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.query, required this.facets});
  final LeadQuery query;
  final LeadFacets? facets;
  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late final Map<String, Set<String>> filters;
  double? rating;
  bool? whatsapp;
  @override
  void initState() {
    super.initState();
    filters = widget.query.filters.map((k, v) => MapEntry(k, {...v}));
    rating = widget.query.rating;
    whatsapp = widget.query.whatsapp;
  }

  void _toggle(String key, String value) {
    setState(() {
      final set = filters.putIfAbsent(key, () => {});
      if (!set.remove(value)) set.add(value);
    });
  }

  @override
  Widget build(BuildContext c) => FractionallySizedBox(
    heightFactor: .86,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 15, 12),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Filtros',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(
                onPressed: () => setState(() {
                  filters.clear();
                  rating = null;
                  whatsapp = null;
                }),
                child: const Text('Limpar'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            children: [
              for (final group in const [
                ('status', 'Status', 'statuses'),
                ('category', 'Categoria', 'categories'),
                ('city', 'Cidade', 'cities'),
                ('state', 'Estado', 'states'),
                ('source', 'Origem', 'sources'),
                ('tags', 'Tags', 'tags'),
              ])
                _FacetGroup(
                  title: group.$2,
                  options: group.$1 == 'status'
                      ? leadStatuses.entries
                            .map(
                              (e) => <String, dynamic>{
                                'value': e.key,
                                'label': e.value,
                              },
                            )
                            .toList()
                      : widget.facets?.options(group.$3) ?? [],
                  selected: filters[group.$1] ?? {},
                  label: (j) => str(j['label']).isNotEmpty
                      ? str(j['label'])
                      : group.$1 == 'category'
                      ? categoryLabel(str(j['value']))
                      : str(j['value']),
                  onToggle: (v) => _toggle(group.$1, v),
                ),
              const SizedBox(height: 12),
              const Text(
                'Avaliação mínima',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 5),
              Wrap(
                spacing: 7,
                children: [
                  for (final v in [null, 3.0, 3.5, 4.0, 4.5, 5.0])
                    ChoiceChip(
                      label: Text(
                        v == null ? 'Todas' : '${v.toStringAsFixed(1)} ★',
                      ),
                      selected: rating == v,
                      onSelected: (_) => setState(() => rating = v),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'WhatsApp',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final v in [null, true, false])
                    ChoiceChip(
                      label: Text(
                        v == null
                            ? 'Todos'
                            : v
                            ? 'Com WhatsApp'
                            : 'Sem WhatsApp',
                      ),
                      selected: whatsapp == v,
                      onSelected: (_) => setState(() => whatsapp = v),
                    ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.pop(
                c,
                LeadQuery(
                  search: widget.query.search,
                  filters: filters,
                  rating: rating,
                  whatsapp: whatsapp,
                ),
              ),
              child: const Text('Aplicar filtros'),
            ),
          ),
        ),
      ],
    ),
  );
}

class _FacetGroup extends StatefulWidget {
  const _FacetGroup({
    required this.title,
    required this.options,
    required this.selected,
    required this.label,
    required this.onToggle,
  });
  final String title;
  final List<JsonMap> options;
  final Set<String> selected;
  final String Function(JsonMap) label;
  final ValueChanged<String> onToggle;
  @override
  State<_FacetGroup> createState() => _FacetGroupState();
}

class _FacetGroupState extends State<_FacetGroup> {
  String search = '';
  int visible = 30;
  @override
  Widget build(BuildContext c) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: Text(
      widget.title,
      style: const TextStyle(fontWeight: FontWeight.w600),
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.selected.isNotEmpty)
          Text(
            '${widget.selected.length}',
            style: const TextStyle(color: emerald),
          ),
        const Icon(Icons.expand_more),
      ],
    ),
    children: [
      if (widget.options.length > 9)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextField(
            onChanged: (s) => setState(() {
              search = s.toLowerCase();
              visible = 30;
            }),
            decoration: const InputDecoration(
              hintText: 'Buscar opção',
              isDense: true,
              prefixIcon: Icon(Icons.search),
            ),
          ),
        ),
      if (widget.options.isEmpty)
        const Padding(
          padding: EdgeInsets.all(10),
          child: Text('Nenhuma opção disponível.'),
        ),
      for (final j
          in widget.options
              .where((j) => widget.label(j).toLowerCase().contains(search))
              .take(visible))
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(widget.label(j)),
          secondary: j['count'] == null
              ? null
              : Text(
                  str(j['count']),
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
          value: widget.selected.contains(str(j['value'])),
          onChanged: (_) => widget.onToggle(str(j['value'])),
        ),
      if (widget.options
              .where((j) => widget.label(j).toLowerCase().contains(search))
              .length >
          visible)
        TextButton(
          onPressed: () => setState(() => visible += 30),
          child: const Text('Ver mais opções'),
        ),
    ],
  );
}

class _EditDialog extends StatefulWidget {
  const _EditDialog({required this.lead, required this.onSave});
  final Lead lead;
  final Future<bool> Function(JsonMap) onSave;
  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  final form = GlobalKey<FormState>();
  static const fields = <String, String>{
    'name': 'Nome',
    'trade_name': 'Nome fantasia',
    'phone': 'Telefone',
    'phone_secondary': 'Telefone secundário',
    'email': 'E-mail',
    'website': 'Site',
    'address': 'Endereço',
    'city': 'Cidade',
    'state': 'UF',
    'zip_code': 'CEP',
    'category': 'Categoria',
    'subcategory': 'Subcategoria',
    'tags': 'Tags (separadas por vírgula)',
    'notes': 'Notas',
  };
  final ctrls = <String, TextEditingController>{};
  final initial = <String, String>{};
  late String status;
  bool busy = false, failed = false;
  @override
  void initState() {
    super.initState();
    status = widget.lead.status;
    for (final key in fields.keys) {
      final aliases = {
        'address': 'address_street',
        'city': 'address_city',
        'state': 'address_state',
        'zip_code': 'address_zip',
      };
      final val = key == 'tags'
          ? widget.lead.tags.join(', ')
          : str(widget.lead.data[key] ?? widget.lead.data[aliases[key]]);
      initial[key] = val;
      ctrls[key] = TextEditingController(text: val);
    }
  }

  @override
  void dispose() {
    for (final c in ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (busy || failed || form.currentState?.validate() != true) return;
    final patch = <String, dynamic>{};
    for (final e in ctrls.entries) {
      final val = e.value.text.trim();
      if (val == initial[e.key]?.trim()) continue;
      patch[e.key] = e.key == 'tags'
          ? leadTags(val)
          : val.isEmpty
          ? null
          : e.key == 'state'
          ? val.toUpperCase()
          : val;
    }
    if (status != widget.lead.status) patch['status'] = status;
    if (patch.isEmpty) {
      Navigator.pop(context);
      return;
    }
    setState(() => busy = true);
    final ok = await widget.onSave(patch);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() {
        busy = false;
        failed = true;
      });
    }
  }

  Widget _field(String key) => TextFormField(
    key: Key('edit-$key'),
    controller: ctrls[key],
    enabled: !busy,
    decoration: InputDecoration(
      labelText: fields[key],
      counterText: key == 'state' ? '' : null,
    ),
    maxLines: key == 'notes' ? 3 : 1,
    maxLength: key == 'state' ? 2 : null,
    keyboardType: key.contains('phone')
        ? TextInputType.phone
        : key == 'email'
        ? TextInputType.emailAddress
        : TextInputType.text,
    validator: (v) {
      if (key == 'name' && (v ?? '').trim().isEmpty) return 'Informe o nome';
      if (key == 'email' &&
          (v ?? '').trim().isNotEmpty &&
          !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(v!.trim())) {
        return 'E-mail inválido';
      }
      if (key == 'state' &&
          (v ?? '').trim().isNotEmpty &&
          !RegExp(r'^[A-Za-z]{2}$').hasMatch(v!.trim())) {
        return 'Use duas letras';
      }
      return null;
    },
  );

  Widget _formSection(
    String title,
    List<String> keys,
    double width,
    bool wide,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: emerald,
        ),
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final key in keys)
            SizedBox(
              width: !wide || ['address', 'tags', 'notes'].contains(key)
                  ? width
                  : (width - 12) / 2,
              child: _field(key),
            ),
        ],
      ),
      const SizedBox(height: 20),
    ],
  );

  @override
  Widget build(BuildContext c) => PopScope(
    canPop: !busy,
    child: Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 790),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 17, 20, 16),
          child: Column(
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Editar contato',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Fechar edição',
                    onPressed: busy ? null : () => Navigator.pop(c),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (failed)
                const _Banner(
                  'O servidor não confirmou a gravação. Seus campos continuam aqui; copie o necessário e confira a ficha antes de tentar novamente.',
                  error: true,
                ),
              Expanded(
                child: Form(
                  key: form,
                  child: LayoutBuilder(
                    builder: (c, bounds) {
                      final width = bounds.maxWidth, wide = width >= 540;
                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(2, 6, 2, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            DropdownButtonFormField<String>(
                              initialValue: status,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Status',
                              ),
                              items: [
                                for (final s in {
                                  ...leadStatuses,
                                  if (!leadStatuses.containsKey(status))
                                    status: status,
                                }.entries)
                                  DropdownMenuItem(
                                    value: s.key,
                                    child: Text(s.value),
                                  ),
                              ],
                              onChanged: busy || failed
                                  ? null
                                  : (v) => setState(() => status = v!),
                            ),
                            const SizedBox(height: 20),
                            _formSection(
                              'Identificação',
                              ['name', 'trade_name', 'category', 'subcategory'],
                              width - 4,
                              wide,
                            ),
                            _formSection(
                              'Contato',
                              ['phone', 'phone_secondary', 'email', 'website'],
                              width - 4,
                              wide,
                            ),
                            _formSection(
                              'Localização',
                              ['address', 'city', 'state', 'zip_code'],
                              width - 4,
                              wide,
                            ),
                            _formSection(
                              'Acompanhamento',
                              ['tags', 'notes'],
                              width - 4,
                              wide,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: busy ? null : () => Navigator.pop(c),
                      child: const Text('Fechar'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: busy || failed ? null : _save,
                      child: Text(busy ? 'Salvando…' : 'Salvar'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _BulkDialog extends StatefulWidget {
  const _BulkDialog();
  @override
  State<_BulkDialog> createState() => _BulkDialogState();
}

class _BulkDialogState extends State<_BulkDialog> {
  String? status;
  final category = TextEditingController(),
      subcategory = TextEditingController(),
      tags = TextEditingController(),
      notes = TextEditingController();
  bool useCategory = false,
      useSubcategory = false,
      useTags = false,
      useNotes = false;
  @override
  void dispose() {
    category.dispose();
    subcategory.dispose();
    tags.dispose();
    notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => AlertDialog(
    title: const Text('Editar selecionados'),
    content: SizedBox(
      width: 430,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Escolha somente os campos que deseja substituir.',
              style: TextStyle(color: muted),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: status,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Status'),
              items: [
                const DropdownMenuItem(
                  value: null,
                  child: Text('Manter atual'),
                ),
                for (final s in leadStatuses.entries)
                  DropdownMenuItem(value: s.key, child: Text(s.value)),
              ],
              onChanged: (s) => setState(() => status = s),
            ),
            for (final v in [
              ('Categoria', category, useCategory),
              ('Subcategoria', subcategory, useSubcategory),
              ('Tags', tags, useTags),
              ('Notas', notes, useNotes),
            ]) ...[
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Substituir ${v.$1.toLowerCase()}'),
                value: v.$3,
                onChanged: (b) => setState(() {
                  switch (v.$1) {
                    case 'Categoria':
                      useCategory = b!;
                    case 'Subcategoria':
                      useSubcategory = b!;
                    case 'Tags':
                      useTags = b!;
                    case 'Notas':
                      useNotes = b!;
                  }
                }),
              ),
              if (v.$3)
                TextField(
                  controller: v.$2,
                  decoration: InputDecoration(
                    labelText: v.$1,
                    hintText: 'Vazio para limpar',
                  ),
                ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(c),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed:
            status == null &&
                !useCategory &&
                !useSubcategory &&
                !useTags &&
                !useNotes
            ? null
            : () => Navigator.pop(c, <String, dynamic>{
                if (status != null) 'status': status,
                if (useCategory)
                  'category': category.text.trim().isEmpty
                      ? null
                      : category.text.trim(),
                if (useSubcategory)
                  'subcategory': subcategory.text.trim().isEmpty
                      ? null
                      : subcategory.text.trim(),
                if (useTags) 'tags': leadTags(tags.text),
                if (useNotes)
                  'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
              }),
        child: const Text('Revisar'),
      ),
    ],
  );
}
