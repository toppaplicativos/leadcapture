import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import 'api.dart';
import 'controller.dart';
import 'picker.dart';

part 'widgets.dart';

Future<bool> showSmartImport(
  BuildContext context, {
  required Session session,
  required BrandChoice brand,
  required WorkspaceBackend workspace,
  SmartImportBackend? backend,
  ImportFilePicker? picker,
}) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => SmartImportDialog(
        session: session,
        brand: brand,
        workspace: workspace,
        backend: backend,
        picker: picker,
      ),
    ) ??
    false;

class SmartImportDialog extends StatefulWidget {
  const SmartImportDialog({
    super.key,
    required this.session,
    required this.brand,
    required this.workspace,
    this.backend,
    this.picker,
  });
  final Session session;
  final BrandChoice brand;
  final WorkspaceBackend workspace;
  final SmartImportBackend? backend;
  final ImportFilePicker? picker;
  @override
  State<SmartImportDialog> createState() => _SmartImportDialogState();
}

class _SmartImportDialogState extends State<SmartImportDialog> {
  late final SmartImportController state;
  late final SmartImportBackend backend;
  final text = TextEditingController();
  @override
  void initState() {
    super.initState();
    backend = widget.backend ?? HttpSmartImportBackend();
    state = SmartImportController(
      session: widget.session,
      brand: widget.brand,
      workspace: widget.workspace,
      backend: backend,
      picker: widget.picker ?? PlatformImportFilePicker(),
    );
    state.recoverPhoto();
  }

  @override
  void dispose() {
    state.dispose();
    text.dispose();
    if (widget.backend == null && backend is HttpSmartImportBackend) {
      (backend as HttpSmartImportBackend).close();
    }
    super.dispose();
  }

