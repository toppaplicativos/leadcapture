import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';

const _paper = Color(0xfff3f6f3),
    _deep = Color(0xff143c30),
    _mint = Color(0xffe3f0e7);
const _types = {
  'info': 'Informativa',
  'calculator': 'Calculadora',
  'lookup': 'Consulta',
  'flow': 'Fluxo',
  'policy': 'Política',
};
const _tones = {
  'professional': 'Profissional',
  'friendly': 'Amigável',
  'casual': 'Casual',
  'formal': 'Formal',
};
const _profileFields = {
  'agent_name': 'Nome do agente',
  'objective': 'Objetivo principal',
  'business_context': 'Contexto do negócio',
  'communication_rules': 'Regras de comunicação',
  'training_notes': 'Treinamento global',
  'first_contact_script': 'Primeiro contato',
  'value_proposition': 'Proposta de valor',
  'preferred_terms': 'Termos preferidos',
  'forbidden_terms': 'Termos proibidos',
  'objections': 'Objeções • sinal => resposta',
};
const _channelFields = {
  'persona_override': 'Persona do canal',
  'tone_override': 'Tom específico',
  'training_channel': 'Treinamento do canal',
  'first_contact_override': 'Primeiro contato',
  'channel_rules': 'Regras específicas',
  'faq_json': 'FAQ • pergunta => resposta',
};
const _skillFields = {
  'name': 'Nome da habilidade',
  'description': 'Descrição',
  'instructions': 'Instruções',
  'trigger_intents': 'Intenções de disparo',
  'trigger_keywords': 'Palavras-chave',
  'trigger_examples': 'Exemplos de disparo',
  'examples': 'Exemplos • pergunta => resposta',
};
const _squadFields = {
  'escalate_on_request': 'Escalar quando o cliente pedir um humano',
  'escalate_after_3': 'Escalar após 3 trocas sem solução',
  'notify_high_value': 'Notificar pedidos acima de R\$ 500',
  'pause_outside_hours': 'Pausar IA fora do horário comercial',
};
const _channelBools = {
  'enabled': 'Planejar atendimento ativo',
  'split_long_replies': 'Dividir respostas longas',
  'include_catalog': 'Incluir catálogo',
  'include_kb': 'Incluir conhecimento',
  'include_skills': 'Incluir habilidades',
};
const _max = {
  'agent_name': 120,
  'objective': 3000,
  'business_context': 12000,
  'communication_rules': 5000,
  'training_notes': 12000,
  'first_contact_script': 2000,
  'value_proposition': 3000,
  'preferred_terms': 2000,
  'forbidden_terms': 2000,
  'objections': 8000,
  'persona_override': 4000,
  'tone_override': 120,
  'training_channel': 12000,
  'first_contact_override': 3000,
  'channel_rules': 6000,
  'faq_json': 8000,
  'name': 180,
  'description': 3000,
  'instructions': 12000,
  'trigger_intents': 2000,
  'trigger_keywords': 2000,
  'trigger_examples': 5000,
  'examples': 8000,
  'title': 180,
  'content': 12000,
};

class OrgAgentToolsPage extends StatefulWidget {
  const OrgAgentToolsPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.toolPath,
    required this.onLogout,
    this.api,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final String toolPath;
  final Future<void> Function() onLogout;
  final OrgAgentToolsBackend? api;
  @override
  State<OrgAgentToolsPage> createState() => _OrgAgentToolsPageState();
}

class _OrgAgentToolsPageState extends State<OrgAgentToolsPage> {
  late final api = widget.api ?? HttpOrgAgentToolsBackend();
  BrandChoice? brand;
  List<BrandChoice> brands = [];
  WorkspaceAccess? access;
  JsonMap? data;
  JsonMap doc = {};
  String? section, error, notice, receipt;
  bool loading = true, dirty = false, saving = false, uncertain = false;
  int epoch = 0, revision = 0, tab = 0, formKey = 0;
  bool get isSkills => ['/habilidades', '/skills'].contains(widget.toolPath);
  bool get isAttendance => widget.toolPath == '/atendente';
  String get path => isSkills ? '/habilidades' : widget.toolPath;
  List<JsonMap> get drafts => objects(data?['drafts']);
  @override
  void initState() {
    super.initState();
    initialize();
  }

