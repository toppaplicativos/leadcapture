import 'package:flutter/material.dart';
import '../design.dart';
import 'api.dart';

const _forest = Color(0xff153d30),
    _paper = Color(0xfff4f7f4),
    _mint = Color(0xffe5f4ea),
    _border = Color(0xffdfe7df);
String _stat(int? n) {
  if (n == null) return '—';
  if (n >= 1000000)
    return '${(n / 1000000).toStringAsFixed(1).replaceAll('.', ',')} mi';
  if (n >= 1000)
    return '${(n / 1000).toStringAsFixed(1).replaceAll('.', ',')} mil';
  return '$n';
}

String _date(DateTime? d) => d == null
    ? 'Sem data'
    : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
String _status(String s) => switch (s) {
  'draft' => 'Rascunho',
  'scheduled' => 'Agendado',
  'published' => 'Publicado',
  'failed' => 'Revisar',
  'planned' => 'Planejado local',
  _ => 'Em revisão',
};
String _media(String s) => switch (s.toUpperCase()) {
  'REELS' || 'VIDEO' => 'Reel',
  'CAROUSEL_ALBUM' || 'CAROUSEL' => 'Carrossel',
  'STORIES' || 'STORY' => 'Story',
  _ => 'Imagem',
};

class InstagramStudio extends StatefulWidget {
  const InstagramStudio({
    super.key,
    required this.data,
    required this.brandName,
    required this.refresh,
    required this.onLocalWork,
    this.openOriginal,
    this.qa = false,
  });
  final StudioSnapshot data;
  final String brandName;
  final VoidCallback refresh;
  final ValueChanged<bool> onLocalWork;
  final VoidCallback? openOriginal;
  final bool qa;
  @override
  State<InstagramStudio> createState() => _InstagramStudioState();
}

