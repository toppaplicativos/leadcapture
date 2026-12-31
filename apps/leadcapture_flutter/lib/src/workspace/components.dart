import 'package:flutter/material.dart';
import '../design.dart';
import 'api.dart';
import 'navigation.dart';

typedef AgentEvent =
    void Function(JsonMap event, JsonMap context, String label);

class AgentComponents extends StatelessWidget {
  const AgentComponents({
    super.key,
    required this.turn,
    required this.enabled,
    required this.onEvent,
    required this.onPath,
  });
  final AgentTurn turn;
  final bool enabled;
  final AgentEvent onEvent;
  final void Function(String) onPath;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final spec in turn.components) ...[
        const SizedBox(height: 10),
        _component(context, spec),
      ],
      if (turn.canvasRoute != null &&
          legacyPath(turn.canvasRoute!) != null) ...[
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => onPath(turn.canvasRoute!),
          icon: const Icon(Icons.open_in_new, size: 17),
          label: const Text('Abrir área no sistema atual'),
        ),
      ],
      for (final action in turn.actions.where(
        (a) => a['type'] == 'navigate',
      )) ...[
        if (legacyPath(str(object(action['payload'])['path'])) != null)
          TextButton.icon(
            onPressed: () => onPath(str(object(action['payload'])['path'])),
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('Abrir ferramenta no sistema atual'),
          ),
      ],
    ],
  );
  Widget _component(BuildContext context, AgentComponent spec) {
    final p = spec.props;
    switch (spec.type) {
      case 'text':
        return Text(str(p['content']), style: const TextStyle(height: 1.5));
      case 'kpi_row':
        final items = objects(p['items']);
        return _Panel(
          title: str(p['subtitle']),
          child: LayoutBuilder(
            builder: (context, bounds) {
              final practical = bounds.maxWidth >= 440
                  ? 4
                  : bounds.maxWidth >= 270
                  ? 3
                  : bounds.maxWidth >= 170
                  ? 2
                  : 1;
              final cols = items.length < practical
                  ? items.length.clamp(1, practical)
                  : practical;
              final width = (bounds.maxWidth - 8 * (cols - 1)) / cols;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final item in items)
                    SizedBox(
                      width: width,
                      child: Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: canvas,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              str(item['label']),
                              style: const TextStyle(
                                color: muted,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              str(item['value'], '—'),
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        );
      case 'readiness_card':
        final score = (num.tryParse(str(p['score'])) ?? 0).clamp(0, 100);
        return _Panel(
          title: str(p['agentName'], 'Prontidão'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$score%',
                style: const TextStyle(
                  fontSize: 27,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: score / 100,
                color: emerald,
                backgroundColor: line,
              ),
              const SizedBox(height: 8),
              Text(
                '${str(p['filledFields'])}/${str(p['totalFields'])} campos preenchidos',
                style: const TextStyle(color: muted, fontSize: 12),
              ),
            ],
          ),
        );
      case 'checklist':
      case 'skill_list':
        final items = objects(p[spec.type == 'checklist' ? 'items' : 'skills']);
        return _Panel(
          title: spec.type == 'checklist' ? 'Checklist' : 'Habilidades',
          child: Column(
            children: [
              for (final item in items)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    item['done'] == true || item['active'] == true
                        ? Icons.check_circle_outline
                        : Icons.radio_button_unchecked,
                    color: emerald,
                    size: 19,
                  ),
                  title: Text(str(item['title'] ?? item['name'])),
                  subtitle: str(item['description']).isNotEmpty
                      ? Text(str(item['description']))
                      : null,
                ),
            ],
          ),
        );
      case 'table':
        final columns = objects(p['columns']),
            rows = objects(p['rows']),
            rowType = str(p['rowType']);
        if (rows.isEmpty || columns.isEmpty) {
          return _Panel(
            title: str(p['title']),
            child: Text(str(p['emptyLabel'], 'Nenhum registro.')),
          );
        }
        return _Panel(
          title: str(p['title']),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 24,
              headingRowHeight: 42,
              columns: [
                for (final col in columns)
                  DataColumn(label: Text(str(col['label']))),
              ],
              rows: [
                for (final row in rows.take(60))
                  DataRow(
                    onSelectChanged:
                        enabled &&
                            row['id'] != null &&
                            (rowType == 'lead' || rowType == 'conversation')
                        ? (_) {
                            final key = rowType == 'lead'
                                ? 'leadId'
                                : 'conversationId';
                            onEvent(
                              {
                                'componentId': spec.id,
                                'action': 'select_row',
                                'payload': {
                                  key: row['id'],
                                  if (rowType == 'conversation')
                                    'name': row['name'],
                                },
                              },
                              {
                                key: str(row['id']),
                                'nextSkill': rowType == 'lead'
                                    ? 'crm.lead.detail'
                                    : 'messages.inbox',
                              },
                              str(row['name'], 'Selecionar registro'),
                            );
                          }
                        : null,
                    cells: [
                      for (final col in columns)
                        DataCell(
                          Text(
                            str(row[str(col['key'])], '—'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
              ],
              showCheckboxColumn: false,
            ),
          ),
        );
      case 'form':
        return _AgentForm(
          key: ValueKey(spec.id),
          spec: spec,
          enabled: enabled,
          onEvent: onEvent,
        );
      case 'option_picker':
        return _Panel(
          title: str(p['title'], 'Escolha uma opção'),
          child: Column(
            children: [
              for (final opt in objects(p['options']))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(str(opt['label'])),
                  subtitle: str(opt['description']).isEmpty
                      ? null
                      : Text(str(opt['description'])),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: enabled
                      ? () => onEvent(
                          {
                            'componentId': spec.id,
                            'action': 'select_option',
                            'payload': {
                              'optionId': opt['id'],
                              'label': opt['label'],
                            },
                          },
                          {
                            if (str(p['nextSkill']).isNotEmpty)
                              'nextSkill': p['nextSkill'],
                            'channel': opt['id'],
                          },
                          str(opt['label'], 'Selecionar'),
                        )
                      : null,
                ),
            ],
          ),
        );
      case 'nav_suggestions':
      case 'button':
        final items = spec.type == 'button' ? [p] : objects(p['items']);
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in items)
              if (legacyPath(str(item['path'])) != null)
                OutlinedButton.icon(
                  onPressed: () => onPath(str(item['path'])),
                  icon: const Icon(Icons.open_in_new, size: 15),
                  label: Text(str(item['label'], 'Abrir ferramenta')),
                ),
          ],
        );
      case 'confirmation':
        // Never auto-run an action or silently replace a specialized native workflow.
        // Only server-specified confirmation events with visible descriptions get a second explicit approval.
        final action = str(p['action']);
        final description = str(p['description']);
        final canConfirm =
            enabled &&
            action.isNotEmpty &&
            action != 'create_product' &&
            p['modal'] == null &&
            description.isNotEmpty;
        return _Panel(
          title: str(p['title'], 'Confirmação'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (description.isNotEmpty) Text(description),
              const SizedBox(height: 10),
              if (canConfirm)
                FilledButton(
                  onPressed: () async {
                    final yes = await showDialog<bool>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: const Text('Confirmar ação?'),
                        content: Text(description),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c, false),
                            child: const Text('Cancelar'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(c, true),
                            child: Text(str(p['confirmLabel'], 'Confirmar')),
                          ),
                        ],
                      ),
                    );
                    if (yes == true && context.mounted) {
                      onEvent(
                        {
                          'componentId': 'confirmation',
                          'action': action,
                          'payload': object(p['actionPayload']),
                        },
                        {},
                        str(p['confirmLabel'], 'Confirmar'),
                      );
                    }
                  },
                  child: Text(str(p['confirmLabel'], 'Confirmar')),
                )
              else
                const Text(
                  'Esta etapa especializada será concluída no sistema web atual.',
                  style: TextStyle(color: muted, fontSize: 13),
                ),
            ],
          ),
        );
      case 'lead_card':
        final lead = object(p['lead']);
        return _Panel(
          title: str(lead['name'] ?? p['name'], 'Lead'),
          child: Text(
            [
              str(lead['segment'] ?? p['segment']),
              str(lead['city'] ?? p['city']),
              str(lead['status'] ?? p['status']),
            ].where((x) => x.isNotEmpty).join(' · '),
          ),
        );
      default:
        // Specialized modules are introduced page by page; do not fabricate a rendered result.
        return _Panel(
          title: 'Ferramenta do Assistente',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Este componente especializado ainda usa a experiência web atual. A resposta foi preservada na conversa.',
                style: TextStyle(color: muted, fontSize: 13, height: 1.45),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => onPath('/assistente'),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Abrir conversa no sistema atual'),
              ),
            ],
          ),
        );
    }
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext c) => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty) ...[
          Text(
            title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
        ],
        child,
      ],
    ),
  );
}

