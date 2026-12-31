part of 'page.dart';

class _NavItem extends StatelessWidget {
  const _NavItem(
    this.label,
    this.icon, {
    required this.onPressed,
    this.active = false,
  });
  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool active;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onPressed,
    borderRadius: BorderRadius.circular(10),
    child: SizedBox(
      width: 96,
      height: 62,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 22, color: active ? emerald : muted),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              height: 1.15,
              color: active ? emerald : muted,
              fontWeight: active ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ],
      ),
    ),
  );
}

class _Metric extends StatelessWidget {
  const _Metric(
    this.label,
    this.value,
    this.icon, {
    this.active = false,
    this.onTap,
  });
  final String label;
  final int? value;
  final IconData icon;
  final bool active;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext c) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(14),
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: active ? const Color(0xffe8f1eb) : const Color(0xfffafafa),
        border: Border.all(color: active ? emerald : line),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: muted),
                ),
              ),
              Icon(icon, size: 16, color: emerald),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            value == null ? '—' : '$value',
            style: const TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.w700,
              letterSpacing: -.8,
              height: 1.1,
            ),
          ),
        ],
      ),
    ),
  );
}

class _Avatar extends StatelessWidget {
  const _Avatar(this.name, {this.size = 40});
  final String name;
  final double size;
  @override
  Widget build(BuildContext c) {
    final words = name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty);
    final text = words
        .take(2)
        .map((s) => s.characters.first.toUpperCase())
        .join();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xffeaf1ed),
        borderRadius: BorderRadius.circular(size * .32),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: emerald,
          fontWeight: FontWeight.w700,
          fontSize: size * .34,
        ),
      ),
    );
  }
}

class _Status extends StatelessWidget {
  const _Status(this.lead);
  final Lead lead;
  @override
  Widget build(BuildContext c) {
    final tone = switch (lead.status) {
      'converted' || 'replied' => const Color(0xff116a48),
      'negotiating' || 'contacted' => const Color(0xff93611c),
      'lost' => const Color(0xffa63e3e),
      'new' => const Color(0xff305b8a),
      _ => muted,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        lead.statusLabel,
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
        style: TextStyle(
          fontSize: 11,
          color: tone,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _LeadRow extends StatelessWidget {
  const _LeadRow({
    required this.lead,
    required this.wide,
    required this.selected,
    required this.active,
    required this.onSelect,
    required this.onOpen,
    this.showSelection = true,
  });
  final Lead lead;
  final bool wide, selected, active, showSelection;
  final ValueChanged<bool?>? onSelect;
  final VoidCallback? onOpen;
  @override
  Widget build(BuildContext c) => Container(
    decoration: BoxDecoration(
      color: active ? const Color(0xfff0f6f2) : Colors.white,
      border: const Border(bottom: BorderSide(color: line)),
    ),
    child: Row(
      children: [
        if (showSelection)
          Checkbox(
            value: selected,
            onChanged: onSelect,
            semanticLabel: 'Selecionar ${lead.name}',
          ),
        Expanded(
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  _Avatar(lead.name, size: 36),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          lead.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                        if (lead.category.isNotEmpty ||
                            lead.location.isNotEmpty)
                          Text(
                            [
                              lead.category,
                              lead.location,
                            ].where((s) => s.isNotEmpty).join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: muted, fontSize: 11),
                          ),
                        if (!wide)
                          Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _Status(lead),
                                if (lead.whatsApp == true)
                                  const Icon(
                                    Icons.verified_outlined,
                                    color: emerald,
                                    size: 14,
                                  ),
                                if (lead.rating > 0)
                                  Text(
                                    '★ ${lead.rating.toStringAsFixed(1)}',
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
                  if (wide) ...[
                    SizedBox(
                      width: 155,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            lead.phone.isEmpty ? '—' : lead.phone,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                          Text(
                            lead.email,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11, color: muted),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: 130,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: _Status(lead),
                      ),
                    ),
                    SizedBox(
                      width: 70,
                      child: Icon(
                        lead.whatsApp == true
                            ? Icons.verified_outlined
                            : lead.whatsApp == false
                            ? Icons.do_not_disturb_on_outlined
                            : Icons.more_horiz,
                        color: lead.whatsApp == true ? emerald : muted,
                        size: 20,
                      ),
                    ),
                  ],
                  const Icon(Icons.chevron_right, size: 18, color: muted),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _Skeleton extends StatelessWidget {
  const _Skeleton();
  @override
  Widget build(BuildContext c) => Padding(
    padding: const EdgeInsets.all(18),
    child: Column(
      children: [
        for (int i = 0; i < 4; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: canvas,
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(height: 12, width: 180, color: canvas),
                      const SizedBox(height: 9),
                      Container(height: 10, width: 110, color: canvas),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

class _Banner extends StatelessWidget {
  const _Banner(this.text, {this.error = false, this.action});
  final String text;
  final bool error;
  final Widget? action;
  @override
  Widget build(BuildContext c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: error ? const Color(0xfffff0ed) : const Color(0xffeaf3ed),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      children: [
        Icon(
          error ? Icons.info_outline : Icons.check_circle_outline,
          size: 18,
          color: error ? Colors.red.shade700 : emerald,
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 12))),
        if (action != null) action!,
      ],
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.children);
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext c) => Container(
    decoration: BoxDecoration(
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(13, 12, 13, 5),
          child: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
        ),
        ...children,
        const SizedBox(height: 5),
      ],
    ),
  );
}

class _Field extends StatelessWidget {
  const _Field(this.label, this.value, this.icon, {this.copy = false});
  final String label, value;
  final IconData icon;
  final bool copy;
  @override
  Widget build(BuildContext c) => value.isEmpty
      ? const SizedBox.shrink()
      : ListTile(
          dense: true,
          leading: Icon(icon, size: 19, color: muted),
          title: Text(
            label,
            style: const TextStyle(fontSize: 11, color: muted),
          ),
          subtitle: Text(
            value,
            style: const TextStyle(fontSize: 13, color: ink),
          ),
          trailing: copy
              ? IconButton(
                  tooltip: 'Copiar $label',
                  icon: const Icon(Icons.copy, size: 16),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: value));
                    ScaffoldMessenger.of(
                      c,
                    ).showSnackBar(const SnackBar(content: Text('Copiado')));
                  },
                )
              : null,
        );
}
