part of 'dialog.dart';

class _Steps extends StatelessWidget {
  const _Steps({required this.step});
  final int step;
  @override
  Widget build(BuildContext c) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 4, 18, 14),
    child: Row(
      children: [
        for (final item in const [
          (0, 'Fonte'),
          (1, 'Revisão'),
          (2, 'Conclusão'),
        ]) ...[
          if (item.$1 != 0)
            Container(
              width: 12,
              height: 1,
              color: item.$1 <= step ? emerald : line,
            ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: item.$1 <= step ? const Color(0xffe4efe8) : canvas,
                  ),
                  child: item.$1 < step
                      ? const Icon(Icons.check, size: 14, color: emerald)
                      : Text(
                          '${item.$1 + 1}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: item.$1 == step ? emerald : muted,
                          ),
                        ),
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    item.$2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: item.$1 == step
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: item.$1 == step ? emerald : muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    ),
  );
}

class _SourceOptions extends StatelessWidget {
  const _SourceOptions({
    required this.source,
    required this.onSelect,
    required this.cameraAvailable,
  });
  final ImportSource source;
  final ValueChanged<ImportSource> onSelect;
  final bool cameraAvailable;
  @override
  Widget build(BuildContext c) => LayoutBuilder(
    builder: (c, b) {
      final narrow = b.maxWidth < 270;
      final items = [
        (
          ImportSource.text,
          'Texto',
          Icons.text_snippet_outlined,
          'Colar uma lista',
        ),
        (
          ImportSource.sheet,
          'Planilha',
          Icons.table_chart_outlined,
          'CSV ou Excel',
        ),
        (
          ImportSource.documents,
          'Imagem ou PDF',
          Icons.image_outlined,
          'Arquivos em lote',
        ),
        (ImportSource.camera, 'Foto', Icons.camera_alt_outlined, 'Câmera'),
      ];
      final columns = narrow
          ? 1
          : b.maxWidth >= 610
          ? 4
          : 2;
      final width = (b.maxWidth - (columns - 1) * 8) / columns;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final item in items)
            SizedBox(
              width: width,
              child: InkWell(
                key: ValueKey('import-source-${item.$1.name}'),
                borderRadius: BorderRadius.circular(13),
                onTap: () => onSelect(item.$1),
                child: Semantics(
                  selected: source == item.$1,
                  button: true,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: source == item.$1
                          ? const Color(0xffe8f1eb)
                          : Colors.white,
                      border: Border.all(
                        color: source == item.$1 ? emerald : line,
                      ),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          item.$3,
                          size: 23,
                          color: source == item.$1 ? emerald : muted,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.$2,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                item.$1 == ImportSource.camera &&
                                        !cameraAvailable
                                    ? 'Dispositivo móvel'
                                    : item.$4,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: muted,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _QuietNote extends StatelessWidget {
  const _QuietNote(this.text);
  final String text;
  @override
  Widget build(BuildContext c) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Icon(Icons.shield_outlined, size: 18, color: emerald),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          text,
          style: const TextStyle(color: muted, fontSize: 12, height: 1.45),
        ),
      ),
    ],
  );
}

enum _BannerKind { warning, error }

class _ImportBanner extends StatelessWidget {
  const _ImportBanner(this.text, {required this.kind});
  final String text;
  final _BannerKind kind;
  @override
  Widget build(BuildContext c) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: kind == _BannerKind.error
          ? const Color(0xffffefec)
          : const Color(0xfffff6e6),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.info_outline,
          size: 19,
          color: kind == _BannerKind.error
              ? Colors.red.shade700
              : Colors.orange.shade800,
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 12))),
      ],
    ),
  );
}

class _Warnings extends StatelessWidget {
  const _Warnings({required this.items, this.title = 'Avisos da análise'});
  final List<String> items;
  final String title;
  @override
  Widget build(BuildContext c) => Container(
    decoration: BoxDecoration(
      color: const Color(0xfffff7e9),
      borderRadius: BorderRadius.circular(12),
    ),
    child: ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: 12),
      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      leading: Icon(
        Icons.info_outline,
        size: 19,
        color: Colors.orange.shade800,
      ),
      title: Text(
        '$title (${items.length})',
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      children: [
        for (final s in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(s, style: const TextStyle(fontSize: 12)),
            ),
          ),
      ],
    ),
  );
}