  @override
  void dispose() {
    epoch++;
    super.dispose();
  }

  Future<void> initialize([BrandChoice? choice]) async {
    final e = ++epoch;
    setState(() {
      loading = true;
      brand = null;
      error = null;
      notice = null;
      data = null;
      section = null;
      dirty = false;
      uncertain = false;
      access = null;
      receipt = null;
    });
    try {
      final b = await widget.workspace.brands(widget.session);
      final available = b.items.where((v) => v.available).toList();
      if (!mounted || e != epoch) return;
      setState(() => brands = available);
      final chosen = choice == null
          ? available.where((v) => v.id == b.activeId).firstOrNull
          : available.where((v) => v.id == choice.id).firstOrNull;
      if (chosen == null) {
        throw const ApiFailure('Selecione uma organização ativa.');
      }
      if (choice != null && chosen.id != b.activeId) {
        await widget.workspace.activateBrand(widget.session, chosen.id);
      }
      final a = await widget.workspace.access(widget.session, chosen.id);
      if (!a.brandActive || a.maintenance || !a.allows('agent_workspace')) {
        throw const ApiFailure('Agente indisponível para esta organização.');
      }
      final s = await api.snapshot(widget.session, chosen.id);
      if (!mounted || e != epoch) return;
      if (s['brand_id'] != chosen.id ||
          s['mode'] != 'private_draft' ||
          s['execution_enabled'] != false) {
        throw const ApiFailure('Escopo de organização não confirmado.');
      }
      setState(() {
        brand = chosen;
        brands = available;
        access = a;
        data = s;
        loading = false;
      });
      if (isAttendance && tab == 0) edit('profile', object(s['profile']));
      if (isAttendance && tab > 0) {
        final ch = tab == 1 ? 'instagram' : 'whatsapp';
        edit(ch, object(object(s['channels'])[ch]));
      }
      if (!isSkills && !isAttendance && tab == 1) {
        edit('profile', object(s['profile']));
      }
      if (!isSkills && !isAttendance && tab == 2) {
        edit('squad', {
          'escalate_on_request': true,
          'escalate_after_3': true,
          'notify_high_value': false,
          'pause_outside_hours': false,
        });
      }
    } catch (e2) {
      if (mounted && e == epoch) {
        setState(() {
          loading = false;
          error = e2 is ApiFailure
              ? e2.message
              : 'Falha ao carregar organização.';
        });
      }
    }
  }

