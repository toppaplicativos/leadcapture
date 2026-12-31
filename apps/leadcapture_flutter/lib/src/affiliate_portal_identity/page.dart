import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../affiliate_portal/api.dart';
import 'models.dart';

const _bg = Color(0xfff4f6f5),
    _ink = Color(0xff172d26),
    _green = Color(0xff145c45),
    _muted = Color(0xff61746a),
    _line = Color(0xffdce6df);
const _pale = Color(0xffe8f3ec);
String _id() => List.generate(
  24,
  (_) => Random.secure().nextInt(16).toRadixString(16),
).join();
const _categories = {
  'whatsapp': 'WhatsApp',
  'leads': 'Oportunidades',
  'clients': 'Clientes',
  'commissions': 'Comissões',
  'sales': 'Vendas',
  'onboarding': 'Treinamento',
  'support': 'Suporte',
  'system': 'Sistema',
};

class AffiliateIdentityPage extends StatefulWidget {
  const AffiliateIdentityPage({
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
  State<AffiliateIdentityPage> createState() => _AffiliateIdentityPageState();
}

class _AffiliateIdentityPageState extends State<AffiliateIdentityPage> {
  Obj data = {},
      profile = {},
      connection = {},
      activeConversation = {},
      prefDraft = {};
  List<Obj> conversations = [], messages = [], alerts = [], events = [];
  bool loading = true,
      detailLoading = false,
      more = false,
      moreMsgs = false,
      showDetail = false,
      security = false,
      preferences = false,
      archived = false,
      dirtyPrefs = false,
      saving = false;
  String error = '',
      conversationError = '',
      filter = 'Todas',
      search = '',
      instance = '',
      activeId = '',
      draftReply = '',
      alertFilter = 'Todas',
      category = 'Todas',
      status = '',
      phonePreview = '',
      profileNotice = '',
      passwordNotice = '';
  String? revision, pendingOperation;
  Obj? pendingPayload;
  bool quietEnabled = false, obscure = true, profileDirty = false;
  int quietStart = 1320, quietEnd = 420, epoch = 0, conversationEpoch = 0;
  Map<String, String> localProfile = {};
  Uint8List? avatarPreview;
  final previewRead = <String>{}, previewArchive = <String>{};
  final currentPassword = TextEditingController(),
      nextPassword = TextEditingController(),
      confirmPassword = TextEditingController(),
      reply = TextEditingController(),
      searchController = TextEditingController(),
      phoneController = TextEditingController();
  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(covariant AffiliateIdentityPage old) {
    super.didUpdateWidget(old);
    if (old.route != widget.route ||
        old.detail != widget.detail ||
        old.api != widget.api) {
      _clear();
      _start();
    }
  }

  @override
  void dispose() {
    for (final c in [
      currentPassword,
      nextPassword,
      confirmPassword,
      reply,
      searchController,
      phoneController,
    ]) {
      c.clear();
      c.dispose();
    }
    avatarPreview = null;
    super.dispose();
  }

  void _clear() {
    epoch++;
    conversationEpoch++;
    data = {};
    profile = {};
    connection = {};
    activeConversation = {};
    conversationError = '';
    conversations = [];
    messages = [];
    alerts = [];
    events = [];
    activeId = '';
    showDetail = false;
    security = false;
    error = '';
    search = '';
    filter = 'Todas';
    alertFilter = 'Todas';
    archived = false;
    instance = '';
    category = 'Todas';
    previewRead.clear();
    previewArchive.clear();
    avatarPreview = null;
    localProfile = {};
    profileDirty = false;
    profileNotice = '';
    passwordNotice = '';
    phonePreview = '';
    draftReply = '';
    pendingOperation = null;
    pendingPayload = null;
    revision = null;
    dirtyPrefs = false;
    quietEnabled = false;
    quietStart = 1320;
    quietEnd = 420;
    saving = false;
    status = '';
    for (final c in [
      currentPassword,
      nextPassword,
      confirmPassword,
      reply,
      searchController,
      phoneController,
    ]) {
      c.clear();
    }
  }

  void _start() {
    preferences =
        widget.detail == 'preferencias' || widget.route == 'preferencias';
    _load();
  }

  String get _route => switch (widget.route) {
    'alertas' || 'preferencias' => 'notificacoes',
    _ => widget.route,
  };
  Future<Obj> _get(String suffix, {Map<String, String>? query}) async {
    final v = await widget.api.get('/native-identity/$suffix', query: query);
    if (v is! Map || v['success'] != true) {
      throw StateError('Dados não confirmados');
    }
    return obj(v);
  }

  Future<void> _load() async {
    final n = ++epoch;
    if (mounted) {
      setState(() {
        loading = true;
        error = '';
      });
    }
    try {
      final r = _route;
      if (r == 'perfil') {
        final p = await _get('profile');
        if (!mounted || n != epoch) return;
        profile = obj(p['profile']);
        localProfile = {
          for (final k in [
            'display_name',
            'phone',
            'city',
            'region',
            'bio',
            'social_instagram',
            'social_whatsapp',
          ])
            k: txt(profile[k]),
        };
        profileDirty = false;
      } else if (r == 'conexoes') {
        final p = await _get('connections');
        if (!mounted || n != epoch) return;
        connection = p;
      } else if (r == 'mensagens') {
        final v = await Future.wait([
          _get('connections'),
          _get(
            'conversations',
            query: {
              'limit': '40',
              if (instance.isNotEmpty) 'instance_id': instance,
            },
          ),
        ]);
        if (!mounted || n != epoch) return;
        connection = v[0];
        conversations = rows(v[1]['conversations']);
        more = yes(v[1]['has_more']);
        if (activeId.isNotEmpty &&
            !conversations.any((c) => c['id'] == activeId)) {
          activeId = '';
          showDetail = false;
          messages = [];
        }
      } else if (preferences) {
        final p = await _get('preferences');
        if (!mounted || n != epoch) return;
        data = p;
        events = rows(p['events']);
        await _readDraft(n);
      } else {
        final p = await _get(
          'alerts',
          query: {'archived': archived.toString()},
        );
        if (!mounted || n != epoch) return;
        data = p;
        alerts = rows(p['alerts']);
      }
      if (!mounted || n != epoch) return;
      setState(() => loading = false);
    } catch (_) {
      if (mounted && n == epoch) {
        setState(() {
          loading = false;
          error = 'Não foi possível confirmar estes dados. Tente atualizar.';
        });
      }
    }
  }

  Future<void> _readDraft(int n) async {
    try {
      final raw = await widget.api.get(
        '/native-drafts',
        query: {'kind': 'identity_preferences'},
      );
      if (!mounted || n != epoch) return;
      final envelope = obj(raw);
      final d = rows(
        envelope['drafts'],
      ).where((e) => e['kind'] == 'identity_preferences').firstOrNull;
      if (d != null) {
        revision = txt(d['revision']).isEmpty ? null : txt(d['revision']);
        final p = obj(d['payload']);
        final stored = rows(p['events']);
        for (final e in events) {
          final saved = stored.where((r) => r['key'] == e['key']).firstOrNull;
          if (saved != null) {
            for (final k in ['push', 'in_app', 'sound', 'quiet']) {
              if (saved[k] is bool) {
                e[k] = saved[k];
              }
            }
            if (yes(e['mandatory'])) {
              e['push'] = true;
              e['in_app'] = true;
            }
          }
        }
        final q = obj(p['quiet_hours']);
        quietEnabled = yes(q['enabled']);
        quietStart = num(q['start_minute']).clamp(0, 1439);
        quietEnd = num(q['end_minute']).clamp(0, 1439);
        status = 'Proposta privada recuperada.';
        dirtyPrefs = false;
      }
    } catch (_) {
      if (mounted && n == epoch) {
        status = 'Não foi possível recuperar uma proposta anterior.';
      }
    }
  }

  Future<void> _openConversation(String id, {bool older = false}) async {
    if (id.isEmpty) return;
    final token = ++conversationEpoch;
    final generation = epoch;
    setState(() {
      if (!older) {
        activeId = id;
        activeConversation = {};
        messages = [];
        reply.clear();
        draftReply = '';
      }
      showDetail = true;
      detailLoading = true;
      conversationError = '';
    });
    try {
      final p = await _get(
        'conversations/${Uri.encodeComponent(id)}',
        query: {'offset': older ? messages.length.toString() : '0'},
      );
      if (!mounted || token != conversationEpoch || generation != epoch) return;
      setState(() {
        activeConversation = obj(p['conversation']);
        final add = rows(p['messages']);
        messages = older ? [...add, ...messages] : add;
        moreMsgs = yes(p['has_more']);
        detailLoading = false;
      });
    } catch (_) {
      if (mounted && token == conversationEpoch) {
        setState(() {
          detailLoading = false;
          conversationError = 'Histórico não confirmado. Atualize.';
        });
      }
    }
  }

  Future<void> _moreConversations() async {
    if (detailLoading) return;
    final n = epoch;
    setState(() => detailLoading = true);
    try {
      final p = await _get(
        'conversations',
        query: {
          'offset': conversations.length.toString(),
          'limit': '40',
          if (instance.isNotEmpty) 'instance_id': instance,
        },
      );
      if (mounted && n == epoch) {
        setState(() {
          final known = conversations.map((r) => r['id']).toSet();
          conversations.addAll(
            rows(p['conversations']).where((r) => !known.contains(r['id'])),
          );
          more = yes(p['has_more']);
          detailLoading = false;
        });
      }
    } catch (_) {
      if (mounted && n == epoch) {
        setState(() {
          detailLoading = false;
          conversationError = 'Não foi possível carregar mais.';
        });
      }
    }
  }

  Future<void> _pickAvatar() async {
    try {
      final f = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1400,
        maxHeight: 1400,
      );
      if (f == null || !mounted) return;
      final size = await f.length();
      if (size > 5 * 1024 * 1024 || size == 0) {
        if (mounted) {
          setState(() => profileNotice = 'Escolha uma imagem de até 5 MB.');
        }
        return;
      }
      final bytes = await f.readAsBytes();
      if (!mounted) return;
      setState(() {
        avatarPreview = bytes;
        profileDirty = true;
        profileNotice = 'Foto selecionada neste aparelho, sem upload.';
      });
    } catch (_) {
      if (mounted) {
        setState(() => profileNotice = 'Seleção local de imagem indisponível.');
      }
    }
  }

  void _previewProfile() {
    if (txt(localProfile['display_name']).isEmpty) {
      setState(() => profileNotice = 'Informe o nome.');
      return;
    }
    if (txt(localProfile['social_whatsapp']).isNotEmpty &&
        !phoneValid(localProfile['social_whatsapp']!)) {
      setState(() => profileNotice = 'Use WhatsApp com DDD e código do país.');
      return;
    }
    if (txt(localProfile['phone']).isNotEmpty &&
        !phoneValid(localProfile['phone']!)) {
      setState(() => profileNotice = 'Confira o telefone de contato.');
      return;
    }
    setState(() {
      profileNotice = 'Prévia conferida. Nenhum dado da conta foi alterado.';
      profileDirty = false;
    });
  }

  void _checkPassword() {
    final issue = passwordError(
      currentPassword.text,
      nextPassword.text,
      confirmPassword.text,
    );
    setState(
      () => passwordNotice = issue.isEmpty
          ? 'Formato conferido localmente. A senha atual não foi verificada e nada foi alterado.'
          : issue,
    );
    if (issue.isEmpty) {
      currentPassword.clear();
      nextPassword.clear();
      confirmPassword.clear();
    }
  }

  void _switchPrefs(bool v) {
    if (preferences == v) return;
    setState(() {
      preferences = v;
      status = '';
      dirtyPrefs = false;
      pendingOperation = null;
      pendingPayload = null;
    });
    _load();
  }

  Future<void> _savePrefs() async {
    if (saving || !dirtyPrefs) return;
    if (quietEnabled && quietStart == quietEnd) {
      setState(
        () =>
            status = 'Escolha horários diferentes para o intervalo silencioso.',
      );
      return;
    }
    final payload =
        pendingPayload ??
        {
          'events': events
              .map(
                (e) => {
                  'key': e['key'],
                  for (final k in ['push', 'in_app', 'sound', 'quiet'])
                    k: yes(e[k]),
                },
              )
              .toList(),
          'quiet_hours': {
            'enabled': quietEnabled,
            'start_minute': quietStart,
            'end_minute': quietEnd,
          },
        };
    final id = pendingOperation ?? _id();
    pendingOperation = id;
    pendingPayload = payload;
    final n = epoch;
    setState(() {
      saving = true;
      status = '';
    });
    try {
      final r = await widget.api.saveDraft(
        'identity_preferences',
        payload,
        operationId: id,
        revision: revision,
      );
      if (!mounted || n != epoch) return;
      final rr = obj(r['draft']);
      if (rr['kind'] != 'identity_preferences' ||
          rr['operation_id'] != id ||
          txt(rr['revision']).isEmpty) {
        throw StateError('Sem recibo');
      }
      setState(() {
        revision = txt(rr['revision'], txt(r['revision'], revision ?? ''));
        if (revision!.isEmpty) revision = null;
        saving = false;
        dirtyPrefs = false;
        pendingOperation = null;
        pendingPayload = null;
        status =
            'Preferências privadas registradas. Push e sistema não foram alterados.';
      });
    } catch (_) {
      if (mounted && n == epoch) {
        setState(() {
          saving = false;
          status =
              'Recibo não confirmado. Tente novamente com a mesma proposta.';
        });
      }
    }
  }

  String _timeLabel(int v) =>
      '${(v ~/ 60).toString().padLeft(2, '0')}:${(v % 60).toString().padLeft(2, '0')}';
  Future<void> _chooseTime(bool start) async {
    final v = start ? quietStart : quietEnd;
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: v ~/ 60, minute: v % 60),
    );
    if (selected != null && mounted) {
      setState(() {
        if (start) {
          quietStart = selected.hour * 60 + selected.minute;
        } else {
          quietEnd = selected.hour * 60 + selected.minute;
        }
        dirtyPrefs = true;
      });
    }
  }

  void _navigate(String route) => widget.navigate(route);
  Widget _tag(String label, {bool green = false, bool warn = false}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: green
              ? _pale
              : warn
              ? const Color(0xffffeed6)
              : const Color(0xffedf1ef),
          borderRadius: BorderRadius.circular(30),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: green
                ? _green
                : warn
                ? const Color(0xff905414)
                : _muted,
          ),
        ),
      );
  Widget _heading(String title, String subtitle, {Widget? trailing}) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: _ink,
              ),
            ),
            if (subtitle.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(
                  subtitle,
                  style: const TextStyle(
                    height: 1.4,
                    fontSize: 13,
                    color: _muted,
                  ),
                ),
              ),
          ],
        ),
      ),
      if (trailing != null) trailing,
    ],
  );
  Widget _card(List<Widget> children, {Color color = Colors.white}) =>
      Container(
        margin: const EdgeInsets.only(bottom: 13),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: color,
          border: Border.all(color: _line),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );
  Widget _note(String text, {IconData icon = Icons.info_outline}) => Container(
    padding: const EdgeInsets.all(13),
    margin: const EdgeInsets.symmetric(vertical: 5),
    decoration: BoxDecoration(
      color: _pale,
      borderRadius: BorderRadius.circular(13),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: _green),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 12, height: 1.4, color: _green),
          ),
        ),
      ],
    ),
  );
  Widget _action(
    String label,
    VoidCallback? onPressed, {
    IconData icon = Icons.check,
    bool outlined = false,
    Key? key,
  }) {
    return outlined
        ? OutlinedButton.icon(
            key: key,
            onPressed: onPressed,
            icon: Icon(icon, size: 17),
            label: Text(label),
          )
        : FilledButton.icon(
            key: key,
            onPressed: onPressed,
            icon: Icon(icon, size: 18),
            label: Text(label),
            style: FilledButton.styleFrom(
              backgroundColor: _green,
              minimumSize: const Size(0, 44),
            ),
          );
  }

  Widget _metric(String title, String value, IconData icon) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: _green, size: 21),
          const SizedBox(height: 8),
          Text(
            value,
            maxLines: 2,
            style: const TextStyle(
              color: _ink,
              fontWeight: FontWeight.w800,
              fontSize: 19,
            ),
          ),
          Text(title, style: const TextStyle(color: _muted, fontSize: 11)),
        ],
      ),
    ),
  );
  Widget _hero(
    String title,
    String subtitle,
    IconData icon, {
    List<Widget> tags = const [],
  }) => Container(
    padding: const EdgeInsets.all(19),
    margin: const EdgeInsets.only(bottom: 13),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xff123f32), Color(0xff236b4e)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(22),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .15),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(icon, color: Colors.white),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'CENTRAL DO AFILIADO',
                style: TextStyle(
                  color: Color(0xffc5e1d1),
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.w800,
            height: 1.12,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          subtitle,
          style: const TextStyle(
            color: Color(0xffd9ebe2),
            fontSize: 13,
            height: 1.35,
          ),
        ),
        if (tags.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Wrap(spacing: 6, runSpacing: 4, children: tags),
          ),
      ],
    ),
  );
  Widget _list(List<Widget> children) => ListView(
    padding: const EdgeInsets.fromLTRB(14, 14, 14, 22),
    children: children,
  );
  Widget _two(
    List<Widget> primary,
    List<Widget> secondary, {
    int? mobileSecondaryAfter,
  }) => LayoutBuilder(
    builder: (c, b) => b.maxWidth >= 740
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 3, child: _list(primary)),
              const VerticalDivider(width: 1, color: _line),
              Expanded(flex: 2, child: _list(secondary)),
            ],
          )
        : _list(
            mobileSecondaryAfter == null
                ? [...primary, ...secondary]
                : [
                    ...primary.take(mobileSecondaryAfter),
                    ...secondary,
                    ...primary.skip(mobileSecondaryAfter),
                  ],
          ),
  );
  Widget _seg(String a, String b, bool chooseB, void Function(bool) changed) =>
      Container(
        margin: const EdgeInsets.only(bottom: 13),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _line),
        ),
        child: Row(
          children: [
            for (final e in [(false, a), (true, b)])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Material(
                    color: e.$1 == chooseB ? _green : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      onTap: () => changed(e.$1),
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 12,
                          horizontal: 4,
                        ),
                        child: Text(
                          e.$2,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: e.$1 == chooseB ? Colors.white : _muted,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
  Widget _field(
    String label,
    String key, {
    int max = 120,
    int lines = 1,
    TextInputType? keyboard,
    IconData? icon,
  }) => Padding(
    padding: const EdgeInsets.only(top: 11),
    child: TextFormField(
      key: ValueKey('profile-$key-$epoch'),
      initialValue: localProfile[key] ?? '',
      maxLength: max,
      maxLines: lines,
      keyboardType: keyboard,
      onChanged: (v) => setState(() {
        localProfile[key] = v;
        profileDirty = true;
        profileNotice = '';
      }),
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: icon == null ? null : Icon(icon, size: 18),
        counterText: '',
        border: const OutlineInputBorder(),
      ),
    ),
  );
  Widget _avatar(double radius) => CircleAvatar(
    radius: radius,
    backgroundColor: _pale,
    foregroundColor: _green,
    child: avatarPreview != null
        ? ClipOval(
            child: Image.memory(
              avatarPreview!,
              width: radius * 2,
              height: radius * 2,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Icon(Icons.person, size: radius),
            ),
          )
        : Text(
            initials(txt(localProfile['display_name'], 'Afiliado')),
            style: TextStyle(
              fontSize: radius * .7,
              fontWeight: FontWeight.w800,
            ),
          ),
  );
  Widget _profile() => _two(
    [
      _hero(
        'Minha conta',
        'Organize sua identidade, seus canais e sua segurança.',
        Icons.account_circle_outlined,
        tags: [
          _tag(
            txt(profile['status'], 'Não confirmado'),
            green: profile['status'] == 'active',
          ),
        ],
      ),
      _seg(
        'Perfil',
        'Segurança',
        security,
        (v) => setState(() {
          security = v;
          currentPassword.clear();
          nextPassword.clear();
          confirmPassword.clear();
          passwordNotice = '';
        }),
      ),
      if (!security) ...[
        _card([
          _heading(
            'Dados pessoais',
            'Edite para conferir a apresentação antes de salvar na conta.',
          ),
          const SizedBox(height: 12),
          _field('Nome completo', 'display_name', icon: Icons.person_outline),
          _field(
            'Telefone',
            'phone',
            max: 30,
            keyboard: TextInputType.phone,
            icon: Icons.call_outlined,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.badge_outlined, color: _green),
            title: const Text('CPF ou CNPJ'),
            subtitle: Text(txt(profile['document'], 'Não cadastrado')),
            trailing: const Icon(Icons.lock_outline, size: 17),
          ),
          _field('Cidade', 'city', icon: Icons.place_outlined),
          _field('Região / UF', 'region'),
          _field('Apresentação', 'bio', max: 400, lines: 3),
        ]),
        _card([
          _heading('Contato público', 'Verifique seus contatos sem publicar.'),
          _field('Instagram', 'social_instagram', icon: Icons.alternate_email),
          _field(
            'WhatsApp de contato',
            'social_whatsapp',
            max: 30,
            keyboard: TextInputType.phone,
            icon: Icons.chat_bubble_outline,
          ),
          const SizedBox(height: 12),
          _action(
            'Conferir prévia',
            profileDirty ? _previewProfile : null,
            key: const Key('profile-preview'),
          ),
          if (profileNotice.isNotEmpty) _note(profileNotice),
        ]),
      ] else
        _card([
          _heading(
            'Senha e acesso',
            'Verificação local de formato; não envia credenciais.',
          ),
          const SizedBox(height: 13),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.mail_outline),
            title: Text(txt(profile['email'], 'Conta do afiliado')),
            subtitle: const Text('E-mail registrado'),
          ),
          for (final e in [
            ('Senha atual', currentPassword),
            ('Nova senha', nextPassword),
            ('Repita a nova senha', confirmPassword),
          ])
            Padding(
              padding: const EdgeInsets.only(top: 11),
              child: TextField(
                controller: e.$2,
                obscureText: obscure,
                enableSuggestions: false,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: e.$1,
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.lock_outline, size: 18),
                ),
              ),
            ),
          TextButton.icon(
            onPressed: () => setState(() => obscure = !obscure),
            icon: Icon(obscure ? Icons.visibility : Icons.visibility_off),
            label: Text(obscure ? 'Mostrar senhas' : 'Ocultar senhas'),
          ),
          _action(
            'Validar formato local',
            _checkPassword,
            icon: Icons.shield_outlined,
          ),
          if (passwordNotice.isNotEmpty) _note(passwordNotice),
        ]),
    ],
    [
      _card([
        _heading(
          'Identidade do afiliado',
          'Prévia privada da sua apresentação',
        ),
        const SizedBox(height: 18),
        Center(child: _avatar(46)),
        const SizedBox(height: 8),
        Center(
          child: Text(
            txt(localProfile['display_name'], 'Seu nome'),
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: _ink,
            ),
          ),
        ),
        Center(
          child: Text(
            [
              localProfile['city'],
              localProfile['region'],
            ].where((v) => v != null && v.isNotEmpty).join(' · '),
            style: const TextStyle(color: _muted),
          ),
        ),
        const SizedBox(height: 12),
        _action(
          'Escolher foto local',
          _pickAvatar,
          icon: Icons.photo_camera_outlined,
          outlined: true,
        ),
        _note(
          avatarPreview != null
              ? 'Foto apenas neste aparelho.'
              : yes(profile['avatar_registered'])
              ? 'Há uma foto cadastrada. O arquivo remoto não é carregado nesta prévia.'
              : 'Nenhuma foto cadastrada.',
        ),
        if (txt(localProfile['bio']).isNotEmpty)
          Text(
            localProfile['bio']!,
            style: const TextStyle(color: _ink, height: 1.4),
          ),
      ]),
      _card([
        _heading('Acessos rápidos', 'Seu atendimento e seus alertas'),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.chat_outlined, color: _green),
          title: const Text('Conexões WhatsApp'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _navigate('conexoes'),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.notifications_outlined, color: _green),
          title: const Text('Preferências de notificação'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _navigate('preferencias'),
        ),
      ]),
      _note(
        'Nenhuma alteração de conta, foto ou senha é enviada durante a homologação.',
        icon: Icons.lock_outline,
      ),
    ],
    mobileSecondaryAfter: 2,
  );
  Widget _connections() {
    final instances = rows(connection['instances']),
        connected = instances.where((r) => r['status'] == 'connected').length;
    final registered = yes(connection['number_registered']);
    return _two(
      [
        _hero(
          'Conexões',
          'Seu número de atendimento e suas sessões, em uma só área.',
          Icons.forum_outlined,
          tags: [
            _tag(
              registered ? 'Número cadastrado' : 'Número pendente',
              green: registered,
              warn: !registered,
            ),
            _tag('Conexão opcional'),
          ],
        ),
        Row(
          children: [
            _metric(
              'Sessões registradas',
              '${instances.length}',
              Icons.devices_outlined,
            ),
            const SizedBox(width: 9),
            _metric('Registradas como online', '$connected', Icons.link),
          ],
        ),
        const SizedBox(height: 13),
        _card([
          _heading(
            'Número de atendimento',
            'Identifica o número que você utiliza no atendimento manual.',
            trailing: _tag(
              registered ? 'Registrado' : 'Pendente',
              green: registered,
              warn: !registered,
            ),
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const CircleAvatar(
              backgroundColor: _pale,
              child: Icon(Icons.call_outlined, color: _green),
            ),
            title: Text(
              txt(connection['registered_number'], 'Nenhum número cadastrado'),
            ),
            subtitle: const Text('Registro existente · final protegido'),
          ),
          TextField(
            controller: phoneController,
            keyboardType: TextInputType.phone,
            maxLength: 19,
            decoration: const InputDecoration(
              labelText: 'Novo número para prévia',
              hintText: '+55 (85) 99999-0000',
              border: OutlineInputBorder(),
            ),
          ),
          _action('Validar formato do número', () {
            setState(
              () => phonePreview = phoneValid(phoneController.text)
                  ? 'Formato válido. Número não registrado; nenhum WhatsApp foi conectado.'
                  : 'Informe número com código do país e DDD.',
            );
          }, icon: Icons.fact_check_outlined),
          if (phonePreview.isNotEmpty) _note(phonePreview),
        ]),
        _card([
          _heading(
            'Sessões WhatsApp',
            'Último registro disponível no banco; não comprova conexão ao vivo.',
          ),
          const SizedBox(height: 8),
          if (instances.isEmpty)
            _note(
              'Nenhuma sessão atribuída a este perfil.',
              icon: Icons.link_off,
            ),
          for (final s in instances)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: _bg,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: _pale,
                      child: Icon(
                        s['status'] == 'connected'
                            ? Icons.link
                            : Icons.link_off,
                        color: _green,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            txt(s['name'], 'Sessão'),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: _ink,
                            ),
                          ),
                          Text(
                            '${txt(s['phone'], 'Número protegido')} · ${shortDate(s['last_connected_at'])}',
                            style: const TextStyle(fontSize: 11, color: _muted),
                          ),
                        ],
                      ),
                    ),
                    _tag(
                      _connectionLabel(txt(s['status'])),
                      green: s['status'] == 'connected',
                      warn: s['status'] == 'error',
                    ),
                  ],
                ),
              ),
            ),
        ]),
      ],
      [
        _card([
          _heading('Conectar uma sessão', 'Prévia do fluxo · sem QR real'),
          const SizedBox(height: 14),
          for (final item in [
            (
              Icons.call_outlined,
              '1. Número registrado',
              'Confirme o cadastro antes de iniciar.',
            ),
            (
              Icons.devices_outlined,
              '2. Dispositivo vinculado',
              'A sessão será exclusiva deste afiliado.',
            ),
            (
              Icons.shield_outlined,
              '3. Confirme autorização',
              'A conexão não permite disparos automaticamente.',
            ),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    backgroundColor: _pale,
                    child: Icon(item.$1, color: _green, size: 19),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.$2,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          item.$3,
                          style: const TextStyle(color: _muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          _note(
            'Vinculação, geração de código, renovação e desconexão serão liberadas após homologação. Use o atendimento manual mesmo offline.',
            icon: Icons.lock_outline,
          ),
        ]),
        _card([
          _heading(
            'Caixa de mensagens',
            'Leia o histórico autorizado das suas sessões.',
          ),
          const SizedBox(height: 12),
          _action(
            'Abrir mensagens',
            () => _navigate('mensagens'),
            icon: Icons.chat_bubble_outline,
          ),
        ]),
      ],
    );
  }

  String _connectionLabel(String s) => switch (s) {
    'connected' => 'Online registrado',
    'disconnected' => 'Offline',
    'connecting' => 'Conectando',
    'error' => 'Falha',
    'qr' => 'Aguardando código',
    _ => 'Não confirmado',
  };
  List<Obj> get _visibleConversations => conversations.where((r) {
    final q = search.toLowerCase();
    return (filter != 'Não lidas' || num(r['unread_count']) > 0) &&
        (filter != 'Grupos' || yes(r['is_group'])) &&
        (q.isEmpty ||
            '${r['contact_name']} ${r['last_message']} ${r['instance_name']}'
                .toLowerCase()
                .contains(q));
  }).toList();
  Widget _conversationList() => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _heading(
              'Conversas',
              'Histórico de suas sessões',
              trailing: IconButton(
                tooltip: 'Atualizar mensagens',
                onPressed: loading ? null : _load,
                icon: const Icon(Icons.refresh),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: searchController,
              onChanged: (v) => setState(() => search = v),
              decoration: const InputDecoration(
                hintText: 'Buscar nas conversas carregadas',
                prefixIcon: Icon(Icons.search),
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final f in ['Todas', 'Não lidas', 'Grupos'])
                  ChoiceChip(
                    label: Text(f),
                    selected: filter == f,
                    onSelected: (_) => setState(() => filter = f),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: instance.isEmpty ? '' : instance,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Sessão',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: [
                const DropdownMenuItem(
                  value: '',
                  child: Text('Todas as minhas sessões'),
                ),
                for (final s in rows(connection['instances']))
                  DropdownMenuItem(
                    value: txt(s['id']),
                    child: Text(
                      txt(s['name']),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) {
                setState(() {
                  instance = v ?? '';
                  activeId = '';
                  showDetail = false;
                  messages = [];
                });
                _load();
              },
            ),
          ],
        ),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          children: [
            if (_visibleConversations.isEmpty)
              _note(
                'Nenhuma conversa encontrada entre os registros carregados.',
              ),
            for (final c in _visibleConversations)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: activeId == c['id'] ? _pale : Colors.white,
                  borderRadius: BorderRadius.circular(15),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(15),
                    onTap: () => _openConversation(txt(c['id'])),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            backgroundColor: _pale,
                            child: yes(c['is_group'])
                                ? const Icon(
                                    Icons.groups_outlined,
                                    color: _green,
                                  )
                                : Text(
                                    initials(txt(c['contact_name'], 'Contato')),
                                    style: const TextStyle(
                                      color: _green,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        txt(c['contact_name'], 'Contato'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          color: _ink,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      shortDate(c['last_message_at']),
                                      style: const TextStyle(
                                        fontSize: 10,
                                        color: _muted,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  txt(c['last_message'], 'Sem prévia'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: _muted,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        txt(c['instance_name'], 'Sessão'),
                                        style: const TextStyle(
                                          fontSize: 10,
                                          color: _green,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (num(c['unread_count']) > 0)
                                      _tag(
                                        '${c['unread_count']} não lida(s)',
                                        green: true,
                                      ),
                                  ],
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
            if (more)
              _action(
                'Carregar mais conversas',
                detailLoading ? null : _moreConversations,
                icon: Icons.expand_more,
                outlined: true,
              ),
          ],
        ),
      ),
    ],
  );
  Widget _bubble(Obj m) {
    final me = yes(m['from_me']);
    final body = txt(m['text']);
    final type = txt(m['type'], 'text');
    return Align(
      alignment: me ? Alignment.centerRight : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: .88,
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: me ? _pale : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (type != 'text')
                Row(
                  children: [
                    const Icon(Icons.attachment, size: 16, color: _muted),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        'Mídia: $type · indisponível nesta prévia',
                        style: const TextStyle(color: _muted, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              if (body.isNotEmpty)
                Text(
                  body,
                  style: const TextStyle(
                    color: _ink,
                    fontSize: 14,
                    height: 1.35,
                  ),
                ),
              if (body.isEmpty && type == 'text')
                const Text(
                  'Conteúdo indisponível',
                  style: TextStyle(color: _muted),
                ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '${shortDate(m['timestamp'])}${me ? ' · ${txt(m['status'], 'não confirmado')}' : ''}',
                  style: const TextStyle(fontSize: 10, color: _muted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _thread(bool narrow) {
    if (activeId.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.forum_outlined, size: 60, color: _green),
              const SizedBox(height: 16),
              const Text(
                'Selecione uma conversa',
                style: TextStyle(
                  fontSize: 20,
                  color: _ink,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Text(
                'Veja seu histórico sem enviar mensagens.',
                textAlign: TextAlign.center,
                style: TextStyle(color: _muted),
              ),
              const SizedBox(height: 16),
              _action(
                'Gerenciar conexões',
                () => _navigate('conexoes'),
                icon: Icons.link,
                outlined: true,
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
          child: Row(
            children: [
              if (narrow)
                IconButton(
                  tooltip: 'Voltar às conversas',
                  onPressed: () => setState(() => showDetail = false),
                  icon: const Icon(Icons.arrow_back),
                ),
              CircleAvatar(
                backgroundColor: _pale,
                child: Text(
                  initials(txt(activeConversation['contact_name'], 'Contato')),
                  style: const TextStyle(
                    color: _green,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      txt(activeConversation['contact_name'], 'Conversa'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      txt(activeConversation['instance_name'], 'Histórico'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: _muted),
                    ),
                  ],
                ),
              ),
              _tag('Somente leitura'),
            ],
          ),
        ),
        Expanded(
          child: detailLoading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  reverse: true,
                  padding: const EdgeInsets.all(14),
                  children: [
                    if (draftReply.isNotEmpty)
                      _note('Prévia local: $draftReply', icon: Icons.edit_note),
                    ...messages.reversed.map(_bubble),
                    if (conversationError.isNotEmpty) _note(conversationError),
                    if (messages.isEmpty && !detailLoading)
                      _note('Nenhuma mensagem confirmada.'),
                    if (moreMsgs)
                      _action(
                        'Carregar anteriores',
                        () => _openConversation(activeId, older: true),
                        outlined: true,
                        icon: Icons.history,
                      ),
                  ],
                ),
        ),
        Material(
          color: Colors.white,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Rascunho local de resposta',
                  style: TextStyle(
                    color: _muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: reply,
                        minLines: 1,
                        maxLines: 3,
                        maxLength: 800,
                        decoration: const InputDecoration(
                          hintText: 'Escreva uma resposta para revisar…',
                          border: OutlineInputBorder(),
                          counterText: '',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: 'Conferir resposta local',
                      onPressed: () =>
                          setState(() => draftReply = reply.text.trim()),
                      icon: const Icon(Icons.preview_outlined),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                const Text(
                  'Nada é enviado ou persistido. O texto permanece apenas nesta tela.',
                  style: TextStyle(fontSize: 10, color: _muted),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _inbox() => LayoutBuilder(
    builder: (c, b) {
      final wide = b.maxWidth >= 720;
      return wide
          ? Row(
              children: [
                SizedBox(
                  width: min(340, b.maxWidth * .4),
                  child: _conversationList(),
                ),
                const VerticalDivider(width: 1, color: _line),
                Expanded(child: _thread(false)),
              ],
            )
          : showDetail
          ? _thread(true)
          : _conversationList();
    },
  );
  String _alertKey(Obj r) => '${r['source']}:${r['id']}';
  bool _read(Obj r) => yes(r['is_read']) || previewRead.contains(_alertKey(r));
  bool _archive(Obj r) =>
      yes(r['is_archived']) || previewArchive.contains(_alertKey(r));
  List<Obj> get _visibleAlerts => alerts
      .where(
        (r) =>
            (archived || !_archive(r)) &&
            (alertFilter != 'Não lidos' || !_read(r)) &&
            (alertFilter != 'Críticos' ||
                ['critical', 'high', 'error'].contains(r['priority'])) &&
            (alertFilter != 'Ação' || yes(r['action_required'])),
      )
      .toList();
  Widget _alertCard(Obj a) {
    final isRead = _read(a), archive = _archive(a);
    return _card([
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            backgroundColor: _pale,
            child: Icon(
              isRead
                  ? Icons.notifications_none
                  : Icons.notifications_active_outlined,
              color: _green,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  txt(a['title'], 'Alerta'),
                  style: TextStyle(
                    fontSize: 15,
                    color: _ink,
                    fontWeight: isRead ? FontWeight.w600 : FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  shortDate(a['created_at']),
                  style: const TextStyle(fontSize: 11, color: _muted),
                ),
              ],
            ),
          ),
          if (!isRead) _tag('Novo', green: true),
        ],
      ),
      const SizedBox(height: 9),
      Text(
        txt(a['body'], 'Sem conteúdo adicional'),
        style: const TextStyle(fontSize: 13, color: _ink, height: 1.4),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          _tag(a['source'] == 'distribution' ? 'Distribuição' : 'Aplicativo'),
          if (yes(a['action_required'])) _tag('Requer ação', warn: true),
          if (['critical', 'high', 'error'].contains(a['priority']))
            _tag('Prioridade alta', warn: true),
        ],
      ),
      if (!archived && !archive)
        Wrap(
          spacing: 5,
          children: [
            if (!isRead)
              TextButton.icon(
                onPressed: () => setState(() => previewRead.add(_alertKey(a))),
                icon: const Icon(Icons.done, size: 16),
                label: const Text('Marcar localmente'),
              ),
            TextButton.icon(
              onPressed: () => setState(() => previewArchive.add(_alertKey(a))),
              icon: const Icon(Icons.archive_outlined, size: 16),
              label: const Text('Arquivar localmente'),
            ),
          ],
        ),
      if (previewRead.contains(_alertKey(a)) ||
          previewArchive.contains(_alertKey(a)))
        TextButton(
          onPressed: () => setState(() {
            previewRead.remove(_alertKey(a));
            previewArchive.remove(_alertKey(a));
          }),
          child: const Text('Desfazer prévia'),
        ),
    ]);
  }

  Widget _notifications() {
    final sources = obj(data['sources']);
    final unread = alerts.where((r) => !_read(r) && !_archive(r)).length;
    return _two(
      [
        _hero(
          'Notificações',
          'Acompanhe alertas e preferências do programa.',
          Icons.notifications_active_outlined,
        ),
        _seg('Caixa de entrada', 'Preferências', false, _switchPrefs),
        Row(
          children: [
            _metric(
              'Não lidos carregados',
              '$unread',
              Icons.mark_email_unread_outlined,
            ),
            const SizedBox(width: 9),
            _metric(
              'Alertas carregados',
              '${alerts.length}',
              Icons.notifications_none,
            ),
          ],
        ),
        const SizedBox(height: 12),
        _card([
          _heading(
            archived ? 'Arquivados' : 'Caixa de entrada',
            'Filtre seus alertas; ações nesta tela são prévias locais.',
            trailing: IconButton(
              tooltip: 'Alternar arquivo',
              onPressed: () => setState(() {
                archived = !archived;
                alertFilter = 'Todas';
                _load();
              }),
              icon: Icon(
                archived ? Icons.inbox_outlined : Icons.archive_outlined,
              ),
            ),
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 5,
            children: [
              for (final f in ['Todas', 'Não lidos', 'Críticos', 'Ação'])
                ChoiceChip(
                  label: Text(f),
                  selected: alertFilter == f,
                  onSelected: (_) => setState(() => alertFilter = f),
                ),
            ],
          ),
          if (!yes(sources['app']) || !yes(sources['distribution']))
            _note(
              'Uma fonte está indisponível. A lista pode estar incompleta.',
            ),
          if (yes(data['has_more']))
            _note('Mostrando até 100 registros recentes.'),
        ]),
        if (_visibleAlerts.isEmpty)
          _note('Nenhum alerta corresponde ao filtro.'),
        ..._visibleAlerts.map(_alertCard),
      ],
      [
        _card([
          _heading(
            'Controle de avisos',
            'Defina quais eventos devem aparecer e seu horário de descanso.',
          ),
          const SizedBox(height: 12),
          _action(
            'Configurar preferências',
            () => _switchPrefs(true),
            icon: Icons.tune,
          ),
          _note(
            'Marcar como lido ou arquivar nesta fase não muda o registro no servidor.',
            icon: Icons.lock_outline,
          ),
        ]),
        if (previewRead.isNotEmpty || previewArchive.isNotEmpty)
          _card([
            _heading(
              'Revisão local',
              '${previewRead.length} lidos · ${previewArchive.length} arquivados',
            ),
            const SizedBox(height: 8),
            _action(
              'Desfazer todas as prévias',
              () => setState(() {
                previewRead.clear();
                previewArchive.clear();
              }),
              icon: Icons.undo,
              outlined: true,
            ),
          ]),
      ],
    );
  }

  Widget _eventCard(Obj e) {
    final mandatory = yes(e['mandatory']),
        locked = saving || pendingOperation != null;
    return _card([
      Row(
        children: [
          Expanded(
            child: Text(
              txt(e['label']),
              style: const TextStyle(fontWeight: FontWeight.w800, color: _ink),
            ),
          ),
          if (mandatory) _tag('Obrigatório', warn: true),
        ],
      ),
      Text(
        txt(_categories[e['category']], txt(e['category'])),
        style: const TextStyle(color: _muted, fontSize: 11),
      ),
      for (final entry in [
        ('push', 'Push'),
        ('in_app', 'No aplicativo'),
        ('sound', 'Som'),
        ('quiet', 'Respeitar horário silencioso'),
      ])
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(entry.$2, style: const TextStyle(fontSize: 13)),
          value: yes(e[entry.$1]),
          onChanged:
              locked ||
                  (mandatory && ['push', 'in_app'].contains(entry.$1)) ||
                  (entry.$1 == 'push' && !yes(e['push_allowed'])) ||
                  (entry.$1 == 'sound' && !yes(e['sound_allowed']))
              ? null
              : (v) => setState(() {
                  e[entry.$1] = v;
                  dirtyPrefs = true;
                }),
        ),
    ]);
  }

  Widget _preferences() {
    final filtered = events
        .where((e) => category == 'Todas' || e['category'] == category)
        .toList();
    final locked = saving || pendingOperation != null;
    return _two(
      [
        _hero(
          'Preferências',
          'Planeje os avisos do seu programa e o período de silêncio.',
          Icons.tune,
          tags: [_tag('Proposta privada')],
        ),
        _seg('Caixa de entrada', 'Preferências', true, _switchPrefs),
        _card([
          _heading(
            'Categorias e eventos',
            'Preferências existentes da conta são somente leitura; esta proposta é por marca.',
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: category,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Categoria',
              border: OutlineInputBorder(),
            ),
            items: [
              const DropdownMenuItem(
                value: 'Todas',
                child: Text('Todas as categorias'),
              ),
              for (final k
                  in events
                      .map((e) => txt(e['category']))
                      .where((k) => k.isNotEmpty)
                      .toSet())
                DropdownMenuItem(value: k, child: Text(txt(_categories[k], k))),
            ],
            onChanged: (v) => setState(() => category = v ?? 'Todas'),
          ),
          if (!yes(data['catalog_available']) ||
              !yes(data['account_preferences_available']))
            _note(
              'Configuração anterior não confirmada; padrões exibidos como proposta.',
            ),
        ]),
        ...filtered.map(_eventCard),
      ],
      [
        _card([
          _heading(
            'Este aparelho',
            'Sem solicitação de permissão ou registro de push.',
          ),
          const SizedBox(height: 12),
          _note(
            'Permissão push não verificada. Configure apenas sua proposta.',
            icon: Icons.smartphone,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Horário silencioso'),
            subtitle: const Text(
              'Evite avisos opcionais no período de descanso',
            ),
            value: quietEnabled,
            onChanged: locked
                ? null
                : (v) => setState(() {
                    quietEnabled = v;
                    dirtyPrefs = true;
                  }),
          ),
          if (quietEnabled)
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: locked ? null : () => _chooseTime(true),
                    child: Text('Início ${_timeLabel(quietStart)}'),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: OutlinedButton(
                    onPressed: locked ? null : () => _chooseTime(false),
                    child: Text('Fim ${_timeLabel(quietEnd)}'),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 10),
          _action(
            saving
                ? 'Confirmando…'
                : pendingOperation != null
                ? 'Repetir confirmação'
                : 'Salvar proposta de preferências',
            dirtyPrefs && !saving ? _savePrefs : null,
            icon: Icons.lock_outline,
            key: const Key('identity-save-prefs'),
          ),
          if (status.isNotEmpty) _note(status),
        ]),
        _card([
          _heading(
            'Resumo da proposta',
            '${events.where((e) => yes(e['push'])).length} tipos de push previstos · ${events.where((e) => yes(e['in_app'])).length} no aplicativo',
          ),
          const SizedBox(height: 8),
          _note(
            'Eventos obrigatórios permanecem ativos. Nenhum push, som, dispositivo ou configuração real será ativado.',
          ),
        ]),
      ],
      mobileSecondaryAfter: 2,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _bg,
      child: loading
          ? ListView(
              padding: const EdgeInsets.all(14),
              children: [
                for (final h in [120.0, 135.0, 190.0, 90.0])
                  Container(
                    height: h,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
              ],
            )
          : error.isNotEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.cloud_off_outlined,
                      size: 52,
                      color: _green,
                    ),
                    const SizedBox(height: 14),
                    Text(error, textAlign: TextAlign.center),
                    const SizedBox(height: 14),
                    _action('Atualizar', _load, icon: Icons.refresh),
                  ],
                ),
              ),
            )
          : switch (_route) {
              'perfil' => _profile(),
              'conexoes' => _connections(),
              'mensagens' => _inbox(),
              _ => preferences ? _preferences() : _notifications(),
            },
    );
  }
}