class _ImportMetrics extends StatelessWidget {
  const _ImportMetrics({
    required this.total,
    required this.newLeads,
    required this.duplicates,
    required this.withoutPhone,
    required this.withInterest,
  });
  final int total, newLeads, duplicates, withoutPhone, withInterest;
  @override
  Widget build(BuildContext c) => Column(
    children: [
      Row(
        children: [
          Expanded(child: _MetricCard('Total', total, ink)),
          const SizedBox(width: 6),
          Expanded(child: _MetricCard('Novos', newLeads, emerald)),
          const SizedBox(width: 6),
          Expanded(
            child: _MetricCard(
              'Duplicados',
              duplicates,
              Colors.orange.shade800,
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: Text(
              '$withoutPhone sem telefone',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ),
          Text(
            '$withInterest com interesse',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
        ],
      ),
    ],
  );
}

class _MetricCard extends StatelessWidget {
  const _MetricCard(this.label, this.value, this.color);
  final String label;
  final int value;
  final Color color;
  @override
  Widget build(BuildContext c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
    decoration: BoxDecoration(
      color: const Color(0xfff8faf8),
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      children: [
        Text(
          '$value',
          style: TextStyle(
            color: color,
            fontSize: 23,
            fontWeight: FontWeight.w700,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: muted, fontSize: 11),
        ),
      ],
    ),
  );
}

class _ReviewRow extends StatelessWidget {
  const _ReviewRow({
    required this.lead,
    required this.skipDuplicates,
    required this.onEdit,
    required this.onRemove,
    required this.onInclude,
  });
  final ImportLead lead;
  final bool skipDuplicates;
  final VoidCallback onEdit, onRemove;
  final ValueChanged<bool> onInclude;
  @override
  Widget build(BuildContext c) {
    final duplicate = lead.duplicateOf != null;
    final skipped = skipDuplicates && lead.duplicate;
    final name = lead.name.trim().isEmpty ? 'Sem nome' : lead.name;
    final warning = lead.warnings
        .where(
          (w) => !RegExp(
            r'^(duplicado de|repetido no proprio lote|email repetido no lote)',
            caseSensitive: false,
          ).hasMatch(w),
        )
        .toList();
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: skipped ? const Color(0xfffffbf2) : Colors.white,
        border: Border.all(color: skipped ? const Color(0xffead6af) : line),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 39,
                height: 39,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: skipped
                      ? const Color(0xffffedca)
                      : const Color(0xffe8f1eb),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  name.characters.first.toUpperCase(),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: skipped ? Colors.orange.shade800 : emerald,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if ((lead.fields['company'] ?? '').isNotEmpty)
                      Text(
                        lead.fields['company']!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 6,
                      runSpacing: 5,
                      children: [
                        _Pill(
                          skipped
                              ? 'Duplicado · ignorado'
                              : duplicate
                              ? 'Duplicado · incluir'
                              : lead.valid
                              ? 'Novo'
                              : 'Incompleto',
                          skipped || duplicate
                              ? Colors.orange.shade800
                              : lead.valid
                              ? emerald
                              : muted,
                        ),
                        if (lead.temperature != null)
                          _Pill(
                            lead.temperature!,
                            lead.temperature == 'quente'
                                ? Colors.red.shade700
                                : lead.temperature == 'morno'
                                ? Colors.orange.shade800
                                : Colors.blue.shade700,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Editar $name',
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 19),
              ),
              IconButton(
                tooltip: 'Retirar $name',
                onPressed: onRemove,
                icon: const Icon(Icons.delete_outline, size: 19, color: muted),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (lead.phone.isNotEmpty)
            _ContactLine(Icons.phone_outlined, lead.phone),
          if (lead.email.isNotEmpty)
            _ContactLine(Icons.mail_outline, lead.email),
          if (lead.phone.isEmpty && lead.email.isEmpty)
            const _ContactLine(Icons.info_outline, 'Sem telefone ou e-mail'),
          if ((lead.fields['interest'] ?? '').isNotEmpty)
            _ContactLine(Icons.interests_outlined, lead.fields['interest']!),
          if ((lead.fields['city'] ?? '').isNotEmpty ||
              (lead.fields['state'] ?? '').isNotEmpty)
            _ContactLine(
              Icons.location_on_outlined,
              [
                lead.fields['city'],
                lead.fields['state'],
              ].where((v) => v != null && v.isNotEmpty).join(' · '),
            ),
          if (lead.tags.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 5,
              runSpacing: 4,
              children: [
                for (final tag in lead.tags.take(5)) _Pill(tag, muted),
                if (lead.tags.length > 5)
                  _Pill('+${lead.tags.length - 5}', muted),
              ],
            ),
          ],
          if (warning.isNotEmpty) ...[
            const SizedBox(height: 7),
            Text(
              warning.join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: Colors.orange.shade900),
            ),
          ],
          if (duplicate && skipDuplicates) ...[
            const SizedBox(height: 7),
            Text(
              'Encontrado: ${str(lead.duplicateOf?['name'], 'contato existente')}',
              style: const TextStyle(fontSize: 12, color: muted),
            ),
            Row(
              children: [
                Checkbox(
                  value: lead.allowDuplicate,
                  onChanged: (v) => onInclude(v ?? false),
                  visualDensity: VisualDensity.compact,
                  activeColor: emerald,
                ),
                const Expanded(
                  child: Text(
                    'Incluir mesmo assim',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ContactLine extends StatelessWidget {
  const _ContactLine(this.icon, this.value);
  final IconData icon;
  final String value;
  @override
  Widget build(BuildContext c) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        Icon(icon, size: 16, color: muted),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            value,
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
            style: const TextStyle(fontSize: 12, color: ink),
          ),
        ),
      ],
    ),
  );
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.color);
  final String text;
  final Color color;
  @override
  Widget build(BuildContext c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .085),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w600),
    ),
  );
}

class _ImportEdit {
  const _ImportEdit(this.fields, this.tags, this.temperature);
  final Map<String, String> fields;
  final List<String> tags;
  final String? temperature;
}

class _LeadEditDialog extends StatefulWidget {
  const _LeadEditDialog({required this.lead});
  final ImportLead lead;
  @override
  State<_LeadEditDialog> createState() => _LeadEditDialogState();
}

class _LeadEditDialogState extends State<_LeadEditDialog> {
  final form = GlobalKey<FormState>(),
      ctrls = <String, TextEditingController>{};
  late final TextEditingController tags;
  String? temperature;
  @override
  void initState() {
    super.initState();
    for (final k in importFields.keys) {
      ctrls[k] = TextEditingController(text: widget.lead.fields[k] ?? '');
    }
    tags = TextEditingController(text: widget.lead.tags.join(', '));
    temperature = widget.lead.temperature;
  }

