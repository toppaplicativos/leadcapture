import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../design.dart';

const _nativeModes = [
  'manual',
  'supervised_review',
  'autonomous_legacy',
  'supervised_legacy',
  'unknown',
];

class NativeAiDecision {
  const NativeAiDecision(this.kind, this.mode, this.at);
  final String kind, mode;
  final DateTime? at;
  factory NativeAiDecision.from(Map<String, dynamic> j) => NativeAiDecision(
    j['type']?.toString() ?? 'other',
    j['mode']?.toString() ?? 'unknown',
    DateTime.tryParse(j['created_at']?.toString() ?? '')?.toLocal(),
  );
  String get label => switch (kind) {
    'human_takeover' => 'Atendimento assumido por humano',
    'review_enabled' => 'Revisão de rascunhos ativada',
    'mode_update' => 'Modo de atendimento atualizado',
    'autonomous_reply' => 'Resposta automática registrada',
    'reply_rejected' => 'Resposta rejeitada pela proteção',
    'send_failed' => 'Falha de envio registrada',
    'auto_escalation' => 'Encaminhado para atendimento humano',
    'bot_loop_blocked' => 'Loop de mensagens bloqueado',
    'global_disabled_skip' => 'IA da marca pausada',
    'affiliate_paused_skip' => 'Assistente da seção pausado',
    _ => 'Evento de atendimento',
  };
}

class NativeAiState {
  NativeAiState(Map<String, dynamic> j)
    : id = j['conversation_id']?.toString() ?? '',
      mode = j['mode']?.toString() ?? '',
      legacyMode = j['legacy_mode']?.toString() ?? '',
      revision = j['revision']?.toString() ?? '',
      globalEnabled = j['global_enabled'] is bool
          ? j['global_enabled'] as bool
          : null,
      updatedAt = DateTime.tryParse(
        j['updated_at']?.toString() ?? '',
      )?.toLocal(),
      capabilities = j['capabilities'] is Map
          ? Map<String, dynamic>.from(j['capabilities'] as Map)
          : const {},
      decisions = (j['decisions'] is List ? j['decisions'] as List : const [])
          .whereType<Map>()
          .map((v) => NativeAiDecision.from(Map<String, dynamic>.from(v)))
          .toList(growable: false) {
    if (!_nativeModes.contains(mode) ||
        ![
          'manual',
          'supervised',
          'autonomous',
          'unknown',
        ].contains(legacyMode) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(revision) ||
        id.isEmpty ||
        (mode == 'supervised_review' && legacyMode != 'manual') ||
        (mode == 'manual' && legacyMode != 'manual') ||
        (mode == 'autonomous_legacy' && legacyMode != 'autonomous') ||
        (mode == 'supervised_legacy' && legacyMode != 'supervised')) {
      throw const ApiFailure('Estado do atendimento não confirmado.');
    }
  }
  final String id, mode, legacyMode, revision;
  final bool? globalEnabled;
  final DateTime? updatedAt;
  final Map<String, dynamic> capabilities;
  final List<NativeAiDecision> decisions;
  bool get legacyAutomatic =>
      mode == 'autonomous_legacy' || mode == 'supervised_legacy';
  bool get reviewOnly => mode == 'supervised_review';
  String get label => switch (mode) {
    'manual' => 'Manual',
    'supervised_review' => 'Revisão humana',
    'autonomous_legacy' => 'Automático legado',
    'supervised_legacy' => 'Supervisionado legado',
    _ => 'Não confirmado',
  };
}

abstract interface class NativeAiBackend {
  Future<NativeAiState> read(Session s, String brand, String id);
  Future<NativeAiState> change(
    Session s,
    String brand,
    String id,
    NativeAiState expected,
    String mode,
  );
}

class HttpNativeAiBackend implements NativeAiBackend {
  HttpNativeAiBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _ownsClient = client == null,
      _origin = Uri.parse(origin) {
    if ((_origin.scheme != 'https' &&
            !(_origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(_origin.host))) ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path)) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client _client;
  final bool _ownsClient;
  final Uri _origin;
  void close() {
    if (_ownsClient) _client.close();
  }