  Future<void> _close() async {
    if (state.busy) return;
    if (state.stage == ImportStage.review && state.leads.isNotEmpty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          constraints: const BoxConstraints(maxWidth: 480),
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          title: const Text('Descartar a revisão?'),
          content: const Text(
            'Os contatos revisados ainda não foram importados.',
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
      if (discard != true || !mounted) return;
    }
    if (mounted) Navigator.pop(context, state.needsRefresh);
  }

  Future<void> _edit(ImportLead lead) async {
    final patch = await showDialog<_ImportEdit>(
      context: context,
      barrierDismissible: false,
      builder: (c) => _LeadEditDialog(lead: lead),
    );
    if (patch != null && mounted) {
      state.edit(lead.index, patch.fields, patch.tags, patch.temperature);
    }
  }

  Future<void> _confirm() async {
    if (!state.canConfirm) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        constraints: const BoxConstraints(maxWidth: 480),
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Text('Importar ${state.expected} contatos?'),
        content: Text(
          'Destino: ${widget.brand.name}. Os contatos serão adicionados ao CRM. ${state.skipDuplicates ? 'Duplicados serão reavaliados antes de salvar.' : 'Você escolheu incluir duplicados.'} Nenhuma mensagem será enviada.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Revisar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Confirmar importação'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await state.confirm();
  }

  int get step => switch (state.stage) {
    ImportStage.input || ImportStage.processing => 0,
    ImportStage.review || ImportStage.confirming => 1,
    _ => 2,
  };
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (c, _) {
      final size = MediaQuery.sizeOf(c), mobile = size.width < 600;
      final content = PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !state.busy) _close();
        },
        child: SafeArea(
          child: Material(
            color: Colors.white,
            child: Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    mobile ? 16 : 25,
                    16,
                    mobile ? 10 : 18,
                    11,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 43,
                        height: 43,
                        decoration: BoxDecoration(
                          color: const Color(0xffe7f0e9),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Icon(
                          Icons.auto_awesome_outlined,
                          color: emerald,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Importação inteligente',
                              style: TextStyle(
                                fontSize: mobile ? 19 : 23,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -.5,
                              ),
                            ),
                            Text(
                              widget.brand.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: muted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Fechar importação',
                        onPressed: state.busy ? null : _close,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                _Steps(step: step),
                const Divider(color: line, height: 1),
                Expanded(
                  child: switch (state.stage) {
                    ImportStage.input => _input(),
                    ImportStage.processing => _processing(),
                    ImportStage.review => _review(),
                    ImportStage.confirming => _centerStatus(
                      Icons.cloud_upload_outlined,
                      'Salvando contatos',
                      'Aguarde a confirmação do servidor. Não feche esta tela.',
                      progress: true,
                    ),
                    ImportStage.done => _done(),
                    ImportStage.uncertain => _centerStatus(
                      Icons.info_outline,
                      'Confira o CRM',
                      'O servidor não confirmou a gravação completa. Não repita a importação sem verificar quais contatos foram salvos.',
                    ),
                  },
                ),
                const Divider(color: line, height: 1),
                _footer(mobile),
              ],
            ),
          ),
        ),
      );
      if (mobile) {
        return Dialog.fullscreen(backgroundColor: Colors.white, child: content);
      }
      return Dialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(22),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: SizedBox(
          width: 1050,
          height: (size.height - 64).clamp(440, 780),
          child: content,
        ),
      );
    },
  );

  Widget _input() => LayoutBuilder(
    builder: (c, b) {
      final wide = b.maxWidth >= 880;
      final options = _SourceOptions(
        source: state.source,
        onSelect: state.selectSource,
        cameraAvailable: state.picker.cameraAvailable,
      );
      final form = _sourceForm(wide);
      if (wide) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 255,
              color: const Color(0xfff8faf8),
              padding: const EdgeInsets.all(20),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Escolha a origem',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    options,
                    const SizedBox(height: 18),
                    const _QuietNote(
                      'Os dados passam pela análise antes de serem adicionados ao CRM.',
                    ),
                  ],
                ),
              ),
            ),
            const VerticalDivider(width: 1, color: line),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(28),
                child: form,
              ),
            ),
          ],
        );
      }
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 25),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Escolha a origem',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 13),
            options,
            const SizedBox(height: 20),
            form,
          ],
        ),
      );
    },
  );

  Widget _sourceForm(bool wide) {
    final source = state.source;
    final isText = source == ImportSource.text;
    final title = switch (source) {
      ImportSource.text => 'Cole os contatos',
      ImportSource.sheet => 'Selecione uma planilha',
      ImportSource.documents => 'Adicione documentos',
      ImportSource.camera => 'Fotografe uma lista ou cartão',
    };
    final detail = switch (source) {
      ImportSource.text =>
        'Nome, telefone, e-mail, empresa e interesse, mesmo sem formato de tabela.',
      ImportSource.sheet => 'CSV, XLS, XLSX ou XLSM. Máximo de 10 MB.',
      ImportSource.documents =>
        'Imagens e PDFs. Até 20 arquivos, com 10 MB por arquivo.',
      ImportSource.camera =>
        'Use a câmera em um dispositivo compatível. Você revisará a foto antes de analisar.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          textAlign: wide ? TextAlign.start : TextAlign.center,
          style: TextStyle(
            fontSize: wide ? 26 : 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -.6,
          ),
        ),
        const SizedBox(height: 7),
        Text(
          detail,
          textAlign: wide ? TextAlign.start : TextAlign.center,
          style: const TextStyle(color: muted, fontSize: 13),
        ),
        const SizedBox(height: 16),
        if (isText)
          TextField(
            key: const Key('import-text'),
            controller: text,
            onChanged: state.setText,
            enabled: !state.blocked,
            maxLength: maxImportText,
            minLines: wide ? 9 : 5,
            maxLines: wide ? 11 : 7,
            decoration: const InputDecoration(
              hintText:
                  'Cole uma lista, mensagem ou texto com os contatos aqui…',
              alignLabelWithHint: true,
            ),
          )
        else ...[
          InkWell(
            key: const Key('import-file-select'),
            onTap:
                state.choosing ||
                    state.blocked ||
                    source == ImportSource.camera &&
                        !state.picker.cameraAvailable
                ? null
                : state.choose,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: 20,
                vertical: wide ? 36 : 22,
              ),
              decoration: BoxDecoration(
                border: Border.all(color: line, width: 1.5),
                borderRadius: BorderRadius.circular(16),
                color: const Color(0xfff8faf8),
              ),
              child: Column(
                children: [
                  Icon(
                    source == ImportSource.camera
                        ? Icons.camera_alt_outlined
                        : Icons.cloud_upload_outlined,
                    color: emerald,
                    size: 34,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    state.choosing
                        ? 'Selecionando…'
                        : source == ImportSource.camera
                        ? 'Abrir câmera'
                        : 'Selecionar arquivos',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    source == ImportSource.camera &&
                            !state.picker.cameraAvailable
                        ? 'Use a opção Imagem ou PDF no computador.'
                        : 'Nenhum arquivo será enviado automaticamente.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          for (final f in state.files.indexed)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                border: Border.all(color: line),
                borderRadius: BorderRadius.circular(12),
              ),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.description_outlined, color: emerald),
                title: Text(
                  f.$2.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(f.$2.displaySize),
                trailing: IconButton(
                  tooltip: 'Retirar ${f.$2.name}',
                  onPressed: () => state.removeFile(f.$1),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ),
            ),
        ],
        if (state.error != null) ...[
          const SizedBox(height: 8),
          _ImportBanner(state.error!, kind: _BannerKind.warning),
        ],
        const SizedBox(height: 12),
        const _QuietNote(
          'A análise utiliza o serviço de IA da sua organização. Importe somente contatos que você tem autorização para tratar.',
        ),
      ],
    );
  }

  Widget _processing() {
    final fileMode = state.source != ImportSource.text;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(26),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: const Color(0xffe8f1eb),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(
                    color: emerald,
                    strokeWidth: 3,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                fileMode ? 'Analisando arquivos' : 'Identificando contatos',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                state.currentFile ??
                    'A IA está estruturando os dados e verificando duplicados.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: muted, fontSize: 14),
              ),
              if (fileMode) ...[
                const SizedBox(height: 20),
                LinearProgressIndicator(
                  value: state.files.isEmpty
                      ? null
                      : state.processed / state.files.length,
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(12),
                  color: emerald,
                  backgroundColor: line,
                ),
                const SizedBox(height: 8),
                Text(
                  '${state.processed} de ${state.files.length} arquivos · ${state.leads.length} contatos encontrados',
                  textAlign: TextAlign.center,
                ),
                if (state.fileErrors.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _ImportBanner(
                    '${state.fileErrors.length} arquivo(s) com erro.',
                    kind: _BannerKind.warning,
                  ),
                ],
                if (state.cancelRequested) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Interrompendo após o arquivo atual.',
                    style: TextStyle(color: muted),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _review() => LayoutBuilder(
    builder: (c, b) {
      final wide = b.maxWidth >= 880;
      final stats = _ImportMetrics(
        total: state.leads.length,
        newLeads: state.newLeads,
        duplicates: state.duplicates,
        withoutPhone: state.withoutPhone,
        withInterest: state.withInterest,
      );
      final controls = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Revise antes de importar',
            style: TextStyle(
              fontSize: wide ? 25 : 21,
              fontWeight: FontWeight.w700,
              letterSpacing: -.5,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Edite os dados, retire contatos e confira os duplicados.',
            style: TextStyle(color: muted, fontSize: 13),
          ),
          const SizedBox(height: 15),
          stats,
          const SizedBox(height: 15),
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: line),
              borderRadius: BorderRadius.circular(13),
            ),
            child: SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              value: state.skipDuplicates,
              onChanged: state.setSkip,
              activeThumbColor: emerald,
              title: const Text(
                'Ignorar duplicados',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                state.skipDuplicates
                    ? 'Padrão recomendado'
                    : 'Atenção: duplicados serão incluídos',
                style: const TextStyle(fontSize: 11, color: muted),
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (final text in state.warnings.where(
            (v) =>
                v.startsWith('Limite de 500') ||
                v.startsWith('Lote interrompido'),
          )) ...[
            _ImportBanner(text, kind: _BannerKind.warning),
            const SizedBox(height: 8),
          ],
          if (state.warnings.isNotEmpty || state.fileErrors.isNotEmpty) ...[
            _Warnings(items: [...state.warnings, ...state.fileErrors]),
            const SizedBox(height: 8),
          ],
          if (state.error != null)
            _ImportBanner(state.error!, kind: _BannerKind.error),
          if (wide) ...[
            const SizedBox(height: 12),
            const _QuietNote(
              'Duplicados serão verificados novamente após suas edições. A quantidade prevista pode mudar na confirmação.',
            ),
          ],
        ],
      );
      Widget listItem(int i) => _ReviewRow(
        lead: state.leads[i],
        skipDuplicates: state.skipDuplicates,
        onEdit: () => _edit(state.leads[i]),
        onRemove: () => state.remove(state.leads[i].index),
        onInclude: (v) => state.toggleDuplicate(state.leads[i].index, v),
      );
      Widget empty() => const Padding(
        padding: EdgeInsets.all(25),
        child: Center(
          child: Text(
            'Nenhum contato encontrado. Volte e tente outra fonte.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted),
          ),
        ),
      );
      if (wide) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 300,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: controls,
              ),
            ),
            const VerticalDivider(width: 1, color: line),
            Expanded(
              child: state.leads.isEmpty
                  ? empty()
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(23, 20, 23, 20),
                      itemCount: state.leads.length,
                      itemBuilder: (c, i) => listItem(i),
                    ),
            ),
          ],
        );
      }
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 6),
            sliver: SliverToBoxAdapter(child: controls),
          ),
          if (state.leads.isEmpty)
            SliverToBoxAdapter(child: empty())
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
              sliver: SliverList.builder(
                itemCount: state.leads.length,
                itemBuilder: (c, i) => listItem(i),
              ),
            ),
        ],
      );
    },
  );

  Widget _done() {
    final r = state.receipt!;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(26),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: const Color(0xffe8f1eb),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(
                  r.imported > 0
                      ? Icons.check_circle_outline
                      : Icons.info_outline,
                  size: 38,
                  color: emerald,
                ),
              ),
              const SizedBox(height: 17),
              Text(
                '${r.imported} ${r.imported == 1 ? 'contato importado' : 'contatos importados'}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Resultado confirmado pelo servidor',
                style: TextStyle(color: muted),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _MetricCard('Importados', r.imported, emerald),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: _MetricCard('Pulados', r.skipped, muted)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _MetricCard(
                      'Com erro',
                      r.errors.length,
                      Colors.red.shade700,
                    ),
                  ),
                ],
              ),
              if (r.errors.isNotEmpty) ...[
                const SizedBox(height: 18),
                _Warnings(
                  items: r.errors
                      .map(
                        (e) =>
                            '${str(e['name'], 'Contato')}: ${str(e['error'], 'Não foi possível salvar.')}',
                      )
                      .toList(),
                  title: 'Contatos não importados',
                ),
              ],
              const SizedBox(height: 12),
              const _QuietNote(
                'Apenas os registros confirmados foram adicionados. Nenhuma mensagem foi enviada.',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _centerStatus(
    IconData icon,
    String title,
    String detail, {
    bool progress = false,
  }) => Center(
    child: Padding(
      padding: const EdgeInsets.all(25),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (progress)
            const CircularProgressIndicator(color: emerald)
          else
            Icon(icon, size: 44, color: Colors.orange.shade800),
          const SizedBox(height: 18),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            detail,
            textAlign: TextAlign.center,
            style: const TextStyle(color: muted),
          ),
        ],
      ),
    ),
  );

  Widget _footer(bool mobile) {
    final stage = state.stage;
    final done = stage == ImportStage.done || stage == ImportStage.uncertain;
    if (done) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _close,
            child: const Text('Voltar ao CRM'),
          ),
        ),
      );
    }
    if (stage == ImportStage.processing || stage == ImportStage.confirming) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (stage == ImportStage.processing &&
                state.source != ImportSource.text)
              OutlinedButton(
                onPressed: state.cancelRequested ? null : state.requestCancel,
                child: Text(
                  state.cancelRequested ? 'Interrompendo…' : 'Interromper lote',
                ),
              )
            else
              const Text(
                'Aguarde a resposta do serviço.',
                style: TextStyle(color: muted),
              ),
          ],
        ),
      );
    }
    final back = OutlinedButton(
      onPressed: state.busy
          ? null
          : stage == ImportStage.review
          ? state.backToInput
          : _close,
      child: Text(stage == ImportStage.review ? 'Voltar' : 'Cancelar'),
    );
    final primary = FilledButton.icon(
      key: stage == ImportStage.review
          ? const Key('import-confirm')
          : const Key('import-analyze'),
      onPressed: stage == ImportStage.review
          ? (state.canConfirm ? _confirm : null)
          : (state.canAnalyze ? state.analyze : null),
      icon: Icon(
        stage == ImportStage.review
            ? Icons.check_rounded
            : Icons.auto_awesome_outlined,
        size: 18,
      ),
      label: Text(
        stage == ImportStage.review
            ? 'Importar ${state.expected}'
            : 'Analisar contatos',
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(mobile ? 16 : 24, 13, mobile ? 16 : 24, 16),
      child: Row(
        children: [
          if (!mobile) const Spacer(),
          if (mobile)
            Expanded(child: back)
          else
            SizedBox(width: 150, child: back),
          const SizedBox(width: 10),
          if (mobile)
            Expanded(flex: 2, child: primary)
          else
            SizedBox(width: 240, child: primary),
        ],
      ),
    );
  }
}