  @override
  void dispose() {
    for (final c in ctrls.values) {
      c.dispose();
    }
    tags.dispose();
    super.dispose();
  }

  void _save() {
    if (form.currentState?.validate() != true) return;
    final fields = {for (final e in ctrls.entries) e.key: e.value.text.trim()};
    if (fields['email']!.isNotEmpty) {
      fields['email'] = fields['email']!.toLowerCase();
    }
    if (fields['state']!.isNotEmpty) {
      fields['state'] = fields['state']!.toUpperCase();
    }
    Navigator.pop(
      context,
      _ImportEdit(
        fields,
        tags.text
            .split(',')
            .map((t) => t.trim())
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList(),
        temperature,
      ),
    );
  }

  Widget _field(String k) => TextFormField(
    key: ValueKey('import-edit-$k'),
    controller: ctrls[k],
    maxLines: k == 'notes' ? 3 : 1,
    maxLength: k == 'state' ? 2 : null,
    keyboardType: k == 'phone'
        ? TextInputType.phone
        : k == 'email'
        ? TextInputType.emailAddress
        : TextInputType.text,
    decoration: InputDecoration(
      labelText: importFields[k],
      counterText: k == 'state' ? '' : null,
    ),
    validator: (v) {
      final value = (v ?? '').trim();
      if (k == 'name' &&
          value.isEmpty &&
          ctrls['phone']!.text.trim().isEmpty &&
          ctrls['email']!.text.trim().isEmpty) {
        return 'Informe nome, telefone ou e-mail.';
      }
      if (k == 'email' &&
          value.isNotEmpty &&
          !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value)) {
        return 'E-mail inválido';
      }
      if (k == 'phone' && value.isNotEmpty) {
        final digits = value.replaceAll(RegExp(r'\D'), '');
        if (digits.length < 8 || digits.length > 15) {
          return 'Confira o telefone';
        }
      }
      if (k == 'state' &&
          value.isNotEmpty &&
          !RegExp(r'^[A-Za-z]{2}$').hasMatch(value)) {
        return 'Use duas letras';
      }
      return null;
    },
  );
  @override
  Widget build(BuildContext c) => Dialog(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    insetPadding: const EdgeInsets.all(16),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680, maxHeight: 720),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Editar contato',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: 'Fechar edição',
                  onPressed: () => Navigator.pop(c),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Form(
                key: form,
                child: LayoutBuilder(
                  builder: (c, b) {
                    final wide = b.maxWidth >= 510, width = b.maxWidth - 4;
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(2, 2, 2, 12),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (final k in importFields.keys)
                            SizedBox(
                              width: !wide || k == 'notes'
                                  ? width
                                  : (width - 12) / 2,
                              child: _field(k),
                            ),
                          SizedBox(
                            width: width,
                            child: DropdownButtonFormField<String>(
                              initialValue: temperature ?? '',
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Temperatura',
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: '',
                                  child: Text('Não definida'),
                                ),
                                DropdownMenuItem(
                                  value: 'frio',
                                  child: Text('Frio'),
                                ),
                                DropdownMenuItem(
                                  value: 'morno',
                                  child: Text('Morno'),
                                ),
                                DropdownMenuItem(
                                  value: 'quente',
                                  child: Text('Quente'),
                                ),
                              ],
                              onChanged: (v) => setState(
                                () => temperature = v == '' ? null : v,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: width,
                            child: TextField(
                              controller: tags,
                              decoration: const InputDecoration(
                                labelText: 'Tags',
                                helperText: 'Separe as etiquetas por vírgulas.',
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(c),
                    child: const Text('Cancelar'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: _save,
                    child: const Text('Salvar revisão'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
