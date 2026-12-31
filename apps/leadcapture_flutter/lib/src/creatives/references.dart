import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import 'api.dart';

class ChosenReference {
  const ChosenReference(this.option, this.image);
  final CreativeReferenceOption option;
  final CreativeReferenceImage image;
}

class CreativeReferencePicker extends StatefulWidget {
  const CreativeReferencePicker({
    super.key,
    required this.api,
    required this.session,
    required this.brand,
    required this.product,
    required this.excluded,
  });
  final CreativeBackend api;
  final Session session;
  final String brand;
  final CreativeProduct product;
  final Set<String> excluded;
  @override
  State<CreativeReferencePicker> createState() =>
      _CreativeReferencePickerState();
}

class _CreativeReferencePickerState extends State<CreativeReferencePicker> {
  late Future<CreativeReferenceCatalog> catalog;
  final thumbnails = <String, Future<CreativeReferenceImage>>{};
  String filter = 'all', search = '';
  @override
  void initState() {
    super.initState();
    catalog = widget.api.references(
      widget.session,
      widget.brand,
      widget.product,
    );
  }

  Future<CreativeReferenceImage> thumb(CreativeReferenceOption v) =>
      thumbnails.putIfAbsent(
        v.id,
        () => widget.api.reference(
          widget.session,
          widget.brand,
          widget.product,
          v.id,
        ),
      );
  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Referências visuais',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                ),
              ),
              IconButton(
                tooltip: 'Fechar referências',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Use a capa do produto ou imagens da galeria privada.',
              style: TextStyle(color: muted, fontSize: 12),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            onChanged: (v) => setState(() => search = v),
            decoration: const InputDecoration(
              hintText: 'Buscar referência',
              prefixIcon: Icon(Icons.search),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 7,
            children: [
              for (final f in {
                'all': 'Todas',
                'catalog': 'Catálogo',
                'private': 'Galeria',
              }.entries)
                ChoiceChip(
                  label: Text(f.value),
                  selected: filter == f.key,
                  onSelected: (_) => setState(() => filter = f.key),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: FutureBuilder<CreativeReferenceCatalog>(
              future: catalog,
              builder: (c, s) {
                if (s.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (s.hasError || !s.hasData) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Biblioteca indisponível.'),
                        TextButton(
                          onPressed: () => setState(() {
                            thumbnails.clear();
                            catalog = widget.api.references(
                              widget.session,
                              widget.brand,
                              widget.product,
                            );
                          }),
                          child: const Text('Tentar novamente'),
                        ),
                      ],
                    ),
                  );
                }
                final result = s.data!;
                final items = result.items
                    .where(
                      (v) =>
                          (filter == 'all' || filter == v.source) &&
                          v.name.toLowerCase().contains(search.toLowerCase()),
                    )
                    .toList();
                if (items.isEmpty) {
                  return Center(
                    child: Text(
                      filter == 'private' && !result.privateAvailable
                          ? 'Galeria privada ainda não disponível.'
                          : 'Nenhuma referência encontrada.',
                      style: const TextStyle(color: muted),
                    ),
                  );
                }
                return Column(
                  children: [
                    Expanded(
                      child: LayoutBuilder(
                        builder: (c, b) => GridView.builder(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: b.maxWidth >= 550 ? 3 : 2,
                                crossAxisSpacing: 10,
                                mainAxisSpacing: 10,
                                childAspectRatio: b.maxWidth >= 550
                                    ? 1.12
                                    : .82,
                              ),
                          itemCount: items.length,
                          itemBuilder: (c, i) {
                            final v = items[i],
                                selected = widget.excluded.contains(v.id);
                            return FutureBuilder<CreativeReferenceImage>(
                              future: thumb(v),
                              builder: (c, pic) {
                                final img = pic.data,
                                    ready = img != null && !pic.hasError;
                                return Material(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(15),
                                  child: InkWell(
                                    key: ValueKey('choose-ref-${v.id}'),
                                    borderRadius: BorderRadius.circular(15),
                                    onTap: ready && !selected
                                        ? () => Navigator.pop(
                                            context,
                                            ChosenReference(v, img),
                                          )
                                        : null,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(15),
                                        border: Border.all(
                                          color: ready
                                              ? line
                                              : const Color(0xffeadbd6),
                                        ),
                                      ),
                                      padding: const EdgeInsets.all(9),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(
                                            child: Center(
                                              child: ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                                child: ready
                                                    ? Image.memory(
                                                        img.bytes,
                                                        width: double.infinity,
                                                        height: double.infinity,
                                                        fit: BoxFit.cover,
                                                        gaplessPlayback: false,
                                                      )
                                                    : pic.connectionState ==
                                                          ConnectionState.done
                                                    ? const Icon(
                                                        Icons
                                                            .image_not_supported_outlined,
                                                        color: muted,
                                                        size: 32,
                                                      )
                                                    : const SizedBox(
                                                        width: 24,
                                                        height: 24,
                                                        child:
                                                            CircularProgressIndicator(
                                                              strokeWidth: 2,
                                                            ),
                                                      ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 7),
                                          Text(
                                            v.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13,
                                            ),
                                          ),
                                          Text(
                                            selected
                                                ? 'Já selecionada'
                                                : pic.hasError
                                                ? 'Arquivo não disponível'
                                                : v.source == 'catalog'
                                                ? 'Capa do catálogo'
                                                : 'Galeria privada',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: muted,
                                              fontSize: 11,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ),
                    if (result.more)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          'Mostrando as 100 referências privadas mais recentes.',
                          style: TextStyle(color: muted, fontSize: 11),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
