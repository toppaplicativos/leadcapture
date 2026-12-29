part of 'page.dart';

class _AutoBar extends StatelessWidget {
  const _AutoBar({
    required this.state,
    required this.onAuto,
    required this.onRecover,
  });
  final RadarController state;
  final VoidCallback onAuto, onRecover;
  @override
  Widget build(BuildContext context) {
    final active = state.autoArmed, started = state.runId != null;
    final blocked = state.uncertain || !state.operationsReady;
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: active ? const Color(0xffedf9f2) : Colors.white,
        border: Border.all(color: active ? emerald : line),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            active ? Icons.bolt : Icons.auto_awesome_outlined,
            color: active ? emerald : muted,
            size: 20,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  active
                      ? state.writing
                            ? 'Capturando…'
                            : state.loading
                            ? 'Explorando…'
                            : 'Auto-captura ativa'
                      : started
                      ? state.autoRemaining <= 0
                            ? 'Limite atingido'
                            : 'Auto-captura pausada'
                      : 'Auto-captura',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    color: active ? emerald : Colors.black87,
                  ),
                ),
                Text(
                  blocked
                      ? 'Recibo em conferência'
                      : started
                      ? '${state.autoProcessed}/${state.autoLimit} processados · ${state.autoCreated} novos'
                      : 'Capture ao explorar, com limite.',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: muted),
                ),
                if (started && state.autoNote != null)
                  Text(
                    state.autoNote!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10, color: muted),
                  ),
                if (started)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: LinearProgressIndicator(
                      value: (state.autoProcessed / state.autoLimit)
                          .clamp(0, 1)
                          .toDouble(),
                      color: emerald,
                      backgroundColor: line,
                      minHeight: 3,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 7),
          if (blocked && !active)
            TextButton(
              onPressed: state.recovering || state.writing ? null : onRecover,
              child: const Text('Consultar'),
            )
          else
            FilledButton.icon(
              onPressed: active || state.canArm ? onAuto : null,
              icon: Icon(active ? Icons.pause : Icons.play_arrow, size: 16),
              label: Text(
                active
                    ? 'Pausar'
                    : started
                    ? 'Nova sessão'
                    : 'Configurar',
              ),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                backgroundColor: active ? Colors.black87 : emerald,
              ),
            ),
        ],
      ),
    );
  }
}

class _AutoDialog extends StatefulWidget {
  const _AutoDialog({
    required this.canValidate,
    required this.brand,
    this.onHub,
  });
  final bool canValidate;
  final String brand;
  final VoidCallback? onHub;
  @override
  State<_AutoDialog> createState() => _AutoDialogState();
}

class _AutoDialogState extends State<_AutoDialog> {
  int limit = 10;
  bool validate = false, prepare = false;
  final template = TextEditingController(
    text:
        'Olá, {empresa}! Vi seu negócio no segmento de {segmento}. Podemos conversar sobre uma oportunidade?',
  );
  @override
  void dispose() {
    template.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    constraints: const BoxConstraints(maxWidth: 480),
    backgroundColor: Colors.white,
    scrollable: true,
    title: const Text('Auto-captura do Radar'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Organização: ${widget.brand}',
          style: const TextStyle(fontSize: 12, color: muted),
        ),
        const SizedBox(height: 12),
        const Text(
          'Limite de contatos processados',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final n in [10, 25, 50])
              ChoiceChip(
                label: Text('$n'),
                selected: limit == n,
                onSelected: (_) => setState(() => limit = n),
              ),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          'O Radar captura novos contatos no CRM ao explorar a área. A sessão termina em 15 minutos, no limite ou ao pausar/sair.',
        ),
        if (widget.canValidate)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Validar WhatsApp'),
            subtitle: const Text(
              'Consulta de número pela organização. Validações já solicitadas podem concluir após pausa.',
            ),
            value: validate,
            onChanged: (v) => setState(() => validate = v),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Preparar abordagem'),
          subtitle: const Text(
            'Cria rascunhos para copiar e revisar, sem disparo.',
          ),
          value: prepare,
          onChanged: (v) => setState(() => prepare = v),
        ),
        if (prepare)
          TextField(
            controller: template,
            onChanged: (_) => setState(() {}),
            maxLength: 300,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Modelo da mensagem',
              helperText: 'Use {empresa} e {segmento}.',
              border: OutlineInputBorder(),
            ),
          ),
        const SizedBox(height: 8),
        const DecoratedBox(
          decoration: BoxDecoration(
            color: Color(0xffedf9f2),
            borderRadius: BorderRadius.all(Radius.circular(10)),
          ),
          child: Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'Nenhuma mensagem, campanha ou distribuição será iniciada. O Hub mantém as próprias regras.',
              style: TextStyle(fontSize: 12, color: emerald),
            ),
          ),
        ),
        if (widget.onHub != null)
          TextButton.icon(
            onPressed: widget.onHub,
            icon: const Icon(Icons.open_in_new, size: 15),
            label: const Text('Abrir Hub de automações'),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: prepare && template.text.trim().length < 5
            ? null
            : () => Navigator.pop(context, (
                limit: limit,
                validate: validate,
                template: prepare ? template.text.trim() : null,
              )),
        style: FilledButton.styleFrom(backgroundColor: emerald),
        child: const Text('Iniciar auto-captura'),
      ),
    ],
  );
}