  Future<bool> canLeave() async {
    if (saving) return false;
    if (!dirty && !uncertain) return true;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              uncertain ? 'Recibo não confirmado' : 'Descartar alterações?',
            ),
            content: Text(
              uncertain
                  ? 'O último salvamento pode ter sido registrado. Atualize para conferir antes de editar.'
                  : 'Seu rascunho tem alterações que ainda não foram salvas.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Continuar aqui'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(uncertain ? 'Atualizar e sair' : 'Descartar'),
              ),
            ],
          ),
        ) ==
        true;
  }

  void edit(String id, JsonMap source) {
    final d = drafts.where((x) => x['section'] == id).firstOrNull;
    setState(() {
      section = id;
      doc = Map<String, dynamic>.of(d == null ? source : object(d['document']));
      revision = d == null ? 0 : (d['revision'] as num).toInt();
      receipt = d == null ? null : str(d['receipt']);
      dirty = d == null && id.startsWith("skill:template-");
      uncertain = false;
      notice = null;
      formKey++;
    });
  }

  void update(String k, dynamic v) {
    setState(() {
      doc[k] = v;
      dirty = true;
      notice = null;
    });
  }

  Future<void> switchTab(int index) async {
    if (index == tab || !await canLeave() || !mounted) return;
    setState(() {
      tab = index;
      section = null;
      dirty = false;
      uncertain = false;
      receipt = null;
      notice = null;
    });
    if (isAttendance) {
      final s = index == 0
          ? 'profile'
          : index == 1
          ? 'instagram'
          : 'whatsapp';
      edit(
        s,
        index == 0
            ? object(data?['profile'])
            : object(object(data?['channels'])[s]),
      );
    } else if (!isSkills && index == 1) {
      edit('profile', object(data?['profile']));
    } else if (!isSkills && index == 2) {
      edit('squad', {
        'escalate_on_request': true,
        'escalate_after_3': true,
        'notify_high_value': false,
        'pause_outside_hours': false,
      });
    }
  }

  Future<void> save() async {
    if (brand == null || section == null || saving || !dirty && !uncertain) {
      return;
    }
    final sid = section!,
        bid = brand!.id,
        current = revision,
        e = epoch,
        payload = Map<String, dynamic>.of(doc);
    if (!uncertain) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Salvar rascunho privado?'),
          content: const Text(
            'O conteúdo ficará na organização selecionada para revisão. Não ativa IA, altera atendimento publicado nem envia mensagens.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Revisar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Salvar rascunho'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted || e != epoch || section != sid) return;
    }
    setState(() {
      saving = true;
      notice = null;
    });
    try {
      final d = await api.save(widget.session, bid, sid, current, payload);
      if (!mounted || e != epoch || section != sid) return;
      if (d['section'] != sid || d['revision'] != current + 1) {
        throw const ApiFailure('Recibo não confirmado.');
      }
      setState(() {
        revision = current + 1;
        receipt = str(d['receipt']);
        dirty = false;
        uncertain = false;
        data!['drafts'] = [...drafts.where((x) => x['section'] != sid), d];
        notice = 'Rascunho privado salvo. Nenhuma alteração publicada.';
      });
    } catch (e2) {
      if (mounted && e == epoch) {
        setState(() {
          notice = e2 is ApiFailure
              ? e2.message
              : 'Não foi possível confirmar o recibo.';
          uncertain =
              e2 is! ApiFailure || e2.status == null || e2.status == 503;
        });
      }
    } finally {
      if (mounted && e == epoch) setState(() => saving = false);
    }
  }

  Future<void> chooseBrand() async {
    if (!await canLeave() || !mounted) return;
    final choice = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Organizações disponíveis')),
            for (final b in brands)
              ListTile(
                title: Text(b.name),
                leading: const Icon(Icons.business_outlined),
                trailing: b.id == brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                onTap: () => Navigator.pop(ctx, b),
              ),
          ],
        ),
      ),
    );
    if (mounted && choice != null && choice.id != brand?.id) initialize(choice);
  }

  Future<void> navigate(String p) async {
    await openDesktopDestination(
      context,
      path: p,
      currentPath: path,
      session: widget.session,
      access: access,
      enabled: !loading && !saving,
      confirmLeave: canLeave,
    );
  }

  Future<void> back() async {
    if (!await canLeave() || !mounted) return;
    if (section != null && (isSkills || (!isAttendance && tab == 3))) {
      setState(() {
        section = null;
        dirty = false;
        uncertain = false;
        receipt = null;
      });
      return;
    }
    Navigator.pushReplacementNamed(
      context,
      '/assistente',
      arguments: widget.session,
    );
  }

  String get title => isSkills
      ? 'Habilidades'
      : isAttendance
      ? 'Atendente'
      : 'Agente IA';
  List<String> get tabs => isSkills
      ? ['Minhas habilidades', 'Galeria']
      : isAttendance
      ? ['Global', 'Instagram', 'WhatsApp']
      : ['Visão geral', 'Configuração', 'Squad', 'Conhecimento'];
  Widget card(
    Widget child, {
    Color color = Colors.white,
    EdgeInsets padding = const EdgeInsets.all(16),
  }) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color,
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(18),
    ),
    child: child,
  );
  Widget heading(String title, String desc) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          color: _deep,
        ),
      ),
      const SizedBox(height: 4),
      Text(desc, style: const TextStyle(color: muted, fontSize: 12)),
    ],
  );
  Widget metric(String label, String value, IconData icon) => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: emerald, size: 21),
        const SizedBox(height: 10),
        Text(
          value,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: _deep,
          ),
        ),
        Text(label, style: const TextStyle(fontSize: 12, color: muted)),
      ],
    ),
  );
  String source(String v) => switch (v) {
    'brand' => 'Configuração da marca',
    'legacy_brand' => 'Configuração legada da marca',
    'not_configured' => 'Sem configuração registrada',
    _ => 'Dados não disponíveis',
  };
  Widget overview(bool wide) {
    final stats = object(data?['profile_fields']),
        skills = objects(data?['skills']),
        ai = data?['global_ai'];
    final total = skills.length,
        active = skills.where((s) => s['is_active'] == true).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'CENTRAL DE ATENDIMENTO INTELIGENTE',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: Color(0xffa9cfb4),
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                str(object(data?['profile'])['agent_name']).isEmpty
                    ? 'Seu agente comercial'
                    : str(object(data?['profile'])['agent_name']),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 27,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                source(str(data?['profile_source'])),
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    ai == true
                        ? Icons.check_circle_outline
                        : ai == false
                        ? Icons.pause_circle_outline
                        : Icons.help_outline,
                    color: Colors.white,
                    size: 20,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      ai == true
                          ? 'IA ativa no legado'
                          : ai == false
                          ? 'IA pausada no legado'
                          : 'Estado operacional não confirmado',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          color: _deep,
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (c, b) {
            final cols = b.maxWidth >= 680 ? 3 : 2;
            final width = (b.maxWidth - (cols - 1) * 10) / cols;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                SizedBox(
                  width: width,
                  child: metric(
                    'Campos configurados',
                    "${stats['defined'] ?? 0}/${stats['total'] ?? 7}",
                    Icons.assignment_outlined,
                  ),
                ),
                SizedBox(
                  width: width,
                  child: metric(
                    'Habilidades na marca',
                    data?['skills_available'] == true ? '$active/$total' : '—',
                    Icons.psychology_outlined,
                  ),
                ),
                SizedBox(
                  width: width,
                  child: metric(
                    'Rascunhos privados',
                    '${drafts.length}',
                    Icons.edit_note,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(
                'Próximos passos',
                'Prepare cada parte antes de ativar no ambiente homologado.',
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.tune, color: emerald),
                title: const Text('Revisar perfil global'),
                subtitle: const Text('Identidade, objetivo, contexto e termos'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => switchTab(1),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.headset_mic_outlined, color: emerald),
                title: const Text('Treinamento multicanal'),
                subtitle: const Text('Instagram e WhatsApp'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => navigate('/atendente'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.psychology_outlined, color: emerald),
                title: const Text('Habilidades e templates'),
                subtitle: const Text('Instruções, exemplos e gatilhos'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => navigate('/habilidades'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.support_agent_outlined,
                  color: emerald,
                ),
                title: const Text('Regras de escalonamento'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => switchTab(2),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        card(
          heading(
            'Ativação operacional não iniciada',
            'O estado acima vem da configuração legada quando disponível. Edições são rascunhos; nenhuma resposta, notificação ou chamada de IA é disparada.',
          ),
        ),
      ],
    );
  }

  Widget textField(String k, String label, {int minLines = 1}) => TextFormField(
    key: ValueKey('$formKey:$k'),
    initialValue: str(doc[k]),
    enabled: !saving && !uncertain,
    minLines: minLines,
    maxLines: minLines == 1 ? 1 : minLines + 3,
    maxLength: _max[k] ?? 12000,
    onChanged: (v) => update(k, v),
    decoration: InputDecoration(
      labelText: label,
      alignLabelWithHint: true,
      counterText: '',
      border: const OutlineInputBorder(),
    ),
  );
  Widget numberField(String k, String label, int min, int max) => TextFormField(
    key: ValueKey('$formKey:$k'),
    initialValue: str(doc[k]),
    enabled: !saving && !uncertain,
    keyboardType: TextInputType.number,
    onChanged: (s) => update(k, int.tryParse(s) ?? 0),
    decoration: InputDecoration(
      labelText: label,
      helperText: '$min–$max',
      border: const OutlineInputBorder(),
    ),
  );
  Widget select(String key, String label, Map<String, String> choices) =>
      DropdownButtonFormField<String>(
        key: ValueKey('$formKey:$key'),
        initialValue: choices.containsKey(doc[key]) ? doc[key] as String : null,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        items: [
          for (final e in choices.entries)
            DropdownMenuItem(value: e.key, child: Text(e.value)),
        ],
        onChanged: saving || uncertain
            ? null
            : (v) {
                if (v != null) update(key, v);
              },
      );
  Widget toggle(String key, String label) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(
      label,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    ),
    value: doc[key] == true,
    onChanged: saving || uncertain ? null : (b) => update(key, b),
  );
  Widget fieldGrid(List<Widget> fields, bool wide) => LayoutBuilder(
    builder: (context, b) {
      final columns = wide && b.maxWidth >= 670 ? 2 : 1;
      final width = (b.maxWidth - (columns - 1) * 14) / columns;
      return Wrap(
        spacing: 14,
        runSpacing: 14,
        children: [
          for (final field in fields) SizedBox(width: width, child: field),
        ],
      );
    },
  );
  Widget editor(bool wide) {
    final s = section!;
    final profile = s == 'profile',
        channel = s == 'instagram' || s == 'whatsapp',
        skill = s.startsWith('skill:'),
        knowledge = s.startsWith('knowledge:') || s == 'knowledge';
    final fields = <Widget>[];
    if (profile) {
      fields.add(textField('agent_name', 'Nome do agente'));
      fields.add(select('tone', 'Tom', _tones));
      fields.add(numberField('max_length', 'Limite de caracteres', 100, 1200));
      fields.add(toggle('include_emojis', 'Permitir emojis'));
      for (final e in _profileFields.entries.where(
        (e) => e.key != 'agent_name',
      )) {
        fields.add(
          textField(e.key, e.value, minLines: e.key.endsWith('terms') ? 2 : 3),
        );
      }
    } else if (channel) {
      fields.addAll([
        select('sales_mode', 'Modo de vendas', {
          'off': 'Desligado',
          'assist': 'Assistido',
          'full': 'Completo',
        }),
        numberField(
          'max_chars',
          'Caracteres por mensagem',
          50,
          s == 'instagram' ? 1000 : 4096,
        ),
        numberField('max_bubbles', 'Máximo de balões', 1, 5),
      ]);
      for (final e in _channelFields.entries) {
        fields.add(
          textField(e.key, e.value, minLines: e.key == 'tone_override' ? 1 : 3),
        );
      }
      for (final e in _channelBools.entries) {
        fields.add(toggle(e.key, e.value));
      }
    } else if (skill) {
      fields.add(select('skill_type', 'Tipo', _types));
      for (final e in _skillFields.entries) {
        fields.add(
          textField(e.key, e.value, minLines: e.key == 'name' ? 1 : 3),
        );
      }
    } else if (knowledge) {
      fields.add(
        select('category', 'Categoria', {
          'faq': 'FAQ',
          'produto': 'Produto',
          'politica': 'Política',
          'atendimento': 'Atendimento',
          'training': 'Treinamento',
        }),
      );
      fields.add(textField('title', 'Título'));
      fields.add(textField('content', 'Conteúdo', minLines: 6));
    } else {
      for (final e in _squadFields.entries) {
        fields.add(toggle(e.key, e.value));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (skill || knowledge)
                    IconButton(
                      onPressed: back,
                      icon: const Icon(Icons.arrow_back),
                      tooltip: 'Voltar à lista',
                    ),
                  Expanded(
                    child: heading(
                      profile
                          ? 'Identidade e treinamento'
                          : channel
                          ? (s == 'instagram'
                                ? 'Treinamento Instagram'
                                : 'Treinamento WhatsApp')
                          : skill
                          ? 'Preparar habilidade'
                          : knowledge
                          ? 'Texto de conhecimento'
                          : 'Escalonamento humano',
                      profile
                          ? source(str(data?['profile_source']))
                          : channel
                          ? source(str(object(data?['channel_sources'])[s]))
                          : 'Rascunho privado • sem execução',
                    ),
                  ),
                  if (revision > 0)
                    Chip(label: Text('v$revision'), backgroundColor: _mint),
                ],
              ),
              const SizedBox(height: 16),
              fieldGrid(fields, wide),
              const SizedBox(height: 14),
              if (receipt != null)
                Text(
                  'Recibo privado: ${receipt!.substring(0, receipt!.length.clamp(0, 12).toInt())}…',
                  style: const TextStyle(color: emerald, fontSize: 11),
                ),
            ],
          ),
        ),
        if (channel) ...[
          const SizedBox(height: 12),
          _PreviewBox(
            key: ValueKey(s),
            maxChars: doc['max_chars'] is int ? doc['max_chars'] as int : 900,
            split: doc['split_long_replies'] == true,
            maxBubbles: doc['max_bubbles'] is int
                ? doc['max_bubbles'] as int
                : 3,
          ),
        ],
        if (s == 'squad') ...[
          const SizedBox(height: 12),
          card(
            heading(
              'Regra não publicada',
              'A origem legada gravava a regra na primeira loja retornada. Aqui nenhuma loja é alterada automaticamente.',
            ),
          ),
        ],
      ],
    );
  }

  Widget saveBar(bool wide) => Container(
    width: double.infinity,
    padding: EdgeInsets.symmetric(horizontal: wide ? 22 : 12, vertical: 9),
    decoration: const BoxDecoration(
      color: Colors.white,
      border: Border(top: BorderSide(color: line)),
    ),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1240),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (notice != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  notice!,
                  style: TextStyle(
                    fontSize: 12,
                    color: dirty || uncertain ? Colors.redAccent : emerald,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (wide)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      revision == 0
                          ? 'Rascunho privado • sem publicação'
                          : 'Rascunho privado · v$revision • sem publicação',
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                  ),
                  saveButton(),
                ],
              )
            else ...[
              Text(
                revision == 0
                    ? 'Rascunho privado • sem publicação'
                    : 'Rascunho privado · v$revision • sem publicação',
                style: const TextStyle(color: muted, fontSize: 11),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 5),
              saveButton(),
            ],
          ],
        ),
      ),
    ),
  );
  Widget saveButton() => FilledButton.icon(
    key: const Key('org-agent-save'),
    onPressed: saving || !dirty && !uncertain ? null : save,
    icon: const Icon(Icons.save_outlined),
    label: Text(
      saving
          ? 'Salvando…'
          : uncertain
          ? 'Repetir mesma revisão'
          : 'Salvar rascunho privado',
    ),
  );

  JsonMap emptySkill([JsonMap? tpl]) => {
    for (final k in _skillFields.keys) k: '',
    'skill_type': 'info',
    if (tpl != null) ...{
      'name': str(tpl['name']),
      'description': str(tpl['description']),
      'skill_type': str(tpl['skill_type'], 'info'),
      'instructions': str(tpl['base_instructions']),
      'trigger_keywords': (tpl['base_keywords'] as List? ?? [])
          .map((x) => str(x))
          .join('\n'),
      'trigger_examples': (tpl['base_examples'] as List? ?? [])
          .map((x) => str(x))
          .join('\n'),
      'examples': objects(
        tpl['base_qa'],
      ).map((x) => '${str(x['q'])} => ${str(x['a'])}').join('\n'),
    },
  };
  Widget listTileCard(
    String title,
    String sub,
    IconData icon,
    VoidCallback onTap, {
    String? status,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: card(
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: _mint,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: emerald),
        ),
        title: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
        subtitle: Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: status == null
            ? const Icon(Icons.chevron_right)
            : Chip(label: Text(status, style: const TextStyle(fontSize: 11))),
        onTap: onTap,
      ),
    ),
  );
  Widget skills() {
    final items = objects(data?['skills']),
        templates = objects(data?['templates']),
        skillDrafts = drafts
            .where((d) => str(d['section']).startsWith('skill:'))
            .toList();
    if (section != null) {
      return editor(DesktopMenuScope.contentWidth(context) > 850);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(
                tab == 0 ? 'Biblioteca de habilidades' : 'Galeria de templates',
                tab == 0
                    ? 'Habilidades reais da marca e propostas privadas.'
                    : 'Selecione um dos templates históricos e prepare uma versão manual.',
              ),
              const SizedBox(height: 10),
              if (tab == 0)
                FilledButton.icon(
                  onPressed: () => edit(
                    'skill:custom-${DateTime.now().microsecondsSinceEpoch}',
                    emptySkill(),
                  ),
                  icon: const Icon(Icons.add),
                  label: const Text('Nova habilidade'),
                ),
            ],
          ),
          color: _mint,
        ),
        const SizedBox(height: 12),
        if (tab == 0) ...[
          if (data?['skills_available'] != true)
            card(
              heading(
                'Base legada não disponível',
                'Somente os rascunhos privados podem ser consultados.',
              ),
            ),
          for (final d in skillDrafts)
            listTileCard(
              str(object(d['document'])['name'], 'Rascunho'),
              _types[str(object(d['document'])['skill_type'])] ?? 'Habilidade',
              Icons.edit_note,
              () => edit(str(d['section']), object(d['document'])),
              status: 'v${d['revision']}',
            ),
          for (final item in items)
            listTileCard(
              str(object(item['doc'])['name'], 'Habilidade'),
              str(object(item['doc'])['description']),
              Icons.psychology_outlined,
              () => edit('skill:${item['id']}', object(item['doc'])),
              status: item['is_active'] == true ? 'Ativa' : 'Pausada',
            ),
          if (items.isEmpty && skillDrafts.isEmpty)
            card(
              heading(
                'Nenhuma habilidade encontrada',
                'Crie uma proposta ou escolha um template na galeria.',
              ),
            ),
          if (data?['skills_truncated'] == true)
            const Text(
              'Lista limitada a 100 habilidades ou ao tamanho seguro da consulta.',
              style: TextStyle(color: muted),
            ),
        ] else
          for (final t in templates)
            listTileCard(
              str(t['name']),
              str(t['description']),
              Icons.lightbulb_outline,
              () => edit('skill:template-${t['id']}', emptySkill(t)),
              status: t['already_installed'] == true
                  ? 'Já instalada'
                  : _types[str(t['skill_type'])],
            ),
      ],
    );
  }

  Widget knowledge() {
    if (section != null) {
      return editor(DesktopMenuScope.contentWidth(context) > 850);
    }
    final entries = objects(data?['knowledge']),
        pending = drafts
            .where((d) => str(d['section']).startsWith('knowledge:'))
            .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(
                'Base de conhecimento',
                'Organize textos e FAQs antes de publicar no treinamento.',
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: () => edit(
                  'knowledge:new-${DateTime.now().microsecondsSinceEpoch}',
                  {'title': '', 'content': '', 'category': 'faq'},
                ),
                icon: const Icon(Icons.add),
                label: const Text('Novo texto'),
              ),
            ],
          ),
          color: _mint,
        ),
        const SizedBox(height: 12),
        if (data?['knowledge_status'] != 'brand')
          card(
            heading(
              'Base legada sem escopo confirmado',
              'A antiga base utiliza a conta inteira. O Flutter não expõe esses textos entre organizações.',
            ),
          ),
        if (data?['knowledge_truncated'] == true)
          const Text(
            'Lista de conhecimento limitada ao tamanho seguro da consulta.',
            style: TextStyle(fontSize: 11, color: muted),
          ),
        const SizedBox(height: 10),
        for (final d in pending)
          listTileCard(
            str(object(d['document'])['title'], 'Texto privado'),
            str(object(d['document'])['category']),
            Icons.edit_note,
            () => edit(str(d['section']), object(d['document'])),
            status: 'v${d['revision']}',
          ),
        for (final x in entries)
          listTileCard(
            str(x['title']),
            str(x['category']),
            Icons.article_outlined,
            () => edit('knowledge:legacy-${x['id']}', {
              'title': str(x['title']),
              'content': str(x['content']),
              'category':
                  [
                    'faq',
                    'produto',
                    'politica',
                    'atendimento',
                    'training',
                  ].contains(x['category'])
                  ? x['category']
                  : 'training',
            }),
            status: x['active'] == true ? 'Ativo' : 'Pausado',
          ),
      ],
    );
  }

  Widget body(bool wide) {
    if (loading) {
      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          for (var i = 0; i < 5; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: card(SizedBox(height: 40, child: Container(color: _mint))),
            ),
        ],
      );
    }
    if (data == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 42, color: muted),
              const SizedBox(height: 10),
              Text(
                error ?? 'Piloto indisponível.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: () => initialize(),
                child: const Text('Tentar novamente'),
              ),
              if (brands.isNotEmpty)
                TextButton(
                  onPressed: chooseBrand,
                  child: const Text('Escolher organização'),
                ),
              TextButton(
                onPressed: widget.onLogout,
                child: const Text('Entrar novamente'),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: EdgeInsets.all(wide ? 22 : 12),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1240),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isSkills)
                  skills()
                else if (isAttendance)
                  editor(wide)
                else if (tab == 0)
                  overview(wide)
                else if (tab == 3)
                  knowledge()
                else if (section != null)
                  editor(wide)
                else
                  const SizedBox.shrink(),
                const SizedBox(height: 14),
                const Text(
                  'Homologação • sem cobrança, envio ou ativação',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: muted),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = DesktopMenuScope.contentWidth(context) >= 800;
    return PopScope(
      canPop: !dirty && !saving && !uncertain,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: Scaffold(
        backgroundColor: _paper,
        body: SafeArea(
          child: Column(
            children: [
              Container(
                color: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: back,
                      icon: const Icon(Icons.arrow_back),
                      tooltip: 'Voltar',
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            brand?.name ?? 'Organização',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: muted),
                          ),
                        ],
                      ),
                    ),
                    const Chip(label: Text('QA')),
                    IconButton(
                      onPressed: saving || loading ? null : chooseBrand,
                      icon: const Icon(Icons.business_outlined),
                      tooltip: 'Organização',
                    ),
                    IconButton(
                      onPressed: saving
                          ? null
                          : () async {
                              if (await canLeave() && mounted) initialize();
                            },
                      icon: const Icon(Icons.refresh),
                      tooltip: 'Atualizar',
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: DesktopMenuFrame(
                  currentPath: path,
                  access: access,
                  enabled: !saving && !loading,
                  onPath: navigate,
                  child: Column(
                    children: [
                      if (data != null)
                        Container(
                          color: Colors.white,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.all(8),
                            child: Row(
                              children: [
                                for (var i = 0; i < tabs.length; i++)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 7),
                                    child: ChoiceChip(
                                      label: Text(tabs[i]),
                                      selected: tab == i,
                                      onSelected: (yes) {
                                        if (yes) switchTab(i);
                                      },
                                      selectedColor: _mint,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      Expanded(child: body(wide)),
                      if (data != null && section != null) saveBar(wide),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewBox extends StatefulWidget {
  const _PreviewBox({
    super.key,
    required this.maxChars,
    required this.split,
    required this.maxBubbles,
  });
  final int maxChars, maxBubbles;
  final bool split;
  @override
  State<_PreviewBox> createState() => _PreviewBoxState();
}

class _PreviewBoxState extends State<_PreviewBox> {
  final input = TextEditingController();
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final result = previewAgentText(
      input.text,
      widget.maxChars,
      widget.split,
      widget.maxBubbles,
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _mint,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Prévia local de balões',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 17,
              color: _deep,
            ),
          ),
          const Text(
            'Cole uma resposta de exemplo. Não usa o Atlas nem envia mensagem.',
            style: TextStyle(fontSize: 12, color: muted),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: input,
            minLines: 2,
            maxLines: 5,
            maxLength: 12000,
            decoration: const InputDecoration(
              labelText: 'Resposta escrita por você',
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          for (final bubble in result.bubbles)
            Align(
              alignment: Alignment.centerRight,
              child: Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(bubble),
              ),
            ),
          if (result.truncated)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text(
                'Texto excede o limite planejado. Revise antes de usar.',
                style: TextStyle(color: Colors.redAccent),
              ),
            ),
        ],
      ),
    );
  }
}
