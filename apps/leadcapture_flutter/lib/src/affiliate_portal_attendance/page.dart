import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../affiliate_portal/api.dart';

typedef _Json = Map<String, dynamic>;
_Json _map(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};
List<_Json> _rows(dynamic value) => value is List
    ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : [];
String _number(dynamic value) => value is num ? value.toString() : '—';
String _id(dynamic value) => value is String ? value : '';
const _intents = {
  'general': 'Pergunta geral',
  'price': 'Preço e condições',
  'availability': 'Disponibilidade',
  'delivery': 'Entrega e frete',
  'objection': 'Objeção de compra',
  'followup': 'Retomar atendimento',
};
const _tones = {
  'professional': 'Profissional',
  'warm': 'Acolhedor',
  'concise': 'Direto',
};
const _taskLabels = {
  'first_contact': 'Primeiro contato',
  'followup_1': 'Retorno 1',
  'followup_2': 'Retorno 2',
  'followup_3': 'Retorno 3',
  'followup_4': 'Retorno 4',
  'followup_5': 'Retorno 5',
  'followup_6': 'Retorno 6',
  'followup_7': 'Retorno 7',
  'proposal': 'Proposta',
  'qualify': 'Qualificação',
  'close': 'Fechamento',
  'post_sale': 'Pós-venda',
  'note': 'Revisar nota',
};
const _statusLabels = {
  'sent': 'Envio registrado',
  'failed': 'Falha registrada',
  'pending': 'Aguardando',
  'not_sent': 'Não enviado',
  'disabled': 'Automação pausada',
  'unknown': 'Sem confirmação',
  'engaged': 'Em negociação',
  'active': 'Ativa',
  'assigned': 'Atribuída',
  'converted': 'Convertida',
  'lost': 'Encerrada',
  'available': 'Disponível no registro',
  'paused': 'Pausada',
  'ineligible': 'Não elegível',
  'blocked': 'Bloqueada',
  'inactive': 'Inativa',
  'connected': 'Conectado no registro',
  'open': 'Aberto no registro',
  'offline': 'Offline',
  'disconnected': 'Desconectado',
  'none': 'Sem sessão',
  'approved': 'Aprovado',
  'rejected': 'Recusado',
  'registered': 'Cadastrado',
};
String _label(dynamic value) => _statusLabels[value] ?? 'Sem confirmação';
String _date(dynamic value) {
  final d = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  if (d == null) return 'Data indisponível';
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${pad(d.day)}/${pad(d.month)} · ${pad(d.hour)}:${pad(d.minute)}';
}

String _money(dynamic value) => value is num
    ? 'R\$ ${value.toStringAsFixed(2).replaceAll('.', ',')}'
    : 'Preço a confirmar';

class AffiliateAttendancePage extends StatefulWidget {
  const AffiliateAttendancePage({
    required this.api,
    required this.route,
    required this.navigate,
    this.focus,
    this.detail,
    super.key,
  });
  final AffiliatePortalApi api;
  final String route;
  final void Function(String) navigate;
  final String? focus, detail;
  @override
  State<AffiliateAttendancePage> createState() =>
      _AffiliateAttendancePageState();
}

class _AffiliateAttendancePageState extends State<AffiliateAttendancePage> {
  _Json _data = {};
  bool _loading = true, _failed = false, _saving = false;
  String _intent = 'general',
      _tone = 'warm',
      _taskFilter = 'due',
      _activityFilter = 'all';
  String? _productId, _taskId, _operation, _operationPayload, _receiptText;
  bool? _automationDraft;
  String _preview = '';
  final _context = TextEditingController(), _search = TextEditingController();
  final _composerKey = GlobalKey(), _tasksKey = GlobalKey();
  Uint8List? _image;
  bool get _live => widget.route.replaceAll('/', '') == 'ao-vivo';
  String? _error;
  int _loadGeneration = 0, _saveGeneration = 0;
  @override
  void initState() {
    super.initState();
    _taskId = widget.detail;
    if (_taskId != null) _intent = 'followup';
    _load();
  }