class _AgentForm extends StatefulWidget {
  const _AgentForm({
    super.key,
    required this.spec,
    required this.enabled,
    required this.onEvent,
  });
  final AgentComponent spec;
  final bool enabled;
  final AgentEvent onEvent;
  @override
  State<_AgentForm> createState() => _AgentFormState();
}

class _AgentFormState extends State<_AgentForm> {
  final Map<String, String> _values = {};
  @override
  Widget build(BuildContext context) {
    final p = widget.spec.props;
    final fields = objects(p['fields']);
    final label = str(p['submitLabel'], 'Enviar');
    return _Panel(
      title: str(p['title'], 'Preencha os dados'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final field in fields.where((f) => str(f['name']).isNotEmpty))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: TextFormField(
                enabled: widget.enabled,
                initialValue: _values[str(field['name'])],
                decoration: InputDecoration(
                  labelText: str(field['label'], 'Campo'),
                  hintText: field['placeholder']?.toString(),
                ),
                maxLines: field['type'] == 'textarea' ? 3 : 1,
                keyboardType: field['type'] == 'number'
                    ? TextInputType.number
                    : TextInputType.text,
                onChanged: (v) =>
                    setState(() => _values[str(field['name'])] = v),
              ),
            ),
          FilledButton(
            onPressed:
                widget.enabled && _values.values.any((v) => v.trim().isNotEmpty)
                ? () => widget.onEvent(
                    {
                      'componentId': widget.spec.id,
                      'action': 'submit_form',
                      'payload': Map.of(_values),
                    },
                    {
                      if (str(p['nextSkill']).isNotEmpty)
                        'nextSkill': p['nextSkill'],
                    },
                    label,
                  )
                : null,
            child: Text(label),
          ),
        ],
      ),
    );
  }
}
