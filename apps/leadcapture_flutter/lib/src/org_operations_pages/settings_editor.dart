import 'package:flutter/material.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

/// Only local parameters and current tariff may be changed. No service enable,
/// automatic dispatch, payment, push, proof or external routing action exists.
class MobSettingsEditor extends StatefulWidget {
  const MobSettingsEditor({
    super.key,
    required this.current,
    required this.session,
    required this.brand,
    required this.api,
  });
  final JsonMap current;
  final Session session;
  final String brand;
  final OrgOperationsSettingsBackend api;
  @override
  State<MobSettingsEditor> createState() => _MobSettingsEditorState();
}

class _MobSettingsEditorState extends State<MobSettingsEditor> {
  late final Map<String, TextEditingController> fields;
  late String model;
  JsonMap? pending;
  String? error;
  bool busy = false;
  final key = GlobalKey<FormState>();
  @override
  void initState() {
    super.initState();
    final c = widget.current, p = object(c['pricing']);
    fields = {
      for (final k in [
        'operation_name',
        'contact_phone',
        'logistics_manager_name',
        'default_origin_address',
        'prep_time_minutes',
        'max_radius_km',
        'max_concurrent_per_courier',
      ])
        k: TextEditingController(text: str(c[k])),
      for (final k in [
        'fixed_fee',
        'base_fee',
        'per_km',
        'free_km',
        'free_above',
      ])
        k: TextEditingController(text: str(p[k])),
    };
    model = str(c['pricing_model'], 'fixed');
  }

  @override
  void dispose() {
    for (final f in fields.values) {
      f.dispose();
    }
    super.dispose();
  }

  double? number(String k) =>
      double.tryParse(fields[k]!.text.trim().replaceAll(',', '.'));
  Widget text(
    String k,
    String label, {
    int max = 160,
    TextInputType? keyboard,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 11),
    child: TextFormField(
      controller: fields[k],
      enabled: pending == null && !busy,
      keyboardType: keyboard,
      maxLength: max,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        counterText: '',
      ),
    ),
  );
  Widget numField(
    String k,
    String label, {
    double min = 0,
    double max = 1000000,
    bool integer = false,
    bool optional = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 11),
    child: TextFormField(
      controller: fields[k],
      enabled: pending == null && !busy,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      validator: (_) {
        final n = number(k);
        if (optional && fields[k]!.text.trim().isEmpty) return null;
        return n == null ||
                !n.isFinite ||
                n < min ||
                n > max ||
                (integer && n.truncateToDouble() != n)
            ? 'Informe um valor válido.'
            : null;
      },
    ),
  );
  JsonMap draft() {
    final p = <String, dynamic>{'free_above': number('free_above')};
    if (model == 'fixed') p['fixed_fee'] = number('fixed_fee');
    if (model == 'per_km') {
      for (final k in ['base_fee', 'per_km', 'free_km']) {
        p[k] = number(k);
      }
    }
    return {
      for (final k in [
        'operation_name',
        'contact_phone',
        'logistics_manager_name',
        'default_origin_address',
      ])
        k: fields[k]!.text.trim(),
      'prep_time_minutes': number('prep_time_minutes')?.toInt(),
      'max_radius_km': number('max_radius_km'),
      'max_concurrent_per_courier': number(
        'max_concurrent_per_courier',
      )?.toInt(),
      'pricing_model': model,
      'pricing': p,
    };
  }

  Future<void> save() async {
    if (busy) return;
    if (pending == null) {
      if (key.currentState?.validate() != true) return;
      final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Aplicar parâmetros?'),
          content: const Text(
            'A configuração poderá afetar estimativas de tarifa e preparo futuras. Nenhuma corrida será criada ou enviada; o estado de habilitação e as regras de despacho e prova não serão alterados.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Voltar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Aplicar'),
            ),
          ],
        ),
      );
      if (!mounted || yes != true) return;
      pending = {
        'operation_id': operationId(),
        'revision': str(widget.current['revision']),
        'confirm': true,
        'draft': draft(),
      };
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.saveSettings(widget.session, widget.brand, pending!);
      if (mounted) {
        pending = null;
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e.toString();
          if (e is ApiFailure && [400, 403, 404, 409].contains(e.status)) {
            pending = null;
          }
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final models = <String>[
      'fixed',
      'per_km',
      if ([
        'distance_bands',
        'zones',
      ].contains(str(widget.current['pricing_model'])))
        str(widget.current['pricing_model']),
    ];
    return PopScope(
      canPop: !busy && pending == null,
      child: AlertDialog(
        title: const Text('Parâmetros logísticos'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Form(
              key: key,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Edição restrita. Despacho, habilitação, comprovação, segurança GPS e integrações não serão modificados.',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 14),
                  text('operation_name', 'Nome da operação'),
                  text(
                    'contact_phone',
                    'Telefone',
                    max: 40,
                    keyboard: TextInputType.phone,
                  ),
                  text('logistics_manager_name', 'Responsável'),
                  text(
                    'default_origin_address',
                    'Endereço de origem',
                    max: 500,
                  ),
                  numField(
                    'prep_time_minutes',
                    'Tempo de preparo (min)',
                    max: 1440,
                    integer: true,
                  ),
                  numField(
                    'max_radius_km',
                    'Raio máximo (km)',
                    max: 1000,
                    optional: true,
                  ),
                  numField(
                    'max_concurrent_per_courier',
                    'Limite por entregador',
                    min: 1,
                    max: 50,
                    integer: true,
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: models.contains(model) ? model : null,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Modelo tarifário',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final m in models)
                        DropdownMenuItem(
                          value: m,
                          child: Text(switch (m) {
                            'fixed' => 'Fixo',
                            'per_km' => 'Por km',
                            'distance_bands' => 'Faixas (preservadas)',
                            _ => 'Zonas (preservadas)',
                          }),
                        ),
                    ],
                    onChanged: pending != null || busy
                        ? null
                        : (v) => setState(() => model = v!),
                  ),
                  const SizedBox(height: 11),
                  if (model == 'fixed')
                    numField('fixed_fee', 'Taxa fixa (R\$)'),
                  if (model == 'per_km') ...[
                    numField('base_fee', 'Taxa base (R\$)'),
                    numField('per_km', 'Por km (R\$)'),
                    numField('free_km', 'Km gratuitos', max: 1000),
                  ],
                  numField(
                    'free_above',
                    'Frete grátis a partir de (R\$)',
                    optional: true,
                  ),
                  if (error != null)
                    Text(
                      error!,
                      style: const TextStyle(color: Colors.red, fontSize: 12),
                    ),
                  if (pending != null)
                    const Text(
                      'Operação ainda não confirmada. A próxima tentativa usa o mesmo identificador e os mesmos valores.',
                      style: TextStyle(fontSize: 12),
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy
                ? null
                : () {
                    final uncertain = pending != null;
                    pending = null;
                    Navigator.pop(context, uncertain);
                  },
            child: Text(pending == null ? 'Cancelar' : 'Fechar e conferir'),
          ),
          FilledButton(
            onPressed: busy ? null : save,
            child: Text(
              busy
                  ? 'Aplicando…'
                  : pending == null
                  ? 'Revisar e aplicar'
                  : 'Recuperar confirmação',
            ),
          ),
        ],
      ),
    );
  }
}