  Future<NativeAiState> _call(
    Session s,
    String brand,
    String id, {
    Map<String, dynamic>? body,
  }) async {
    if (brand.trim().isEmpty || id.trim().isEmpty) {
      throw const ApiFailure('Organização ou conversa não confirmada.');
    }
    final req =
        http.Request(
            body == null ? 'GET' : 'PATCH',
            _origin.resolve(
              '/api/inbox-native-ai/conversations/${Uri.encodeComponent(id)}',
            ),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${s.token}',
            'x-brand-id': brand,
            'Accept': 'application/json',
            'Content-Type': 'application/json',
          });
    if (body != null) req.body = jsonEncode(body);
    try {
      final r = await http.Response.fromStream(
        await _client.send(req).timeout(const Duration(seconds: 20)),
      ).timeout(const Duration(seconds: 20));
      final decoded = jsonDecode(r.body);
      final j = decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
      if (r.statusCode != 200 ||
          j['success'] != true ||
          j['brand_id'] != brand ||
          j['ai'] is! Map) {
        throw ApiFailure(switch (r.statusCode) {
          401 => 'Sua sessão expirou.',
          403 => 'Controle indisponível nesta organização.',
          404 => 'Conversa não encontrada neste contexto.',
          409 => 'O estado mudou. Atualize antes de tentar novamente.',
          _ => 'Não foi possível confirmar o controle do atendimento.',
        }, status: r.statusCode);
      }
      final state = NativeAiState(Map<String, dynamic>.from(j['ai'] as Map));
      if (state.id != id) throw const ApiFailure('Conversa não confirmada.');
      return state;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Não foi possível confirmar a operação. Atualize o estado.',
      );
    }
  }

  @override
  Future<NativeAiState> read(Session s, String brand, String id) =>
      _call(s, brand, id);
  @override
  Future<NativeAiState> change(
    Session s,
    String brand,
    String id,
    NativeAiState expected,
    String mode,
  ) {
    if (!['manual', 'supervised_review'].contains(mode) || expected.id != id) {
      throw const ApiFailure('Modo não autorizado.');
    }
    return _call(
      s,
      brand,
      id,
      body: {
        'mode': mode,
        'expected_mode': expected.mode,
        'expected_revision': expected.revision,
        'acknowledge': true,
      },
    );
  }
}

/// Opens a responsive, authoritative conversation control. It never triggers
/// an outbound send; a reviewed text only enters the existing composer.
Future<void> showNativeAiControls(
  BuildContext context, {
  required Session session,
  required String brandId,
  required String conversationId,
  required String displayName,
  required VoidCallback onChanged,
  bool Function(String)? onUseDraft,
  NativeAiBackend? backend,
}) async {
  final local = backend == null ? HttpNativeAiBackend() : null;
  final api = backend ?? local!;
  Widget panel(BuildContext c) => _NativeAiPanel(
    session: session,
    brandId: brandId,
    conversationId: conversationId,
    displayName: displayName,
    api: api,
    onChanged: onChanged,
    onUseDraft: onUseDraft,
  );
  try {
    if (MediaQuery.sizeOf(context).width < 650) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.white,
        showDragHandle: true,
        builder: (c) => SizedBox(
          height: MediaQuery.sizeOf(c).height * .87,
          child: panel(c),
        ),
      );
    } else {
      await showDialog<void>(
        context: context,
        builder: (c) => Dialog(
          backgroundColor: Colors.white,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          child: SizedBox(
            width: 570,
            height: MediaQuery.sizeOf(c).height < 820
                ? MediaQuery.sizeOf(c).height - 60
                : 760,
            child: panel(c),
          ),
        ),
      );
    }
  } finally {
    local?.close();
  }
}