  @override
  void dispose() {
    _loadGeneration++;
    _saveGeneration++;
    _context.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant AffiliateAttendancePage old) {
    super.didUpdateWidget(old);
    if (old.route != widget.route || old.api != widget.api) {
      _saveGeneration++;
      _saving = false;
      _data = {};
      _failed = false;
      _context.clear();
      _search.clear();
      _image = null;
      _preview = '';
      _taskId = widget.detail;
      _productId = null;
      _operation = null;
      _operationPayload = null;
      _automationDraft = null;
      _receiptText = null;
      _load();
    } else if (old.detail != widget.detail) {
      _taskId = widget.detail;
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = _map(await widget.api.get('/attendance-native/snapshot'));
      if (!mounted || generation != _loadGeneration) return;
      if (result['success'] != true) throw StateError('Snapshot indisponível');
      setState(() {
        _data = result;
        _failed = false;
        if (!_rows(result['tasks']).any((t) => t['id'] == _taskId)) {
          _taskId = null;
        }
        if (!_rows(result['products']).any((p) => p['id'] == _productId)) {
          _productId = null;
        }
      });
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  String _newId() => List.generate(
    16,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  Future<void> _save(String kind, _Json payload) async {
    if (_saving || _failed || _loading) return;
    final fingerprint =
        '$kind:${payload.entries.map((e) => '${e.key}=${e.value}').join('|')}';
    if (_operationPayload != fingerprint) {
      _operation = _newId();
      _operationPayload = fingerprint;
    }
    final generation = ++_saveGeneration;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await widget.api.saveDraft(
        kind,
        payload,
        operationId: _operation!,
      );
      if (!mounted || generation != _saveGeneration) return;
      if (result['success'] == false) throw StateError('Não salvo');
      setState(() {
        _receiptText = 'Rascunho privado registrado. Nada enviado ou ativado.';
      });
    } catch (_) {
      if (mounted && generation == _saveGeneration) {
        setState(
          () => _error =
              'Não foi possível confirmar o rascunho. Tente novamente sem alterar os campos para reutilizar a operação.',
        );
      }
    } finally {
      if (mounted && generation == _saveGeneration) {
        setState(() => _saving = false);
      }
    }
  }

  _Json get _selectedProduct => _rows(
    _data['products'],
  ).firstWhere((p) => p['id'] == _productId, orElse: () => {});
  _Json get _selectedTask => _rows(
    _data['tasks'],
  ).firstWhere((t) => t['id'] == _taskId, orElse: () => {});
  void _compose() {
    final product = _selectedProduct;
    final item = product.isNotEmpty ? ' sobre ${product['name']}' : '';
    final intro = _tone == 'concise'
        ? 'Olá!'
        : _tone == 'professional'
        ? 'Olá, como posso ajudar?'
        : 'Oi! Obrigado pelo contato.';
    final price = product['promo_price'] ?? product['price'];
    String body;
    switch (_intent) {
      case 'price':
        body = price is num
            ? 'O valor registrado$item é ${_money(price)}. Vamos confirmar as condições aplicáveis antes da compra?'
            : 'Posso confirmar o valor$item e as condições antes da compra.';
        break;
      case 'availability':
        body =
            'Posso verificar a disponibilidade$item e confirmar antes de fechar.';
        break;
      case 'delivery':
        body =
            'Vou confirmar as opções de entrega$item, o prazo e o valor do frete antes de fechar.';
        break;
      case 'objection':
        body =
            'Entendo sua dúvida$item. Qual ponto você gostaria de esclarecer para decidir com tranquilidade?';
        break;
      case 'followup':
        body =
            'Passando para saber se você ainda tem alguma dúvida$item. Fico à disposição.';
        break;
      default:
        body =
            'Posso conferir as informações$item e retornar com os detalhes confirmados.';
    }
    setState(() {
      _preview = '$intro $body';
      _receiptText = null;
      _error = null;
    });
  }

  Future<void> _pick() async {
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (file == null || !mounted) return;
      if (await file.length() > 5 * 1024 * 1024) {
        throw StateError('Arquivo muito grande');
      }
      final bytes = await file.readAsBytes();
      if (mounted) {
        setState(() {
          _image = bytes;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Não foi possível abrir a imagem local. Use JPG ou PNG de até 5 MB.',
        );
      }
    }
  }

  void _resetContext() {
    setState(() {
      _context.clear();
      _image = null;
      _preview = '';
      _receiptText = null;
      _error = null;
    });
  }

  Color get _primary => Theme.of(context).colorScheme.primary;
  Color get _muted => Theme.of(context).colorScheme.onSurfaceVariant;
  Widget _card(Widget child, {Color? color}) => Card(
    margin: EdgeInsets.zero,
    color: color,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: BorderSide(
        color: Theme.of(context).dividerColor.withValues(alpha: .22),
      ),
    ),
    child: Padding(padding: const EdgeInsets.all(18), child: child),
  );
  Widget _head(String title, String sub, IconData icon) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 43,
        height: 43,
        decoration: BoxDecoration(
          color: _primary.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Icon(icon, color: _primary, size: 21),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 3),
            Text(
              sub,
              style: TextStyle(color: _muted, fontSize: 12, height: 1.35),
            ),
          ],
        ),
      ),
    ],
  );
  Widget _gap([double h = 14]) => SizedBox(height: h);
  Widget _badge(String label, {bool good = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: good
          ? Colors.green.withValues(alpha: .13)
          : _primary.withValues(alpha: .09),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: good ? Colors.green.shade700 : _primary,
      ),
    ),
  );
  Widget _stat(String label, dynamic val, IconData icon) => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: _primary, size: 20),
        _gap(10),
        Text(
          _number(val),
          style: Theme.of(
            context,
          ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
        ),
        _gap(4),
        Text(label, style: TextStyle(color: _muted, fontSize: 12)),
      ],
    ),
  );
  Widget _statStrip(List<Widget> items) => LayoutBuilder(
    builder: (_, c) => Wrap(
      spacing: 10,
      runSpacing: 10,
      children: items
          .map(
            (w) => SizedBox(
              width:
                  (c.maxWidth -
                      10 * (c.maxWidth >= 620 ? items.length - 1 : 1)) /
                  (c.maxWidth >= 620 ? items.length : 2),
              child: w,
            ),
          )
          .toList(),
    ),
  );
  Widget _shortcut(String title, IconData icon, String path) =>
      OutlinedButton.icon(
        onPressed: () => widget.navigate(path),
        icon: Icon(icon, size: 16),
        label: Text(title),
      );
  Widget _sectionError(String key) => Text(
    _map(_data['sections'])[key] == false
        ? 'Dados indisponíveis. Atualize para conferir.'
        : 'Nenhum registro disponível.',
    style: TextStyle(color: _muted, fontSize: 12),
  );
  List<_Json> get _taskRows {
    final now =
        DateTime.tryParse(_data['checked_at']?.toString() ?? '') ??
        DateTime.now();
    return _rows(_data['tasks']).where((t) {
      final due = DateTime.tryParse(t['due_at']?.toString() ?? '');
      if (_taskFilter == 'done') return t['status'] == 'done';
      if (t['status'] != 'pending' || due == null) return false;
      return _taskFilter == 'due' ? !due.isAfter(now) : due.isAfter(now);
    }).toList();
  }

  Widget _tasks() => KeyedSubtree(
    key: _tasksKey,
    child: _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _head(
            'Central de tarefas',
            'Cadência registrada, sem marcar contato como realizado.',
            Icons.checklist_rounded,
          ),
          _gap(),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final x in {
                'due': 'Pendentes',
                'upcoming': 'Próximas',
                'done': 'Concluídas',
              }.entries)
                ChoiceChip(
                  label: Text(x.value),
                  selected: _taskFilter == x.key,
                  onSelected: (_) => setState(() => _taskFilter = x.key),
                ),
            ],
          ),
          _gap(),
          if (_taskRows.isEmpty)
            _sectionError('tasks')
          else
            for (final t in _taskRows.take(12)) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                selected: _taskId == t['id'],
                leading: CircleAvatar(
                  radius: 19,
                  backgroundColor: _primary.withValues(alpha: .10),
                  foregroundColor: _primary,
                  child: Icon(
                    t['status'] == 'done' ? Icons.done : Icons.schedule,
                    size: 18,
                  ),
                ),
                title: Text(
                  _taskLabels[t['task_type']] ?? 'Tarefa de atendimento',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                subtitle: Text(
                  '${_date(t['due_at'])} · ${t['contact_channel'] == 'unknown' ? 'Canal a confirmar' : t['contact_channel']}',
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: t['status'] == 'done'
                    ? null
                    : const Icon(Icons.chevron_right),
                onTap: t['status'] == 'done'
                    ? null
                    : () {
                        setState(() {
                          _taskId = _id(t['id']);
                          _intent = 'followup';
                          _preview = '';
                          _receiptText = null;
                        });
                        final target = _composerKey.currentContext;
                        if (target != null) {
                          Scrollable.ensureVisible(
                            target,
                            duration: const Duration(milliseconds: 250),
                          );
                        }
                      },
              ),
              const Divider(height: 1),
            ],
          if (_taskRows.length > 12)
            Text(
              'Mostrando 12 de ${_taskRows.length}. Consulte a fila completa de oportunidades.',
              style: TextStyle(color: _muted, fontSize: 12),
            ),
          _gap(8),
          _shortcut('Abrir oportunidades', Icons.open_in_new, 'oportunidades'),
        ],
      ),
    ),
  );
  Widget _catalog() => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _head(
          'Catálogo de apoio',
          'Selecione um produto para construir a resposta.',
          Icons.inventory_2_outlined,
        ),
        _gap(),
        TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Buscar produto',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        _gap(),
        if (_rows(_data['products']).isEmpty)
          _sectionError('products')
        else
          for (final p
              in _rows(_data['products'])
                  .where(
                    (p) => '${p['name']} ${p['category']}'
                        .toLowerCase()
                        .contains(_search.text.toLowerCase()),
                  )
                  .take(8))
            ListTile(
              contentPadding: EdgeInsets.zero,
              selected: _productId == p['id'],
              leading: Icon(
                _productId == p['id']
                    ? Icons.check_circle
                    : Icons.radio_button_unchecked,
                color: _primary,
                size: 20,
              ),
              title: Text(
                '${p['name']}',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              subtitle: Text(
                _money(p['promo_price'] ?? p['price']),
                style: TextStyle(color: _muted, fontSize: 12),
              ),
              onTap: () => setState(() {
                _productId = _id(p['id']);
                _preview = '';
                _receiptText = null;
              }),
            ),
        if (_productId != null)
          TextButton.icon(
            onPressed: () => setState(() {
              _productId = null;
              _preview = '';
            }),
            icon: const Icon(Icons.clear, size: 15),
            label: const Text('Retirar produto'),
          ),
        _shortcut('Links e cupons', Icons.link, 'links'),
      ],
    ),
  );
  Widget _composer() => KeyedSubtree(
    key: _composerKey,
    child: _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _head(
            'Copiloto de resposta',
            'Preparação manual · sem chamadas externas',
            Icons.auto_awesome,
          ),
          _gap(),
          _badge('PRÉVIA LOCAL'),
          _gap(10),
          Text(
            'Contexto privado',
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
          ),
          _gap(6),
          TextField(
            controller: _context,
            minLines: 3,
            maxLines: 5,
            maxLength: 2000,
            decoration: const InputDecoration(
              hintText: 'Cole apenas o trecho necessário…',
              helperText: 'O texto fica nesta tela e não é salvo.',
              border: OutlineInputBorder(),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: _pick,
                icon: const Icon(Icons.image_outlined, size: 18),
                label: const Text('Print local'),
              ),
              TextButton.icon(
                onPressed: _resetContext,
                icon: const Icon(Icons.clear_all, size: 18),
                label: const Text('Limpar contexto'),
              ),
            ],
          ),
          if (_image != null) ...[
            _gap(8),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.memory(
                _image!,
                height: 150,
                fit: BoxFit.contain,
                cacheWidth: 800,
                errorBuilder: (_, __, ___) =>
                    const Text('Imagem não suportada.'),
              ),
            ),
            Text(
              'Somente visualização local; sem OCR.',
              style: TextStyle(color: _muted, fontSize: 12),
            ),
          ],
          _gap(),
          DropdownButtonFormField<String>(
            initialValue: _intent,
            decoration: const InputDecoration(
              labelText: 'Intenção',
              border: OutlineInputBorder(),
            ),
            items: _intents.entries
                .map(
                  (e) => DropdownMenuItem(value: e.key, child: Text(e.value)),
                )
                .toList(),
            onChanged: (v) => setState(() {
              _intent = v!;
              _preview = '';
              _receiptText = null;
            }),
          ),
          _gap(),
          Text(
            'Tom da resposta',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          _gap(6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final e in _tones.entries)
                ChoiceChip(
                  label: Text(e.value),
                  selected: _tone == e.key,
                  onSelected: (_) => setState(() {
                    _tone = e.key;
                    _preview = '';
                    _receiptText = null;
                  }),
                ),
            ],
          ),
          if (_selectedTask.isNotEmpty) ...[
            _gap(8),
            InputChip(
              label: Text(
                _taskLabels[_selectedTask['task_type']] ?? 'Tarefa selecionada',
              ),
              onDeleted: () => setState(() => _taskId = null),
            ),
          ],
          if (_selectedProduct.isNotEmpty) ...[
            _gap(8),
            _badge('Produto · ${_selectedProduct['name']}'),
          ],
          _gap(),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _failed || _loading ? null : _compose,
              icon: const Icon(Icons.auto_awesome),
              label: const Text('Preparar resposta'),
            ),
          ),
          if (_preview.isNotEmpty) ...[
            _gap(),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _primary.withValues(alpha: .06),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Sugestão por modelo local',
                    style: TextStyle(
                      color: _primary,
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                    ),
                  ),
                  _gap(8),
                  SelectableText(_preview),
                  _gap(8),
                  Text(
                    'Revise antes de qualquer uso. Nenhum envio foi iniciado.',
                    style: TextStyle(color: _muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            _gap(),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _preview));
                    if (mounted) {
                      setState(
                        () => _receiptText =
                            'Sugestão copiada para revisão manual.',
                      );
                    }
                  },
                  icon: const Icon(Icons.copy, size: 17),
                  label: const Text('Copiar'),
                ),
                FilledButton.tonalIcon(
                  onPressed: _saving || _failed
                      ? null
                      : () => _save('attendance_assist', {
                          'intent': _intent,
                          'tone': _tone,
                          if (_productId != null) 'product_id': _productId,
                          if (_taskId != null) 'task_id': _taskId,
                        }),
                  icon: const Icon(Icons.save_outlined),
                  label: Text(_saving ? 'Confirmando…' : 'Salvar parâmetros'),
                ),
              ],
            ),
          ],
          _gap(8),
          Text(
            'O rascunho preserva apenas intenção, tom e IDs selecionados. Não inclui conversa, imagem, destinatário ou resposta.',
            style: TextStyle(color: _muted, fontSize: 11),
          ),
          if (_receiptText != null) ...[
            _gap(10),
            Text(
              _receiptText!,
              style: TextStyle(
                color: _primary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          if (_error != null) ...[
            _gap(10),
            Text(
              _error!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 12,
              ),
            ),
          ],
        ],
      ),
    ),
  );
  Widget _assistant() {
    final a = _map(_data['assistant']), c = _map(_data['conversations']);
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _head(
            'Assistente de atendimento',
            'Configuração registrada · execução não habilitada',
            Icons.smart_toy_outlined,
          ),
          _gap(),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _badge(
                a['effective_configured'] == true
                    ? 'Configurado'
                    : 'Não confirmado',
              ),
              _badge('Sem execução nativa'),
            ],
          ),
          _gap(12),
          _statStrip([
            _stat('Conversas abertas', c['total'], Icons.chat_bubble_outline),
            _stat('Modo autônomo', c['autonomous'], Icons.smart_toy_outlined),
            _stat(
              'Aguardando leitura',
              c['waiting'],
              Icons.mark_chat_unread_outlined,
            ),
          ]),
          _gap(12),
          Text(
            'Organização: ${a['organization_enabled'] == true
                ? 'configurada'
                : a['organization_enabled'] == false
                ? 'pausada'
                : 'sem confirmação'}',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
          Text(
            'Afiliado: ${a['affiliate_enabled'] == true
                ? 'configurado'
                : a['affiliate_enabled'] == false
                ? 'pausado'
                : 'sem confirmação'}',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
          _gap(),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Preferência de automação'),
            subtitle: const Text(
              'Salva uma intenção privada. Não altera o serviço.',
            ),
            value: _automationDraft ?? (a['affiliate_enabled'] == true),
            onChanged: _failed || _loading
                ? null
                : (v) => setState(() {
                    _automationDraft = v;
                    _receiptText = null;
                  }),
          ),
          FilledButton.tonalIcon(
            onPressed: _automationDraft == null || _saving || _failed
                ? null
                : () => _save('attendance_automation', {
                    'enabled': _automationDraft,
                  }),
            icon: const Icon(Icons.save_outlined),
            label: Text(_saving ? 'Confirmando…' : 'Salvar preferência'),
          ),
          if (_receiptText != null) ...[
            _gap(10),
            Text(
              _receiptText!,
              style: TextStyle(
                color: _primary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          if (_error != null) ...[
            _gap(10),
            Text(
              _error!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 12,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _connections() {
    final c = _map(_data['connections']),
        campaign = _map(_data['campaigns']),
        a = _map(_data['activity']);
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _head(
            'Conexões e alcance',
            'Somente registros da sua marca e conta',
            Icons.wifi_tethering,
          ),
          _gap(),
          _statStrip([
            _stat('Sessões cadastradas', c['total'], Icons.devices),
            _stat(
              'Conectadas no registro',
              c['registered_connected'],
              Icons.link,
            ),
            _stat(
              'Campanhas em operação',
              campaign['active'],
              Icons.campaign_outlined,
            ),
            _stat('Envio inicial hoje', a['sent_today'], Icons.outbox_outlined),
          ]),
          _gap(12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _primary.withValues(alpha: .07),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'Capacidade diária: não confirmada. Status cadastrado não comprova conexão ou entrega em tempo real.',
              style: TextStyle(fontSize: 12),
            ),
          ),
          _gap(8),
          _shortcut('Gerenciar conexões', Icons.settings_ethernet, 'conexoes'),
        ],
      ),
    );
  }

  Widget _distribution() {
    final d = _map(_data['distribution']);
    Widget check(String label, bool? val) => ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        val == true
            ? Icons.check_circle_outline
            : val == false
            ? Icons.error_outline
            : Icons.help_outline,
        color: val == true ? Colors.green : _muted,
        size: 20,
      ),
      title: Text(label, style: const TextStyle(fontSize: 13)),
      trailing: Text(
        val == true
            ? 'Registrado'
            : val == false
            ? 'Pendente'
            : 'Desconhecido',
        style: TextStyle(color: _muted, fontSize: 11),
      ),
    );
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _head(
            'Distribuição de oportunidades',
            'Último estado disponível, não é uma liberação nova',
            Icons.hub_outlined,
          ),
          _gap(),
          _badge(_label(d['status'])),
          _gap(8),
          check(
            'Programa ativo',
            d['membership_status'] == null ||
                    d['membership_status'] == 'unknown'
                ? null
                : ['active', 'approved'].contains(d['membership_status']),
          ),
          check(
            'Termos',
            d['terms_accepted'] is bool ? d['terms_accepted'] : null,
          ),
          check(
            'Treinamento',
            d['training_complete'] is bool ? d['training_complete'] : null,
          ),
          check(
            'Sessão cadastrada',
            ['connected', 'open', 'registered'].contains(d['whatsapp_status'])
                ? true
                : [
                    'none',
                    'disconnected',
                    'offline',
                  ].contains(d['whatsapp_status'])
                ? false
                : null,
          ),
          _gap(6),
          Text(
            'Último registro · ${_date(d['updated_at'])}',
            style: TextStyle(color: _muted, fontSize: 11),
          ),
          _gap(8),
          Wrap(
            spacing: 8,
            children: [
              _shortcut(
                'Mercado e termos',
                Icons.assignment_outlined,
                'mercado',
              ),
              _shortcut('Aprendizado', Icons.school_outlined, 'aprendizado'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _activity() {
    final a = _map(_data['activity']);
    final items = _rows(a['items'])
        .where(
          (r) =>
              _activityFilter == 'all' ||
              r['initial_message_status'] == _activityFilter,
        )
        .toList();
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _head(
            'Atividade de distribuição',
            'Histórico de atribuições sem dados pessoais',
            Icons.timeline,
          ),
          _gap(),
          _statStrip([
            _stat('Atribuições', a['total'], Icons.inbox_outlined),
            _stat('Em negociação', a['engaged'], Icons.handshake_outlined),
            _stat('Conversões', a['converted'], Icons.task_alt),
            _stat('Pendentes de envio', a['pending'], Icons.pending_outlined),
          ]),
          _gap(),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final x in {
                'all': 'Todos',
                'sent': 'Enviados',
                'failed': 'Falhas',
                'pending': 'Pendentes',
              }.entries)
                ChoiceChip(
                  label: Text(x.value),
                  selected: _activityFilter == x.key,
                  onSelected: (_) => setState(() => _activityFilter = x.key),
                ),
            ],
          ),
          _gap(),
          if (items.isEmpty)
            _sectionError('activity')
          else
            for (final t in items.take(12)) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  t['initial_message_status'] == 'sent'
                      ? Icons.outbox_outlined
                      : t['initial_message_status'] == 'failed'
                      ? Icons.error_outline
                      : Icons.schedule,
                  color: _primary,
                ),
                title: Text(
                  'Atribuição · ${_label(t['assignment_status'])}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                subtitle: Text(
                  '${_label(t['initial_message_status'])} · ${_date(t['initial_message_at'] ?? t['assigned_at'])}',
                  style: const TextStyle(fontSize: 11),
                ),
              ),
              const Divider(height: 1),
            ],
          if (items.length > 12)
            Text(
              'Mostrando 12 registros recentes de ${items.length}.',
              style: TextStyle(color: _muted, fontSize: 12),
            ),
          _gap(8),
          _shortcut('Ver oportunidades', Icons.open_in_new, 'oportunidades'),
        ],
      ),
    );
  }

  Widget _skeleton() => Column(
    children: [
      for (var i = 0; i < 3; i++) ...[
        _card(
          Column(
            children: [
              Container(
                height: 24,
                decoration: BoxDecoration(
                  color: _primary.withValues(alpha: .08),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              _gap(),
              Container(
                height: 65,
                decoration: BoxDecoration(
                  color: _primary.withValues(alpha: .05),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ],
          ),
        ),
        _gap(),
      ],
    ],
  );
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 900;
        final pad = box.maxWidth < 500 ? 14.0 : 24.0;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(pad, 20, pad, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1320),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _live ? 'AUTOMAÇÃO' : 'ATENDIMENTO',
                              style: TextStyle(
                                color: _primary,
                                fontWeight: FontWeight.w900,
                                fontSize: 11,
                                letterSpacing: 1.5,
                              ),
                            ),
                            _gap(5),
                            Text(
                              _live ? 'Central ao vivo' : 'Copiloto comercial',
                              style: Theme.of(context).textTheme.headlineMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: -.7,
                                  ),
                            ),
                            _gap(4),
                            Text(
                              _live
                                  ? 'Acompanhe suas conexões, distribuição e atividades.'
                                  : 'Organize a fila e prepare respostas com segurança.',
                              style: TextStyle(color: _muted, fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Atualizar',
                        onPressed: _loading ? null : _load,
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                  _gap(15),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _shortcut(
                        _live ? 'Atendimento' : 'Automático',
                        _live ? Icons.support_agent : Icons.radio,
                        _live ? 'atendimento' : 'ao-vivo',
                      ),
                      _shortcut(
                        'Mensagens',
                        Icons.chat_bubble_outline,
                        'mensagens',
                      ),
                      _shortcut('Fila', Icons.checklist, 'oportunidades'),
                    ],
                  ),
                  _gap(),
                  if (_loading && _data.isEmpty)
                    _skeleton()
                  else if (_failed) ...[
                    _card(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _head(
                            'Não foi possível atualizar',
                            'A tela não apresenta dados antigos como atuais.',
                            Icons.cloud_off,
                          ),
                          _gap(),
                          FilledButton.icon(
                            onPressed: _load,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Tentar novamente'),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    if (_map(
                      _data['sections'],
                    ).values.any((v) => v == false)) ...[
                      _card(
                        const Text(
                          'Alguns módulos estão indisponíveis. Valores sem confirmação aparecem como —; não indicam zero.',
                        ),
                      ),
                      _gap(),
                    ],
                    if (_live) ...[
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                children: [
                                  _assistant(),
                                  _gap(),
                                  _distribution(),
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                children: [_connections(), _gap(), _activity()],
                              ),
                            ),
                          ],
                        )
                      else ...[
                        _assistant(),
                        _gap(),
                        _connections(),
                        _gap(),
                        _distribution(),
                        _gap(),
                        _activity(),
                      ],
                    ] else ...[
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 6, child: _composer()),
                            const SizedBox(width: 16),
                            Expanded(
                              flex: 5,
                              child: Column(
                                children: [_tasks(), _gap(), _catalog()],
                              ),
                            ),
                          ],
                        )
                      else ...[
                        if (widget.focus == 'tasks' ||
                            widget.focus == 'tarefas') ...[
                          _tasks(),
                          _gap(),
                          _composer(),
                        ] else ...[
                          _composer(),
                          _gap(),
                          _tasks(),
                        ],
                        _gap(),
                        _catalog(),
                      ],
                    ],
                    _gap(),
                    Text(
                      'Consulta · ${_date(_data['checked_at'])} · ${_live ? 'Sem ações de envio.' : 'Prévia por modelo local.'}',
                      style: TextStyle(color: _muted, fontSize: 11),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
