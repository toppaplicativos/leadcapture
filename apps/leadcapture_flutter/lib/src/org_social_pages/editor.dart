import 'dart:convert';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../workspace/api.dart' show JsonMap;
import 'api.dart';

const _green = Color(0xff1d684f),
    _ink = Color(0xff173d30),
    _quiet = Color(0xff627169),
    _bg = Color(0xfff3f6f2);

class SocialDraftEditor extends StatefulWidget {
  const SocialDraftEditor({
    super.key,
    required this.kind,
    this.draft,
    this.email,
    required this.brandName,
    required this.enabled,
    required this.save,
  });
  final String kind, brandName;
  final SocialDraft? draft;
  final EmailDetail? email;
  final bool enabled;
  final Future<SocialDraft> Function(JsonMap) save;
  @override
  State<SocialDraftEditor> createState() => _SocialDraftEditorState();
}

class _SocialDraftEditorState extends State<SocialDraftEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _title, _body, _extra, _html;
  String? _date;
  bool _active = false, _preview = false, _busy = false, _dirty = false;
  String? _error, _operation, _signature;
  bool get email => widget.kind == 'email_template';
  bool get post => widget.kind == 'facebook_post';
  bool get stale =>
      email &&
      widget.draft != null &&
      widget.draft!.payload['source_revision'] !=
          widget.email?.current.revision;
  @override
  void initState() {
    super.initState();
    final p = widget.draft?.payload ?? const <String, dynamic>{},
        cur = widget.email?.current;
    _title = TextEditingController(
      text: socialText(p[email ? 'subject' : 'title'] ?? cur?.subject),
    );
    _body = TextEditingController(text: socialText(p['body'] ?? cur?.body));
    _extra = TextEditingController(
      text: socialText(p[post ? 'link' : 'trigger']),
    );
    _html = TextEditingController(text: socialText(p['html'] ?? cur?.html));
    _active = (p['proposed_active'] ?? cur?.active) == true;
    _date = p['proposed_wall'] as String?;
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _extra.dispose();
    _html.dispose();
    super.dispose();
  }

  void _mark() {
    if (!_dirty) setState(() => _dirty = true);
  }

  String get title => switch (widget.kind) {
    'email_template' => 'Editor de modelo',
    'facebook_post' => 'Compositor privado',
    'facebook_automation' => 'Simulador de regra',
    _ => 'Rascunho de resposta',
  };
  void _baseline() {
    final def = widget.email?.baseline;
    if (def == null) return;
    setState(() {
      _title.text = def.subject;
      _body.text = def.body;
      _html.text = def.html;
      _active = def.active;
      _dirty = true;
      _error = null;
    });
  }

  Future<void> _pickDate() async {
    final now = DateTime.now().toUtc().subtract(const Duration(hours: 3));
    final first = DateTime(now.year, now.month, now.day);
    final old = DateTime.tryParse(_date ?? '');
    final chosen =
        old != null &&
            !old.isBefore(first) &&
            old.isBefore(first.add(const Duration(days: 366)))
        ? old
        : first;
    final d = await showDatePicker(
      context: context,
      initialDate: chosen,
      firstDate: first,
      lastDate: first.add(const Duration(days: 365)),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: old == null
          ? const TimeOfDay(hour: 10, minute: 0)
          : TimeOfDay(hour: old.hour, minute: old.minute),
    );
    if (t == null || !mounted) return;
    String p(int n) => n.toString().padLeft(2, '0');
    setState(() {
      _date = '${d.year}-${p(d.month)}-${p(d.day)}T${p(t.hour)}:${p(t.minute)}';
      _dirty = true;
    });
  }

  JsonMap _payload() {
    if (email) {
      return {
        'slug': widget.email!.current.slug,
        'source_revision': widget.email!.current.revision,
        'subject': _title.text.trim(),
        'html': _html.text,
        'body': _body.text,
        'proposed_active': _active,
      };
    }
    return {
      'title': _title.text.trim(),
      'body': _body.text.trim(),
      if (post) ...{
        'link': _extra.text.trim(),
        'proposed_wall': _date,
      } else
        'trigger': _extra.text.trim(),
    };
  }

  Future<void> _submit() async {
    if (_busy || !widget.enabled || stale) return;
    if (!_form.currentState!.validate()) return;
    final p = _payload();
    if (post && _extra.text.trim().isNotEmpty) {
      final u = Uri.tryParse(_extra.text.trim());
      if (u == null ||
          u.scheme != 'https' ||
          u.host.isEmpty ||
          u.userInfo.isNotEmpty) {
        setState(
          () => _error = 'Informe um link HTTPS válido, sem credenciais.',
        );
        return;
      }
    }
    if (_title.text.isEmpty ||
        (!post && !email && _extra.text.trim().isEmpty)) {
      setState(() => _error = 'Preencha os campos obrigatórios.');
      return;
    }
    final base = {
      'id': widget.draft?.id,
      'revision': widget.draft?.revision ?? 0,
      'kind': widget.kind,
      'payload': p,
    };
    final signature = jsonEncode(base);
    if (_signature != signature) {
      _signature = signature;
      _operation = socialOperationId();
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.save({...base, 'operation_id': _operation});
      if (!mounted) return;
      setState(() {
        _busy = false;
        _dirty = false;
      });
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is ApiFailure
              ? e.message
              : 'Salvamento não confirmado. Repita a mesma operação para recuperar.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _close() async {
    if (_busy) return;
    if (_dirty) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Descartar edição local?'),
          content: const Text(
            'A versão salva na organização será preservada. Alterações não confirmadas podem ser descartadas.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Continuar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Descartar'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    setState(() => _dirty = false);
    Navigator.pop(context, false);
  }

  bool get canEdit => widget.enabled && !stale && !_busy;
  InputDecoration _deco(String label, {String? hint}) => InputDecoration(
    labelText: label,
    hintText: hint,
    alignLabelWithHint: true,
    filled: true,
    fillColor: _bg,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide.none,
    ),
  );
  Widget _field(
    TextEditingController c,
    String label, {
    int max = 500,
    int lines = 1,
    bool required = true,
    String? hint,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      controller: c,
      enabled: canEdit,
      maxLength: max,
      maxLines: lines,
      decoration: _deco(label, hint: hint),
      onChanged: (_) => _mark(),
      validator: (v) => required && (v == null || v.trim().isEmpty)
          ? 'Campo obrigatório'
          : null,
    ),
  );
  Map<String, String> get _sample => {
    'customer_name': 'Cliente Exemplo',
    'brand_name': widget.brandName,
    'agent_name': 'Equipe de atendimento',
    'order_id': '1042',
    'total': r'R$ 297,00',
    'whatsapp_url': '[link de WhatsApp]',
    'tracking_url': '[link do pedido]',
    'cart_url': '[link do carrinho]',
    'discount_code': 'EXEMPLO10',
    'days_inactive': '30',
    'store_url': '[link da loja]',
    'product_name': 'Coleção Exemplo',
    'product_image': '[imagem ilustrativa]',
    'product_url': '[link do produto]',
    'appointment_date': '05/01/2027',
    'appointment_time': '14h00',
    'address': 'Endereço de exemplo',
    'confirm_url': '[link de confirmação]',
    'status_label': 'Pedido despachado',
    'carrier': 'Transportadora exemplo',
    'survey_url': '[link da pesquisa]',
  };
  Widget _edition() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (email) ...[
        _field(_title, 'Assunto do e-mail', max: 500),
        if (widget.email != null)
          Wrap(
            spacing: 7,
            runSpacing: 5,
            children: [
              for (final v in widget.email!.current.variables)
                ActionChip(
                  label: Text('{{$v}}', style: const TextStyle(fontSize: 11)),
                  onPressed: canEdit
                      ? () {
                          final sel = _html.selection,
                              pos = sel.isValid ? sel.end : _html.text.length;
                          _html.text = _html.text.replaceRange(
                            pos.clamp(0, _html.text.length),
                            pos.clamp(0, _html.text.length),
                            '{{$v}}',
                          );
                          _mark();
                        }
                      : null,
                ),
            ],
          ),
        const SizedBox(height: 10),
        _field(_html, 'Código HTML (não executado)', max: 100000, lines: 9),
        _field(
          _body,
          'Versão de texto simples (opcional)',
          max: 30000,
          lines: 5,
          required: false,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _active,
          onChanged: canEdit
              ? (v) => setState(() {
                  _active = v;
                  _dirty = true;
                })
              : null,
          title: const Text('Propor modelo ativo'),
          subtitle: const Text('Não altera o status utilizado pelo sistema.'),
        ),
        OutlinedButton.icon(
          onPressed: canEdit ? _baseline : null,
          icon: const Icon(Icons.restore_outlined),
          label: const Text('Carregar padrão na proposta'),
        ),
      ] else ...[
        _field(_title, post ? 'Título interno' : 'Nome da proposta', max: 120),
        if (!post)
          _field(
            _extra,
            widget.kind == 'facebook_automation'
                ? 'Gatilho de exemplo'
                : 'Contexto da resposta',
            max: 200,
            hint: 'Ex.: pergunta sobre horário',
          ),
        _field(
          _body,
          post ? 'Mensagem' : 'Resposta preparada',
          max: post ? 6000 : 3000,
          lines: 6,
        ),
        if (post) ...[
          _field(
            _extra,
            'Link HTTPS (opcional)',
            max: 1000,
            required: false,
            hint: 'https://...',
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  _date == null
                      ? 'Nenhuma data proposta'
                      : '${_date!.replaceFirst('T', ' • ')} BRT',
                  style: const TextStyle(
                    color: _quiet,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: canEdit ? _pickDate : null,
                icon: const Icon(Icons.calendar_month_outlined, size: 17),
                label: const Text('Data'),
              ),
            ],
          ),
          if (_date != null)
            TextButton(
              onPressed: canEdit
                  ? () => setState(() {
                      _date = null;
                      _dirty = true;
                    })
                  : null,
              child: const Text('Remover proposta de data'),
            ),
        ],
      ],
    ],
  );
  Widget _previewPane() => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _bg,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(email ? Icons.mail_outline : Icons.public, color: _green),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Prévia local',
                style: TextStyle(fontWeight: FontWeight.w800, color: _ink),
              ),
            ),
            const Icon(Icons.lock_outline, color: _green, size: 17),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(13),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                email ? 'Para: Cliente Exemplo' : widget.brandName,
                style: const TextStyle(fontSize: 11, color: _quiet),
              ),
              const SizedBox(height: 8),
              Text(
                email
                    ? plainEmailPreview(_title.text, _sample)
                    : (_title.text.isEmpty
                          ? 'A proposta aparecerá aqui'
                          : _title.text),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              const Divider(height: 24),
              SelectableText(
                email
                    ? plainEmailPreview(
                        _body.text.trim().isNotEmpty ? _body.text : _html.text,
                        _sample,
                      )
                    : (_body.text.isEmpty ? 'Escreva a mensagem.' : _body.text),
                style: const TextStyle(height: 1.45, fontSize: 13),
              ),
              if (post && _extra.text.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SelectableText(
                    _extra.text,
                    style: const TextStyle(color: _green, fontSize: 12),
                  ),
                ),
              if (!post && !email && _extra.text.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    'Contexto simulado: ${_extra.text}',
                    style: const TextStyle(color: _quiet, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          email
              ? 'Prévia textual com variáveis fictícias. HTML, imagens, scripts e links não são executados.'
              : 'Esta peça não será publicada nem enviada pelo Meta.',
          style: const TextStyle(color: _quiet, fontSize: 11, height: 1.4),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy && !_dirty,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop && !_busy) _close();
    },
    child: Material(
      borderRadius: BorderRadius.circular(18),
      color: Colors.white,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 20,
                          color: _ink,
                        ),
                      ),
                      const Text(
                        'Área privada • nenhuma ação externa',
                        style: TextStyle(fontSize: 12, color: _quiet),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: _busy ? null : _close,
                  tooltip: 'Fechar editor',
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: Form(
              key: _form,
              child: LayoutBuilder(
                builder: (c, box) {
                  final wide = box.maxWidth >= 700;
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!widget.enabled || stale)
                          Container(
                            padding: const EdgeInsets.all(12),
                            margin: const EdgeInsets.only(bottom: 14),
                            color: _bg,
                            child: Text(
                              stale
                                  ? 'O modelo de origem foi alterado. Consulte este rascunho; crie uma nova proposta a partir do modelo atual.'
                                  : 'Somente leitura nesta organização.',
                              style: const TextStyle(color: _quiet),
                            ),
                          ),
                        if (!wide)
                          SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(
                                value: false,
                                label: Text('Editar'),
                                icon: Icon(Icons.edit_outlined),
                              ),
                              ButtonSegment(
                                value: true,
                                label: Text('Prévia'),
                                icon: Icon(Icons.visibility_outlined),
                              ),
                            ],
                            selected: {_preview},
                            onSelectionChanged: (s) =>
                                setState(() => _preview = s.first),
                          ),
                        if (!wide) const SizedBox(height: 16),
                        if (wide)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: _edition()),
                              const SizedBox(width: 18),
                              Expanded(
                                child: ListenableBuilder(
                                  listenable: Listenable.merge([
                                    _title,
                                    _body,
                                    _extra,
                                    _html,
                                  ]),
                                  builder: (c, _) => _previewPane(),
                                ),
                              ),
                            ],
                          )
                        else if (_preview) ...[
                          // Keep validators mounted even when showing the preview.
                          Offstage(offstage: true, child: _edition()),
                          _previewPane(),
                        ] else
                          _edition(),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              _error!,
                              style: const TextStyle(color: Colors.redAccent),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          const Divider(height: 1),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : _close,
                      child: const Text('Fechar'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      key: const Key('social-save-draft'),
                      onPressed: canEdit ? _submit : null,
                      icon: const Icon(Icons.lock_outline, size: 17),
                      label: Text(
                        _busy ? 'Confirmando…' : 'Salvar rascunho privado',
                      ),
                      style: FilledButton.styleFrom(backgroundColor: _green),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