class _NativeAiPanel extends StatefulWidget {
  const _NativeAiPanel({
    required this.session,
    required this.brandId,
    required this.conversationId,
    required this.displayName,
    required this.api,
    required this.onChanged,
    this.onUseDraft,
  });
  final Session session;
  final String brandId, conversationId, displayName;
  final NativeAiBackend api;
  final VoidCallback onChanged;
  final bool Function(String)? onUseDraft;
  @override
  State<_NativeAiPanel> createState() => _NativeAiPanelState();
}

class _NativeAiPanelState extends State<_NativeAiPanel> {
  NativeAiState? state;
  String? error;
  bool busy = false, loading = true, uncertain = false, showHistory = false;
  final draft = TextEditingController();
  String? draftNotice;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    draft.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
      uncertain = false;
      state = null;
    });
    try {
      final value = await widget.api.read(
        widget.session,
        widget.brandId,
        widget.conversationId,
      );
      if (mounted) {
        setState(() {
          state = value;
          loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          error = e is ApiFailure
              ? e.message
              : 'Não foi possível consultar o estado.';
        });
      }
    }
  }

  Future<void> _choose(String mode) async {
    final old = state;
    if (old == null ||
        busy ||
        uncertain ||
        old.mode == mode ||
        old.capabilities[mode] != true) {
      return;
    }
    final review = mode == 'supervised_review';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        constraints: const BoxConstraints(maxWidth: 520),
        title: Text(
          review ? 'Ativar revisão humana?' : 'Assumir atendimento manual?',
        ),
        content: Text(
          review
              ? 'Pausa novas respostas automáticas da IA desta conversa e permite preparar um rascunho para revisar. Não gera texto com IA nem envia mensagens. Fluxos automáticos separados e disparos já iniciados não são cancelados.'
              : 'Pausa novas respostas automáticas da IA desta conversa. Fluxos automáticos separados e disparos já iniciados não são cancelados.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(review ? 'Ativar revisão' : 'Assumir'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || state != old) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.api.change(
        widget.session,
        widget.brandId,
        widget.conversationId,
        old,
        mode,
      );
      if (result.mode != mode) {
        throw const ApiFailure(
          'A alteração não foi confirmada. Atualize o estado.',
        );
      }
      if (mounted) {
        setState(() {
          state = result;
          busy = false;
        });
        widget.onChanged();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          uncertain = true;
          error = e is ApiFailure
              ? e.message
              : 'Alteração não confirmada. Atualize antes de agir.';
        });
      }
    }
  }

  Future<void> _useDraft() async {
    final value = draft.text.trim();
    if (value.isEmpty ||
        value.length > 4096 ||
        busy ||
        uncertain ||
        state?.reviewOnly != true) {
      return;
    }
    if (widget.onUseDraft != null) {
      var inserted = false;
      try {
        inserted = widget.onUseDraft!(value);
      } catch (_) {}
      if (!mounted) return;
      if (inserted) {
        Navigator.pop(context);
      } else {
        setState(
          () => draftNotice =
              'O editor não está disponível. Seu rascunho permanece aqui; copie ou tente novamente.',
        );
      }
    } else {
      await _copyDraft();
    }
  }

  Future<void> _copyDraft() async {
    final value = draft.text.trim();
    if (value.isEmpty || value.length > 4096) return;
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (mounted) {
        setState(
          () => draftNotice =
              'Rascunho copiado. Revise no editor antes de enviar.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => draftNotice =
              'Não foi possível copiar. Seu rascunho permanece aqui.',
        );
      }
    }
  }

  String _when(DateTime? at) {
    if (at == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(at.day)}/${two(at.month)} · ${two(at.hour)}:${two(at.minute)}';
  }

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 10),
    child: Text(
      title,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
    ),
  );
  Widget _modeTile({
    required IconData icon,
    required String title,
    required String detail,
    required bool selected,
    required VoidCallback? action,
    bool locked = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected ? const Color(0xffe8f7ef) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(
            color: selected ? emerald.withValues(alpha: .35) : line,
          ),
        ),
        child: InkWell(
          onTap: action,
          borderRadius: BorderRadius.circular(15),
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: selected ? const Color(0xffd2efde) : canvas,
                  ),
                  child: Icon(
                    icon,
                    color: selected ? emerald : muted,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        detail,
                        style: const TextStyle(
                          fontSize: 12,
                          color: muted,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  locked
                      ? Icons.lock_outline
                      : selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked,
                  color: selected ? emerald : muted,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _notice(
    IconData icon,
    String text, {
    Color foreground = muted,
    Color background = canvas,
  }) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: foreground, size: 19),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: foreground, fontSize: 12, height: 1.45),
          ),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final current = state;
    return PopScope(
      canPop: !busy,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 16, 14, 14),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: ink,
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: const Icon(
                    Icons.auto_awesome_outlined,
                    color: Colors.white,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Controle do atendimento',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.5,
                        ),
                      ),
                      Text(
                        widget.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: muted),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: busy ? null : () => Navigator.pop(context),
                  tooltip: 'Fechar',
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: loading
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 14),
                        Text('Consultando atendimento…'),
                      ],
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
                    children: [
                      if (error != null) ...[
                        _notice(
                          Icons.error_outline,
                          error!,
                          foreground: Colors.red.shade800,
                          background: const Color(0xfffff0ee),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: busy ? null : _load,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Atualizar estado'),
                        ),
                      ],
                      if (current != null) ...[
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: current.legacyAutomatic
                                ? const Color(0xfffff4df)
                                : const Color(0xffeef7f2),
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Text(
                                    'MODO ATUAL',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: muted,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: .8,
                                    ),
                                  ),
                                  const Spacer(),
                                  if (!uncertain)
                                    IconButton(
                                      onPressed: busy ? null : _load,
                                      tooltip: 'Atualizar estado',
                                      icon: const Icon(Icons.refresh, size: 18),
                                      padding: EdgeInsets.zero,
                                      visualDensity: VisualDensity.compact,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                uncertain
                                    ? 'Estado a confirmar'
                                    : current.label,
                                style: const TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -.5,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                current.legacyAutomatic
                                    ? 'Modo herdado. Pode enviar automaticamente quando a IA da marca estiver ativa.'
                                    : current.reviewOnly
                                    ? 'IA legada em manual. A revisão é feita pelo operador, sem geração de IA.'
                                    : current.mode == 'manual'
                                    ? 'Novas respostas automáticas da IA desta conversa pausadas.'
                                    : 'O estado legado não pôde ser confirmado.',
                                style: const TextStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  color: muted,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 7,
                                runSpacing: 5,
                                children: [
                                  Chip(
                                    avatar: Icon(
                                      current.globalEnabled == true
                                          ? Icons.circle
                                          : Icons.pause_circle_outline,
                                      size: 13,
                                      color: current.globalEnabled == true
                                          ? emerald
                                          : muted,
                                    ),
                                    label: Text(
                                      current.globalEnabled == null
                                          ? 'IA da marca não confirmada'
                                          : current.globalEnabled == true
                                          ? 'IA da marca ativa'
                                          : 'IA da marca pausada',
                                    ),
                                    labelStyle: const TextStyle(fontSize: 11),
                                    side: BorderSide.none,
                                    backgroundColor: Colors.white,
                                  ),
                                  if (current.updatedAt != null)
                                    Chip(
                                      label: Text(_when(current.updatedAt)),
                                      labelStyle: const TextStyle(fontSize: 11),
                                      side: BorderSide.none,
                                      backgroundColor: Colors.white,
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        _section('Escolha como atender'),
                        _modeTile(
                          icon: Icons.person_outline,
                          title: 'Manual',
                          detail:
                              'O atendente escreve e confirma cada resposta.',
                          selected: current.mode == 'manual' && !uncertain,
                          action:
                              busy ||
                                  uncertain ||
                                  current.capabilities['manual'] != true
                              ? null
                              : () => _choose('manual'),
                        ),
                        _modeTile(
                          icon: Icons.rate_review_outlined,
                          title: 'Revisão humana',
                          detail:
                              'Prepare um rascunho e revise antes de levá-lo ao editor. Sem envio ou geração automática.',
                          selected: current.reviewOnly && !uncertain,
                          action:
                              busy ||
                                  uncertain ||
                                  current.capabilities['supervised_review'] !=
                                      true
                              ? null
                              : () => _choose('supervised_review'),
                        ),
                        _modeTile(
                          icon: Icons.smart_toy_outlined,
                          title: 'Autônomo',
                          detail:
                              'Ativação bloqueada até homologar consentimento, cota, organização e confirmação de envio.',
                          selected: false,
                          action: null,
                          locked: true,
                        ),
                        _notice(
                          Icons.info_outline,
                          'A pausa afeta somente respostas da IA desta conversa. Fluxos separados e envios já iniciados podem continuar.',
                        ),
                        if (busy)
                          const Padding(
                            padding: EdgeInsets.only(top: 14),
                            child: LinearProgressIndicator(),
                          ),
                        if (current.reviewOnly && !uncertain) ...[
                          _section('Preparar rascunho'),
                          const Text(
                            'Escreva ou escolha um modelo simples. Nenhum texto é gerado com IA nesta etapa.',
                            style: TextStyle(fontSize: 12, color: muted),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final item in const [
                                ('Saudação', 'Olá! Como posso ajudar você?'),
                                (
                                  'Verificar informação',
                                  'Vou verificar essa informação e retorno por aqui.',
                                ),
                                (
                                  'Próximo passo',
                                  'Posso te ajudar a organizar o próximo passo?',
                                ),
                              ])
                                ActionChip(
                                  label: Text(item.$1),
                                  onPressed: busy
                                      ? null
                                      : () {
                                          if (draft.text.trim().isEmpty) {
                                            draft.text = item.$2;
                                            setState(() {});
                                          } else {
                                            draft.text =
                                                '${draft.text.trim()}\n${item.$2}';
                                            setState(() {});
                                          }
                                        },
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: draft,
                            enabled: !busy,
                            maxLength: 4096,
                            minLines: 3,
                            maxLines: 5,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              hintText: 'Escreva a resposta para revisão…',
                            ),
                          ),
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            onPressed: busy || draft.text.trim().isEmpty
                                ? null
                                : _useDraft,
                            icon: Icon(
                              widget.onUseDraft == null
                                  ? Icons.copy_outlined
                                  : Icons.edit_note,
                            ),
                            label: Text(
                              widget.onUseDraft == null
                                  ? 'Copiar rascunho'
                                  : 'Usar rascunho no editor',
                            ),
                          ),
                          if (widget.onUseDraft != null)
                            TextButton.icon(
                              onPressed: busy || draft.text.trim().isEmpty
                                  ? null
                                  : _copyDraft,
                              icon: const Icon(Icons.copy_outlined, size: 17),
                              label: const Text('Copiar em vez de inserir'),
                            ),
                          if (draftNotice != null)
                            _notice(Icons.info_outline, draftNotice!),
                        ],
                        _section('Registro de decisões'),
                        if (current.decisions.isEmpty)
                          const Text(
                            'Nenhuma decisão registrada para esta conversa.',
                            style: TextStyle(fontSize: 12, color: muted),
                          )
                        else ...[
                          ...current.decisions
                              .take(showHistory ? 15 : 3)
                              .map(
                                (d) => ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(
                                    Icons.history,
                                    size: 19,
                                    color: muted,
                                  ),
                                  title: Text(
                                    d.label,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  trailing: Text(
                                    _when(d.at),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: muted,
                                    ),
                                  ),
                                ),
                              ),
                          if (current.decisions.length > 3)
                            TextButton(
                              onPressed: () =>
                                  setState(() => showHistory = !showHistory),
                              child: Text(
                                showHistory
                                    ? 'Mostrar menos'
                                    : 'Ver mais decisões',
                              ),
                            ),
                        ],
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
