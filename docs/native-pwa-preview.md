# LeadCapture Flutter — PWA por loja e pré-renderização pública (R21)

**Entrega de homologação, não publicação.** O React e o PWA existentes continuam
intactos. O roteador novo é desativado por padrão e só atende o host HTTPS
dedicado configurado; o host público principal e os hosts conhecidos não são
aceitos pela sua configuração de preview. Rotas existentes /catalogo, /loja,
afiliados e domínios personalizados não foram migradas automaticamente.

## Identidade e acesso
- `NativeStorefront.identity` reutiliza a projeção pública e escopo canônico
  exatos do catálogo: loja/marca ativas e owner consistente; produto publicado
  e vinculado à mesma loja. Não inclui configurações privadas, pagamentos,
  endereço operacional, token ou histórico de comprador.
- HTML renderizado no servidor com título, descrição, canonical, OG e uma
  tela de carregamento de marca visível antes do primeiro frame Flutter. Escape
  de campos do lojista; nada de script vindo de dados. Produto usa metadata
  pública específica, loja usa identidade, acompanhamento tem noindex e não
  recebe manifest. Nenhum código de pedido vai ao servidor via URL (fragmento).
- Manifest independente por loja: nome, cor, ID estável por loja mesmo com
  mudança de slug, escopo com barra final (não coincide com loja de prefixo
  semelhante), início na vitrine e atalho Meus pedidos. URLs antigas
  /vitrine/slug e aliases redirecionam ao caminho canônico; indicação e cupom
  simples preservados conforme allowlist. Flutter aceita ambas as formas.
- Ícones PNG 192/512 e maskable, identidade proveniente de asset de marca já
  gerido no banco e publicado; imagem redimensionada com limite de pixels,
  região segura para maskable e fallback monograma. Nunca busca um logo
  de URL remota/arbitrária no servidor. A identidade visual dentro do app
  continua usando a projeção de imagem já aprovada da loja.
- Respeita `marketing.pwa_install`: habilitação, título e subtítulo
  definidos pela loja. CTA discreto no header, ícone em mobile/tablet,
  texto em PC; somente se o HTML contém manifesto daquela loja. Em navegadores
  que oferecem beforeinstallprompt, botão explícito solicita instalação.
  Safari/iOS e outros sem prompt recebem instrução manual; não promete
  instalação automática nem exibe convite nativo fora do navegador.

## Offline e segurança
O worker conserva apenas shell e recursos estáticos locais allowlisted,
com versão por build e limpeza de cache anterior, incluindo loja, produto,
pedido e rotas internas Flutter conhecidas. O primeiro frame faz uma
pré-validação dos recursos de shell efetivamente usados, limitada a 80
URLs estáticas de mesma origem. Roboto de fallback do CanvasKit é distribuída localmente
com licença Apache 2.0, sem a dependência inicial de fonte Google; Inter segue
sendo a fonte visual. O HTML renderizado da loja, manifest de
marca, API, autenticação, dados de catálogo, códigos/recibos, preços e
pedidos **não** são armazenados no cache do worker. Offline, o shell abre e
mostra indisponibilidade/retentativa; não oferece compra sem conferir estoque.
Tracking é sempre noindex, referrer no-referrer e sem manifest de instalação.
Preview completo responde X-Robots-Tag noindex/nofollow para evitar indexação
prematura; metadata HTML serve de base para homologação SEO, não prova
ranking ou indexação de produção.

## Executar no ambiente de homologação (não em produção)
1. Construir Flutter com origem API de **homologação isolada**:
   `flutter build web --release --no-web-resources-cdn --dart-define=LEADCAPTURE_API_ORIGIN=https://<preview-host>`.
   Não incluir credenciais no build.
2. Configurar apenas no backend QA com banco e credenciais QA:
   - `NATIVE_FLUTTER_WEB_ENABLED=true`
   - `NATIVE_FLUTTER_WEB_ACK=isolated-preview-host`
   - `NATIVE_FLUTTER_WEB_ORIGIN=https://<preview-host>` (origem exata)
   - `NATIVE_FLUTTER_WEB_ROOT=/caminho/absoluto/do/build/web`
   Servir HTTPS no host dedicado; preservar Host original nessa rota. Sem
   esses flags, nada muda no React nem no worker antigo.
3. Verificar duas lojas com slug de mesmo prefixo, alias, produto, tracking,
   loja com PWA desabilitado, offline, ícones, metadata e acessibilidade.
   Validação em Chrome/Android, Safari/iOS reais, instalação/add-to-home,
   links de indicação, domínios whitelabel, SEO público (canonical/robots,
   sitemap e indexação), privacidade, integração com backend e métricas ainda
   precisam de homologação antes de discutir alteração de DNS ou publicação.

QA automatizada: manifest/HTML/PNG e HTTP real com fixtures, escopo em
PostgreSQL isolado, Flutter/Chromium com API local sintética, sem banco de
produção, DNS, publicação nem instalação real. Build JavaScript; WASM ainda
não homologado por dependências de armazenamento.