class _InstagramStudioState extends State<InstagramStudio> {
  int tab = 0;
  String type = 'IMAGE', filter = 'all';
  String? editing;
  final caption = TextEditingController();
  final List<StudioPost> local = [];
  DateTime? scheduled;
  late DateTime week;
  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    week = widget.qa
        ? DateTime(2027, 1, 4)
        : DateTime(
            now.year,
            now.month,
            now.day,
          ).subtract(Duration(days: now.weekday - 1));
  }

  DateTime? day;
  int seq = 0;
  List<StudioPost> get posts => [...local, ...widget.data.posts];
  @override
  void dispose() {
    caption.dispose();
    super.dispose();
  }

  void select(int n) {
    setState(() => tab = n);
  }

  void compose([StudioPost? post, DateTime? date]) {
    setState(() {
      editing = post?.local == true ? post!.id : null;
      type = post?.type ?? 'IMAGE';
      caption.text = post?.caption ?? '';
      scheduled = date != null
          ? DateTime(date.year, date.month, date.day, 18)
          : post?.date;
      tab = 1;
    });
    widget.onLocalWork(local.isNotEmpty || caption.text.trim().isNotEmpty);
  }

  void save(bool plan) {
    if (caption.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Escreva uma legenda primeiro.')),
      );
      return;
    }
    if (plan &&
        (scheduled == null ||
            scheduled!.isBefore(DateTime.now()) ||
            scheduled!.isAfter(DateTime.now().add(const Duration(days: 75))))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Escolha uma data futura de planejamento (até 75 dias).',
          ),
        ),
      );
      return;
    }
    setState(() {
      final id = editing ?? 'local-${++seq}';
      local.removeWhere((p) => p.id == id);
      local.insert(
        0,
        StudioPost(
          id: id,
          caption: caption.text.trim(),
          type: type,
          status: plan ? 'planned' : 'draft',
          date: plan ? scheduled : null,
          local: true,
        ),
      );
      editing = id;
      tab = 2;
      filter = 'all';
    });
    widget.onLocalWork(true);
  }

  Future<void> chooseDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate:
          scheduled != null &&
              scheduled!.isAfter(now) &&
              scheduled!.isBefore(now.add(const Duration(days: 75)))
          ? scheduled!
          : now.add(const Duration(days: 1)),
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 75)),
    );
    if (picked == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 18, minute: 0),
    );
    if (time != null && mounted)
      setState(
        () => scheduled = DateTime(
          picked.year,
          picked.month,
          picked.day,
          time.hour,
          time.minute,
        ),
      );
  }

  Widget title(String heading, String sub, {Widget? action}) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              heading,
              style: const TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w700,
                letterSpacing: -.7,
              ),
            ),
            const SizedBox(height: 2),
            Text(sub, style: const TextStyle(color: muted, fontSize: 12)),
          ],
        ),
      ),
      if (action != null) action,
    ],
  );
  Widget panel(Widget child, {EdgeInsets padding = const EdgeInsets.all(16)}) =>
      Container(
        padding: padding,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _border),
        ),
        child: child,
      );
  Widget badge(String label, {Color color = emerald, Color bg = _mint}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w600,
            fontSize: 11,
          ),
        ),
      );
  Widget action(
    String label,
    IconData icon,
    VoidCallback onTap, {
    bool primary = false,
  }) => primary
      ? FilledButton.icon(
          onPressed: onTap,
          icon: Icon(icon, size: 17),
          label: Text(label),
          style: FilledButton.styleFrom(
            backgroundColor: _forest,
            minimumSize: const Size(0, 42),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            textStyle: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        )
      : OutlinedButton.icon(
          onPressed: onTap,
          icon: Icon(icon, size: 17),
          label: Text(label),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 42),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            textStyle: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
  Widget tabs() => LayoutBuilder(
    builder: (context, b) {
      if (b.maxWidth >= 600) return wideTabs();
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(
          children: [
            for (final item in [
              (0, Icons.space_dashboard_outlined, 'Visão'),
              (1, Icons.add_box_outlined, 'Criar'),
              (2, Icons.view_agenda_outlined, 'Publicações'),
              (3, Icons.calendar_month_outlined, 'Calendário'),
            ])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: InkWell(
                    key: ValueKey('ig-tab-${item.$1}'),
                    borderRadius: BorderRadius.circular(11),
                    onTap: () => select(item.$1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 2,
                      ),
                      decoration: BoxDecoration(
                        color: tab == item.$1 ? _forest : Colors.white,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            item.$2,
                            size: 19,
                            color: tab == item.$1 ? Colors.white : muted,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            item.$3,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: tab == item.$1 ? Colors.white : muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
  Widget wideTabs() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    child: Row(
      children: [
        for (final item in [
          (0, Icons.space_dashboard_outlined, 'Visão geral'),
          (1, Icons.add_box_outlined, 'Criar'),
          (2, Icons.view_agenda_outlined, 'Publicações'),
          (3, Icons.calendar_month_outlined, 'Calendário'),
        ])
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              key: ValueKey('ig-tab-${item.$1}'),
              avatar: Icon(
                item.$2,
                size: 17,
                color: tab == item.$1 ? Colors.white : muted,
              ),
              label: Text(item.$3),
              selected: tab == item.$1,
              selectedColor: _forest,
              backgroundColor: Colors.white,
              labelStyle: TextStyle(
                fontWeight: FontWeight.w600,
                color: tab == item.$1 ? Colors.white : ink,
                fontSize: 12,
              ),
              showCheckmark: false,
              side: BorderSide(color: tab == item.$1 ? _forest : _border),
              onSelected: (_) => select(item.$1),
            ),
          ),
      ],
    ),
  );
  Widget thumb(StudioPost p, {double size = 54}) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(10),
      color: p.type == 'REELS'
          ? const Color(0xffdceae2)
          : const Color(0xffe9eee8),
    ),
    clipBehavior: Clip.antiAlias,
    child: widget.qa
        ? Image.asset(
            p.type == 'REELS'
                ? 'assets/hero-city.jpg'
                : p.type == 'CAROUSEL'
                ? 'assets/affiliate-network.jpg'
                : 'assets/commerce-desk.jpg',
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) =>
                Icon(Icons.image_outlined, color: emerald),
          )
        : Icon(Icons.image_outlined, color: emerald),
  );
  Widget postRow(StudioPost p) => InkWell(
    onTap: () => compose(p),
    borderRadius: BorderRadius.circular(10),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          thumb(p),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.caption.isEmpty ? 'Sem legenda' : p.caption,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${_media(p.type)}  ·  ${_date(p.date)}',
                  style: const TextStyle(fontSize: 11, color: muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 5),
          badge(
            _status(p.status),
            color: p.status == 'failed' ? const Color(0xff9a3412) : emerald,
            bg: p.status == 'failed' ? const Color(0xffffedd5) : _mint,
          ),
          const SizedBox(width: 3),
          const Icon(Icons.chevron_right, size: 16, color: muted),
        ],
      ),
    ),
  );
  Widget metric(String label, String value, IconData icon, String note) =>
      panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: emerald),
                const Spacer(),
                const Icon(
                  Icons.show_chart,
                  size: 17,
                  color: Color(0xffaec3b3),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              value,
              style: const TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.w700,
                letterSpacing: -1,
              ),
            ),
            Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
            ),
            const SizedBox(height: 5),
            Text(note, style: const TextStyle(color: muted, fontSize: 10)),
          ],
        ),
        padding: const EdgeInsets.all(13),
      );
  Widget overview(double width) {
    final data = widget.data;
    final sched = posts
        .where((p) => p.status == 'scheduled' || p.status == 'planned')
        .toList();
    final recent = posts.take(width < 650 ? 2 : 4).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: EdgeInsets.all(width < 600 ? 17 : 24),
          decoration: BoxDecoration(
            color: _forest,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.camera_alt_outlined,
                    color: Colors.white,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'INSTAGRAM STUDIO',
                    style: TextStyle(
                      color: Color(0xffc2e4cb),
                      fontWeight: FontWeight.w700,
                      fontSize: 11,
                      letterSpacing: 1.5,
                    ),
                  ),
                  const Spacer(),
                  badge(
                    data.connection == 'registered'
                        ? (widget.qa ? 'Perfil de teste' : 'Vínculo registrado')
                        : data.connection == 'review'
                        ? 'Revisar vínculo'
                        : 'Não conectado',
                    bg: const Color(0xff265541),
                    color: const Color(0xffc5efd2),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: const Color(0xffb4dec2),
                    child: Text(
                      (data.name.isEmpty ? widget.brandName : data.name)
                          .substring(0, 1)
                          .toUpperCase(),
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: _forest,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          data.name.isEmpty ? widget.brandName : data.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.3,
                          ),
                        ),
                        Text(
                          data.handle.isEmpty
                              ? 'Perfil ainda não confirmado'
                              : '@${data.handle}',
                          style: const TextStyle(
                            color: Color(0xffb7d5c0),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (width > 690)
                    FilledButton.icon(
                      onPressed: () => compose(),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xffbcdfc5),
                        foregroundColor: _forest,
                        minimumSize: const Size(110, 44),
                      ),
                      icon: const Icon(Icons.add),
                      label: const Text('Nova publicação'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                widget.qa
                    ? 'Planeje, crie e acompanhe o conteúdo da sua marca. Dados de demonstração.'
                    : 'Dados registrados no LeadCapture. Esta visualização não confirma conexão ativa na Meta.',
                style: const TextStyle(color: Color(0xffc9dccf), fontSize: 12),
              ),
              if (width <= 690) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () => compose(),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xffbcdfc5),
                    foregroundColor: _forest,
                    minimumSize: const Size(0, 40),
                  ),
                  icon: const Icon(Icons.add, size: 17),
                  label: const Text('Nova publicação'),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        title('Visão do perfil', 'Indicadores registrados · sem estimativas'),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (_, b) {
            final count = b.maxWidth >= 900 ? 4 : 2;
            final w = (b.maxWidth - (count - 1) * 10) / count;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final m in [
                  (
                    'Seguidores',
                    _stat(data.followers),
                    Icons.people_outline,
                    'Perfil',
                  ),
                  (
                    'Publicações',
                    _stat(data.media),
                    Icons.grid_view_outlined,
                    'Perfil',
                  ),
                  (
                    'Alcance',
                    _stat(data.reach),
                    Icons.insights_outlined,
                    'Último registro',
                  ),
                  (
                    'Impressões',
                    _stat(data.impressions),
                    Icons.visibility_outlined,
                    'Último registro',
                  ),
                ])
                  SizedBox(width: w, child: metric(m.$1, m.$2, m.$3, m.$4)),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (_, b) {
            final schedule = panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title(
                    'Próximas ações',
                    'Sua fila de planejamento',
                    action: IconButton(
                      onPressed: () => select(3),
                      icon: const Icon(Icons.calendar_month_outlined),
                    ),
                  ),
                  if (sched.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('Sem publicações agendadas.'),
                    )
                  else
                    ...sched.take(3).map(postRow),
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: () => select(3),
                    child: const Text('Abrir calendário'),
                  ),
                ],
              ),
            );
            final list = panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title(
                    'Conteúdos recentes',
                    'Rascunhos e publicações',
                    action: IconButton(
                      onPressed: () => select(2),
                      icon: const Icon(Icons.arrow_forward),
                    ),
                  ),
                  if (recent.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('Nenhum conteúdo registrado.'),
                    )
                  else
                    ...recent.map(postRow),
                ],
              ),
            );
            return b.maxWidth >= 810
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: schedule),
                      const SizedBox(width: 12),
                      Expanded(child: list),
                    ],
                  )
                : Column(
                    children: [schedule, const SizedBox(height: 12), list],
                  );
          },
        ),
        const SizedBox(height: 16),
        panel(
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Próximas ferramentas',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              SizedBox(height: 8),
              Text(
                'Performance detalhada · Mensagens · Automações · Assistente IA',
                style: TextStyle(color: muted, fontSize: 12),
              ),
              SizedBox(height: 4),
              Text(
                'Em evolução. Nenhuma função externa foi ativada.',
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget preview(double width) => panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title('Prévia do post', 'Visualização local · não publicada'),
        const SizedBox(height: 12),
        Row(
          children: [
            CircleAvatar(
              radius: 15,
              backgroundColor: _mint,
              child: const Icon(
                Icons.camera_alt_outlined,
                size: 14,
                color: emerald,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.data.handle.isEmpty
                    ? widget.brandName
                    : widget.data.handle,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const Icon(Icons.more_horiz),
          ],
        ),
        const SizedBox(height: 9),
        Container(
          height: width < 600 ? 126 : 220,
          width: double.infinity,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: _mint,
          ),
          child: widget.qa
              ? Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.asset('assets/commerce-desk.jpg', fit: BoxFit.cover),
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: Container(
                        margin: const EdgeInsets.all(10),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: _forest.withValues(alpha: .88),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          _media(type).toUpperCase(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              : Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.image_outlined,
                        color: emerald,
                        size: 34,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Mídia ainda não selecionada',
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 9),
        const Row(
          children: [
            Icon(Icons.favorite_border, size: 19),
            SizedBox(width: 12),
            Icon(Icons.chat_bubble_outline, size: 18),
            SizedBox(width: 12),
            Icon(Icons.send_outlined, size: 18),
            Spacer(),
            Icon(Icons.bookmark_border, size: 19),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          caption.text.trim().isEmpty
              ? 'Sua legenda aparece aqui.'
              : caption.text,
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12),
        ),
      ],
    ),
  );
  Widget composer(double width) {
    final controls = panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title(
            editing == null ? 'Criar publicação' : 'Editar rascunho',
            'Organize a ideia antes de publicar',
          ),
          const SizedBox(height: 12),
          const Text(
            'Formato do conteúdo',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final m in [
                ('IMAGE', Icons.image_outlined, 'Imagem'),
                ('CAROUSEL', Icons.collections_outlined, 'Carrossel'),
                ('REELS', Icons.movie_outlined, 'Reel'),
                ('STORY', Icons.auto_stories_outlined, 'Story'),
              ])
                ChoiceChip(
                  avatar: Icon(
                    m.$2,
                    size: 16,
                    color: type == m.$1 ? emerald : muted,
                  ),
                  label: Text(m.$3),
                  selected: type == m.$1,
                  selectedColor: _mint,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => type = m.$1),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const Text(
            'Legenda',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          TextField(
            key: const Key('ig-caption'),
            controller: caption,
            maxLength: 2200,
            maxLines: width < 650 ? 3 : 6,
            onChanged: (_) {
              setState(() {});
              widget.onLocalWork(
                local.isNotEmpty || caption.text.trim().isNotEmpty,
              );
            },
            decoration: const InputDecoration(
              hintText: 'Escreva a legenda da sua publicação…',
              counterStyle: TextStyle(fontSize: 10),
            ),
          ),
          const SizedBox(height: 8),
          InkWell(
            onTap: chooseDate,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _border),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.calendar_today_outlined,
                    size: 18,
                    color: emerald,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      scheduled == null
                          ? 'Escolher data de planejamento'
                          : _date(scheduled),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              action(
                'Guardar rascunho',
                Icons.save_outlined,
                () => save(false),
                primary: true,
              ),
              action(
                'Planejar',
                Icons.calendar_month_outlined,
                () => save(true),
              ),
            ],
          ),
          const SizedBox(height: 9),
          const Text(
            'Edição local nesta sessão. Upload, IA, agendamento e publicação real serão homologados separadamente.',
            style: TextStyle(fontSize: 11, color: muted),
          ),
        ],
      ),
    );
    return width >= 780
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: controls),
              const SizedBox(width: 14),
              Expanded(flex: 4, child: preview(width)),
            ],
          )
        : Column(
            children: [controls, const SizedBox(height: 12), preview(width)],
          );
  }

  Widget queue(double width) {
    final selected = posts
        .where((p) => filter == 'all' || p.status == filter)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Publicações',
          'Acompanhe rascunhos, fila e conteúdos',
          action: action('Criar', Icons.add, () => compose(), primary: true),
        ),
        const SizedBox(height: 12),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final f in [
                    ('all', 'Todas'),
                    ('draft', 'Rascunhos'),
                    ('scheduled', 'Agendadas'),
                    ('planned', 'Planejadas local'),
                    ('published', 'Publicadas'),
                    ('failed', 'Revisar'),
                  ])
                    FilterChip(
                      label: Text(f.$2),
                      selected: filter == f.$1,
                      showCheckmark: false,
                      selectedColor: _mint,
                      onSelected: (_) => setState(() => filter = f.$1),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              const Divider(height: 1),
              if (selected.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('Nada neste filtro.'),
                )
              else
                for (final p in selected) postRow(p),
            ],
          ),
        ),
        const SizedBox(height: 14),
        panel(
          const Row(
            children: [
              Icon(Icons.info_outline, color: emerald),
              SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Os rascunhos locais não são publicados nem enviados à Meta.',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget calendar(double width) {
    final days = List.generate(7, (i) => week.add(Duration(days: i)));
    final all = posts.where((p) => p.date != null).toList();
    bool same(DateTime a, DateTime b) =>
        a.year == b.year && a.month == b.month && a.day == b.day;
    final visible = day == null
        ? all.where((p) => days.any((d) => same(d, p.date!))).toList()
        : all.where((p) => same(day!, p.date!)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Calendário editorial',
          'Semana de planejamento da marca',
          action: action(
            'Criar',
            Icons.add,
            () => compose(null, day),
            primary: true,
          ),
        ),
        const SizedBox(height: 12),
        panel(
          Column(
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: 'Semana anterior',
                    onPressed: () => setState(() {
                      week = week.subtract(const Duration(days: 7));
                      day = null;
                    }),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: Text(
                      '${days.first.day}/${days.first.month} – ${days.last.day}/${days.last.month}/${days.last.year}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Próxima semana',
                    onPressed: () => setState(() {
                      week = week.add(const Duration(days: 7));
                      day = null;
                    }),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (var i = 0; i < days.length; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: InkWell(
                          onTap: () => setState(() => day = days[i]),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            height: width < 650 ? 66 : 95,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              color: day != null && same(day!, days[i])
                                  ? _forest
                                  : _paper,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  [
                                    'SEG',
                                    'TER',
                                    'QUA',
                                    'QUI',
                                    'SEX',
                                    'SÁB',
                                    'DOM',
                                  ][i],
                                  style: TextStyle(
                                    fontSize: 9,
                                    color: day != null && same(day!, days[i])
                                        ? Colors.white
                                        : muted,
                                  ),
                                ),
                                Text(
                                  '${days[i].day}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 19,
                                    color: day != null && same(day!, days[i])
                                        ? Colors.white
                                        : ink,
                                  ),
                                ),
                                if (all.any((p) => same(p.date!, days[i])))
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: const BoxDecoration(
                                      color: green,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(Icons.circle, color: green, size: 9),
                  const SizedBox(width: 5),
                  const Text(
                    'Conteúdo previsto',
                    style: TextStyle(fontSize: 11, color: muted),
                  ),
                  const Spacer(),
                  if (day != null)
                    TextButton(
                      onPressed: () => setState(() => day = null),
                      child: const Text('Ver semana'),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title(
                day == null
                    ? 'Fila da semana'
                    : 'Dia ${day!.day}/${day!.month}',
                'Selecione um item para revisar',
              ),
              if (visible.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text('Nenhum conteúdo nesta data.'),
                )
              else
                for (final p in visible) postRow(p),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Position follows the device viewport, not the width left by a desktop rail.
    // The parent page already provides SafeArea and resizes for the keyboard.
    final phone = MediaQuery.sizeOf(context).width < 600;
    final navigation = Container(
      key: const Key('ig-navigation'),
      color: Colors.white,
      width: double.infinity,
      child: tabs(),
    );
    return Column(
      children: [
        if (!phone) ...[
          navigation,
          const Divider(height: 1),
        ],
        Expanded(
          child: LayoutBuilder(
            builder: (_, b) => ListView(
              key: ValueKey('ig-body-$tab'),
              padding: EdgeInsets.fromLTRB(
                b.maxWidth < 600 ? 14 : 24,
                16,
                b.maxWidth < 600 ? 14 : 24,
                24,
              ),
              children: [
                switch (tab) {
                  1 => composer(b.maxWidth - 40),
                  2 => queue(b.maxWidth - 40),
                  3 => calendar(b.maxWidth - 40),
                  _ => overview(b.maxWidth - 40),
                },
                if (widget.openOriginal != null && !widget.qa)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: widget.openOriginal,
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: const Text("Abrir Studio web original"),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (phone) ...[
          const Divider(height: 1),
          navigation,
        ],
      ],
    );
  }
}
