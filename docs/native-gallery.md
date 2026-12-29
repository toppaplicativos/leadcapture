# Galeria e biblioteca privada Flutter (R29)

A rota /galeria apresenta pastas, busca, tags, filtro por origem/tipo,
paginação e detalhes no contexto da marca. PC tem catálogo, navegação por
pastas e inspetor lado a lado; tablet e celular usam grade adaptada e
detalhes em painel. Skeletons e fontes indisponíveis são declarados.

## Contratos e limites

- Acesso somente ao proprietário, marca ativa e módulo Criativos IA permitido
  conforme plano. Não há fallback a itens sem brand_id. Mídia legada exige
  user_id e brand_id exatos; criativos com metadado explícito e consistente de
  marca; catálogo exige user_id e brand_id. Não expõe prompts, caminhos,
  arquivos de outras marcas nem URL externa. Cada origem lê até 200 registros
  recentes; a interface sinaliza se a leitura foi limitada.
- Prévia privada exige autorização e id de registro; imagem legada precisa de
  nome UUID, extensão raster permitida, caminho local canônico/único, mesma
  marca/owner, sem symlink e tamanho limitado. Catálogo (imagem principal)
  e criativos usam prévia somente quando vinculados a esse mesmo registro
  de mídia. Não busca URL externa, não reproduz vídeos; fontes sem vínculo
  seguro são apresentadas apenas como referência. Os registros legados ficam
  somente leitura. Verificar storage real, caminhos e autorização em QA cloud.
- Upload explícito de PNG/JPEG/WebP estático até 5 MB; decodificação com Sharp,
  limite de pixels, rotação, redução até 1800 px, WebP normalizada sem metadados,
  thumb ≤128 KiB, nunca executa SVG/HTML/arquivo remoto. Sem promessa de
  antivírus. Até 100 imagens e 128 MiB por marca, incluindo arquivadas.
- Nova biblioteca privada em PostgreSQL BYTEA, opt-in
  `NATIVE_GALLERY_ENABLED=true` e linha habilitada em
  `native_gallery_pilot_brands`; testar migração/grants/RLS em homologação.
  Arquivos não entram automaticamente no armazenamento público, posts,
  catálogo ou campanhas. Nome, pasta e tags editáveis com revisão otimista;
  arquivo/restauro reversíveis. Sem exclusão, upload de vídeo/múltiplo,
  edição de legado ou criação/exclusão de pastas neste piloto.
- Operações ficam registradas com receipt atômico e hash de payload; mesmo
  ID não duplica. Marcador local (somente ID, isolado por conta e marca)
  permite recuperar a operação após perda de resposta ou encerrá-la
  atomicamente antes de tentar novamente. Não armazena arquivo no navegador
  ou service worker. Limitar retenção, monitorar quota, tamanho e latência
  antes do piloto de nuvem.

## Evidência e homologação

Testes PGlite com tabelas de mídia, catálogo/criativos e duas marcas,
imagens sintéticas normalizadas de verdade, rejeição de caminho inseguro,
isolamento, idempotência e quota. Flutter e Chromium nos três tamanhos com
fixture de galeria; não foram acessados arquivos de clientes, nem realizadas
gerações, envios/publicações, alterações em banco real ou deploy.
