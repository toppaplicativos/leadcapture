# R32 — jornada comercial integrada, sem mock de resposta de API

## Evidência local 29/12/2026

O Flutter foi compilado com origem HTTP loopback **exclusiva do QA**;
Chromium chamou as rotas públicas Express reais `nativeStorefront.ts` e
`NativeCheckout`, banco PostgreSQL PGlite em memória com as migrações do
projeto, `NativeOrderOperations`, tracking e controle de estoque. O catálogo,
preço, cotação, autorização, registro, recibo e rastreio são resultantes da
implementação real. Apenas dados do estabelecimento/produtos, credenciais
aleatórias, retorno CEP e operação mercantil são sintéticos. O acesso a
provedores externos foi bloqueado; o gateway de pagamento está desligado
e a arquitetura não toca WhatsApp ou banco real.

Em cada viewport (390×844, 820×1180, 1440×900) foi realizado:
1. Abrir a oferta pública, selecionar um item, dados fictícios e entrega.
2. Buscar CEP no adaptador de QA, com endereço confirmado, cupom QA10.
3. Cotação real R$ 80,00 − R$ 8,00 + R$ 12,00 = R$ 84,00, reserva de 15 min.
4. Enviar uma única requisição real; a falha controlada de transporte encaminha
   exatamente o POST do Flutter ao servidor local, aguarda o commit e descarta
   a resposta antes de chegar ao app. Nenhuma resposta é fabricada.
5. Recuperar pelo protocolo e confirmar uma única linha de pedido/recibo/cupom.
6. Acompanhar o pedido, passar pelas transições reais de admin (registro de
   pagamento **fictício/manual**, preparo, pronto, em rota, entregue), e
   atualizar a tela pública a partir da mesma API. O código de rastreio não
   é aceito por outra loja.

Resultado sequencial no mesmo banco descartável: três pedidos, três recibos,
três usos de cupom, estoque atual 10→9→8→7, estoque reservado 0 após
liquidação de cada pedido, um único POST/checkout por forma de tela;
nenhuma chamada externa de gateway. Não houve pagamento real, novo cliente
real, compra, envio, publicação ou implantação. Não confundir com a
homologação do provedor Stripe TEST real ou a entrega física.

## Reproduzir localmente

Requer Node/TypeScript/Express do projeto, PGlite local, Flutter e Chromium
locais. Não usar uma URL de banco real, secrets de produção ou dados reais.
1. Em `apps/leadcapture_flutter`, gerar build de QA isolado
   `flutter build web --release --no-web-resources-cdn --dart-define=LEADCAPTURE_API_ORIGIN=http://127.0.0.1:8797`.
   **Nunca publicar esse build**; guardas de release nativos recusam origem QA.
2. Na raiz, em terminal separado, executar
   `LEADCAPTURE_QA_COMMERCE=1 RADAR_PGLITE_MODULE=/caminho/local/pglite/dist/index.js node scripts/qa-native-commerce-journey.mjs`.
   A API é exclusivamente 127.0.0.1:8797, dados descartáveis, adaptadores
   externos bloqueados. Reiniciar reinicia o banco.
3. Em outro terminal, servir build local
   `LEADCAPTURE_QA_COMMERCE=1 LC_QA_WEB_ROOT=apps/leadcapture_flutter/build/web node scripts/qa-flutter-static.mjs`
   (127.0.0.1:8796, sem proxy/comunicação externa).
4. Abrir manualmente `http://127.0.0.1:8796/vitrine/aurora/produto/kit`
   ou executar a automação local
   `LEADCAPTURE_QA_COMMERCE=1 LC_QA_CHROMIUM_EXECUTABLE=/caminho/chromium node scripts/qa-native-commerce-browser.mjs`
   com o módulo puppeteer-core já disponível (ou `LC_QA_PUPPETEER_MODULE`
   apontando para a instalação local; opcionalmente `LC_QA_CHROMIUM_MODULE`
   para o Chromium local empacotado). DEVICE=pc/tablet/mobile limita o teste,
   LC_QA_OUTPUT define o diretório de capturas. O resultado JSON contém somente
   contadores, estados e caminhos públicos. As rotas de diagnóstico /qa
   pertencem apenas ao servidor isolado, jamais ao Express de produção.

Antes da homologação comercial real: provar AUTH da operação no painel
real, gateway TEST com credenciais autorizadas, integração de frete,
RLS/grants, limites e concorrência, conciliação, dados do comprador
e rollback. Manter todas as flags desabilitadas em produção.