class _Controls extends StatelessWidget {
  const _Controls({
    required this.state,
    required this.queryField,
    required this.onLocation,
    required this.onFilters,
    required this.continuous,
    required this.onContinuous,
  });
  final RadarController state;
  final TextEditingController queryField;
  final VoidCallback onLocation, onFilters, onContinuous;
  final bool continuous;
  @override
  Widget build(BuildContext context) {
    final enabled = !state.writing && !state.uncertain;
    final field = TextField(
      controller: queryField,
      enabled: enabled,
      maxLength: 120,
      onChanged: state.updateQuery,
      onSubmitted: (_) {
        if (state.canSearch) state.search();
      },
      decoration: const InputDecoration(
        hintText: 'Segmento ou empresa',
        prefixIcon: Icon(Icons.search, size: 21),
        counterText: '',
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 13),
      ),
    );
    final location = OutlinedButton.icon(
      onPressed: enabled ? onLocation : null,
      icon: Icon(
        state.place == null
            ? Icons.location_on_outlined
            : Icons.check_circle_outline,
        size: 19,
        color: state.place != null ? emerald : muted,
      ),
      label: Text(
        state.location.isEmpty ? 'Local' : state.location,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      style: OutlinedButton.styleFrom(
        alignment: Alignment.centerLeft,
        backgroundColor: Colors.white,
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
    );
    final filter = OutlinedButton.icon(
      onPressed: enabled ? onFilters : null,
      icon: const Icon(Icons.tune, size: 18),
      label: Text(
        '${state.filters.radius / 1000 == state.filters.radius ~/ 1000 ? state.filters.radius ~/ 1000 : state.filters.radius / 1000} km',
      ),
      style: OutlinedButton.styleFrom(
        backgroundColor: Colors.white,
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
    );
    final search = FilledButton.icon(
      onPressed: state.canSearch && !state.loading
          ? () {
              FocusManager.instance.primaryFocus?.unfocus();
              state.search();
            }
          : null,
      icon: state.loading
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : const Icon(Icons.radar, size: 20),
      label: Text(state.loading ? 'Buscando' : 'Explorar'),
      style: FilledButton.styleFrom(
        backgroundColor: emerald,
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
    );
    return LayoutBuilder(
      builder: (c, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (box.maxWidth >= 760)
            Row(
              children: [
                Expanded(flex: 3, child: field),
                const SizedBox(width: 8),
                Expanded(flex: 3, child: location),
                const SizedBox(width: 8),
                filter,
                const SizedBox(width: 8),
                search,
              ],
            )
          else ...[
            field,
            const SizedBox(height: 7),
            Row(
              children: [
                Expanded(child: location),
                const SizedBox(width: 6),
                filter,
                const SizedBox(width: 6),
                search,
              ],
            ),
          ],
          const SizedBox(height: 7),
          SizedBox(
            height: 30,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Tooltip(
                    message:
                        'Explorar ao mover o mapa. Não captura nem envia mensagens.',
                    child: ActionChip(
                      avatar: Icon(
                        continuous ? Icons.pause : Icons.play_arrow,
                        size: 15,
                        color: continuous ? emerald : muted,
                      ),
                      label: Text(
                        continuous ? 'Radar contínuo' : 'Ao mover',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: continuous ? emerald : muted,
                        ),
                      ),
                      backgroundColor: continuous
                          ? const Color(0xffe4f6ec)
                          : Colors.white,
                      side: BorderSide(color: continuous ? emerald : line),
                      visualDensity: VisualDensity.compact,
                      onPressed: enabled ? onContinuous : null,
                    ),
                  ),
                ),
                for (final s in const [
                  'Restaurante',
                  'Dentista',
                  'Academia',
                  'Salão',
                  'Imobiliária',
                  'Pet shop',
                  'Oficina',
                  'Farmácia',
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: Colors.white,
                      side: const BorderSide(color: line),
                      label: Text(s, style: const TextStyle(fontSize: 11)),
                      onPressed: enabled
                          ? () {
                              queryField.text = s;
                              state.updateQuery(s);
                            }
                          : null,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Status extends StatelessWidget {
  const _Status({required this.item});
  final RadarProspect item;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: item.captured ? const Color(0xffe3effb) : const Color(0xffffece8),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      item.captured ? 'Captado' : 'Novo',
      style: TextStyle(
        color: item.captured
            ? const Color(0xff255b93)
            : const Color(0xff9e4036),
        fontSize: 10,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 4),
      Text(label, style: const TextStyle(fontSize: 11, color: muted)),
    ],
  );
}

class _Results extends StatelessWidget {
  const _Results({
    required this.state,
    required this.onDetail,
    required this.onCapture,
    required this.onReconcile,
    required this.onCloseOperation,
  });
  final RadarController state;
  final ValueChanged<RadarProspect> onDetail;
  final VoidCallback onCapture, onReconcile, onCloseOperation;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(18),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 7),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Resultados',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Wrap(
                      spacing: 10,
                      children: [
                        _LegendDot(
                          color: const Color(0xffed776f),
                          label:
                              '${state.newCount} ${state.newCount == 1 ? 'novo' : 'novos'}',
                        ),
                        _LegendDot(
                          color: const Color(0xff4388cf),
                          label:
                              '${state.items.length - state.newCount} captados',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (state.newCount > 0 && !state.changed)
                TextButton(
                  onPressed:
                      state.writing ||
                          state.uncertain ||
                          state.stale ||
                          state.loading
                      ? null
                      : state.selectAll,
                  child: Text(
                    state.selected.length == state.newCount
                        ? 'Limpar'
                        : 'Selecionar todos',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1, color: line),
        if (state.receipt != null)
          Container(
            padding: const EdgeInsets.all(9),
            color: const Color(0xffeaf7ee),
            child: Text(
              '${state.receipt!.created} ${state.receipt!.created == 1 ? 'novo' : 'novos'} · ${state.receipt!.existing} ${state.receipt!.existing == 1 ? 'existente' : 'existentes'} · ${state.receipt!.unconfirmed} sem confirmação${state.receipt!.validation > 0 ? ' · ${state.receipt!.validation} validações solicitadas' : ''}',
              style: const TextStyle(
                fontSize: 11,
                color: emerald,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        if (state.notice != null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              state.notice!,
              style: const TextStyle(fontSize: 11, color: muted),
            ),
          ),
        if (state.stale)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              'Resultados desatualizados. Explore novamente antes de capturar.',
              style: TextStyle(fontSize: 11, color: muted),
            ),
          ),
        Expanded(
          child: state.loading
              ? ListView(
                  padding: const EdgeInsets.all(12),
                  children: List.generate(
                    4,
                    (i) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Container(
                        height: 54,
                        decoration: BoxDecoration(
                          color: canvas,
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                )
              : state.changed || state.items.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.radar, size: 30, color: muted),
                        const SizedBox(height: 6),
                        Text(
                          state.changed && state.center != null
                              ? 'Busque nesta área para atualizar os resultados.'
                              : state.searched
                              ? 'Nenhum resultado com esses filtros.'
                              : 'Escolha o local e explore um segmento.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 12, color: muted),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  itemCount: state.items.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: line),
                  itemBuilder: (c, i) {
                    final item = state.items[i],
                        selected = state.selected.contains(item.id);
                    return Row(
                      children: [
                        Checkbox(
                          value: selected || item.captured,
                          onChanged:
                              item.captured ||
                                  state.writing ||
                                  state.uncertain ||
                                  state.stale
                              ? null
                              : (_) => state.toggle(item),
                          activeColor: emerald,
                          visualDensity: VisualDensity.compact,
                        ),
                        Expanded(
                          child: InkWell(
                            onTap: () => onDetail(item),
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          item.name,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      _Status(item: item),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    item.address.isEmpty
                                        ? item.category
                                        : item.address,
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: muted,
                                    ),
                                  ),
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.star,
                                        color: Colors.amber,
                                        size: 13,
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        '${item.rating.toStringAsFixed(1)} (${item.reviews})',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: muted,
                                        ),
                                      ),
                                      if (item.phone.isNotEmpty) ...[
                                        const SizedBox(width: 9),
                                        const Icon(
                                          Icons.phone_outlined,
                                          size: 13,
                                          color: muted,
                                        ),
                                      ],
                                      if (item.website.isNotEmpty) ...[
                                        const SizedBox(width: 8),
                                        const Icon(
                                          Icons.language,
                                          size: 13,
                                          color: muted,
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Detalhes de ${item.name}',
                          onPressed: () => onDetail(item),
                          icon: const Icon(
                            Icons.chevron_right,
                            size: 18,
                            color: muted,
                          ),
                        ),
                      ],
                    );
                  },
                ),
        ),
        if (state.uncertain)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton(
                  onPressed: state.recovering || state.writing
                      ? null
                      : onReconcile,
                  child: const Text('Consultar recibo'),
                ),
                if (state.pendingId != null &&
                    state.operation?.status != 'running')
                  TextButton(
                    onPressed: state.recovering || state.writing
                        ? null
                        : onCloseOperation,
                    child: Text(
                      state.operation?.status == 'review'
                          ? 'Conferi no CRM'
                          : 'Encerrar tentativa',
                    ),
                  ),
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.all(9),
            child: FilledButton.icon(
              onPressed: state.canCapture ? onCapture : null,
              icon: state.writing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_task, size: 18),
              label: Text(
                state.writing
                    ? 'Capturando…'
                    : state.autoArmed
                    ? 'Auto-captura em andamento'
                    : state.selected.isEmpty
                    ? 'Capturar selecionados'
                    : 'Capturar ${state.selected.length} no CRM',
              ),
              style: FilledButton.styleFrom(
                backgroundColor: emerald,
                minimumSize: const Size(0, 42),
              ),
            ),
          ),
      ],
    ),
  );
}

class _LocationPicker extends StatefulWidget {
  const _LocationPicker({required this.state});
  final RadarController state;
  @override
  State<_LocationPicker> createState() => _LocationPickerState();
}

class _LocationPickerState extends State<_LocationPicker> {
  late final field = TextEditingController(text: widget.state.location);
  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: Colors.white,
    title: const Text('Escolher local'),
    content: SizedBox(
      width: 420,
      height:
          (MediaQuery.sizeOf(context).height -
                  MediaQuery.viewInsetsOf(context).bottom -
                  220)
              .clamp(120, 340)
              .toDouble(),
      child: Column(
        children: [
          TextField(
            controller: field,
            autofocus: true,
            onChanged: (v) {
              widget.state.cancelLookup();
            },
            onSubmitted: (_) {
              widget.state.lookup(field.text);
            },
            decoration: InputDecoration(
              hintText: 'Cidade, bairro ou endereço',
              suffixIcon: IconButton(
                tooltip: 'Buscar local',
                icon: const Icon(Icons.search),
                onPressed: () => widget.state.lookup(field.text),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListenableBuilder(
              listenable: widget.state,
              builder: (c, _) {
                final s = widget.state;
                if (s.locating) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (s.locationError != null) {
                  return Center(child: Text(s.locationError!));
                }
                if (s.choices.isEmpty) {
                  return const Center(
                    child: Text(
                      'Digite um local e toque na lupa. Você também pode escolher uma área no mapa.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: muted),
                    ),
                  );
                }
                return ListView(
                  children: [
                    for (final p in s.choices)
                      ListTile(
                        leading: const Icon(Icons.location_on_outlined),
                        title: Text(p.label),
                        onTap: () => Navigator.pop(context, p),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Fechar'),
      ),
    ],
  );
}

class _FiltersDialog extends StatefulWidget {
  const _FiltersDialog({required this.initial});
  final RadarFilters initial;
  @override
  State<_FiltersDialog> createState() => _FiltersDialogState();
}

class _FiltersDialogState extends State<_FiltersDialog> {
  late int radius = widget.initial.radius,
      limit = widget.initial.limit,
      reviews = widget.initial.reviews;
  late double rating = widget.initial.rating;
  late bool newOnly = widget.initial.newOnly,
      phone = widget.initial.phone,
      website = widget.initial.website;
  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: Colors.white,
    title: const Text('Refinar área'),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Raio · ${radius / 1000} km',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            Slider(
              value: radius.toDouble().clamp(100, 50000),
              min: 100,
              max: 50000,
              divisions: 499,
              onChanged: (v) => setState(() => radius = v.round()),
              activeColor: emerald,
            ),
            Text('Até $limit empresas'),
            Slider(
              value: limit.toDouble(),
              min: 1,
              max: 40,
              divisions: 39,
              onChanged: (v) => setState(() => limit = v.round()),
              activeColor: emerald,
            ),
            Text('Nota mínima · ${rating.toStringAsFixed(1)}'),
            Slider(
              value: rating,
              min: 0,
              max: 5,
              divisions: 10,
              onChanged: (v) => setState(() => rating = v),
              activeColor: emerald,
            ),
            DropdownButtonFormField<int>(
              initialValue: {0, 10, 25, 50, 100, 250, reviews}.contains(reviews)
                  ? reviews
                  : 0,
              decoration: const InputDecoration(
                labelText: 'Mínimo de avaliações',
              ),
              items: {0, 10, 25, 50, 100, 250, reviews}
                  .map(
                    (v) => DropdownMenuItem(
                      value: v,
                      child: Text(v == 0 ? 'Qualquer quantidade' : '$v+'),
                    ),
                  )
                  .toList(),
              onChanged: (v) => setState(() => reviews = v ?? 0),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Só novos contatos'),
              value: newOnly,
              onChanged: (v) => setState(() => newOnly = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Com telefone'),
              value: phone,
              onChanged: (v) => setState(() => phone = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Com site'),
              value: website,
              onChanged: (v) => setState(() => website = v),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(
          context,
          RadarFilters(
            radius: radius,
            limit: limit,
            reviews: reviews,
            rating: rating,
            newOnly: newOnly,
            phone: phone,
            website: website,
          ),
        ),
        child: const Text('Aplicar'),
      ),
    ],
  );
}

class _CaptureDialog extends StatefulWidget {
  const _CaptureDialog({
    required this.count,
    required this.brand,
    required this.canValidate,
  });
  final int count;
  final String brand;
  final bool canValidate;
  @override
  State<_CaptureDialog> createState() => _CaptureDialogState();
}

class _CaptureDialogState extends State<_CaptureDialog> {
  bool validate = false;
  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: Colors.white,
    constraints: const BoxConstraints(maxWidth: 480),
    title: Text(
      widget.count == 1
          ? 'Capturar 1 contato?'
          : 'Capturar ${widget.count} contatos?',
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'CRM de ${widget.brand}. Nenhuma mensagem, campanha ou distribuição será iniciada.',
        ),
        if (widget.canValidate)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Validar WhatsApp após cadastro'),
            subtitle: const Text('Consulta de número, sem mensagem.'),
            value: validate,
            onChanged: (v) => setState(() => validate = v),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, validate),
        child: const Text('Confirmar'),
      ),
    ],
  );
}
