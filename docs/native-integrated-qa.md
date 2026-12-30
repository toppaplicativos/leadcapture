# R47 — homologação integrada e candidato local

## Escopo
O app Flutter continua incremental na PR de desenvolvimento. O ambiente
abaixo é descartável, não depende de VPS, não é uma publicação e não recebe
dados reais. O perfil local coloca o aviso **HOMOLOGAÇÃO LOCAL** em todas as
telas, mantém os layouts de produção intactos e oferece um atalho para a
vitrine fictícia. O app Android de debug usa ID distinto. Guardas de release
Android/iOS recusam o define de QA ou uma API de loopback. O transporte HTTP
Dart no candidato nativo permite exclusivamente `http://127.0.0.1:8797`
sem proxies, e os handoffs externos (checkout, políticas, acessos legados,
mapa) ficam desativados neste perfil. Não há conta real, gateway ou disparo.
A compilação web QA deve ser servida apenas no ambiente local.

## Um banco de homologação, uma jornada
O servidor `scripts/qa-native-commerce-journey.mjs` cria PGlite em memória,
com esquema e migrações reais dos serviços de comércio. Com
`LEADCAPTURE_QA_INTEGRATED=1`, a camada local monta os handlers Express
reais de pedidos, estoque/expedição, painel comercial, planejamento e
prontidão operacional usando **o mesmo banco** e o mesmo escopo fictício.
A autenticação, entitlements e sessão do fixture são sintéticos; não
representam a autenticação do backend real. Módulos sem fixture habilitado
são explicitamente indisponíveis, nunca simulação genérica de sucesso.
A execução contínua R46 não é iniciada automaticamente nesse servidor.
O QA usa permissões somente do escopo fictício; não importa segredos ou
credenciais, não inicializa Express de produção, não usa um DSN remoto.

Fluxo reproduzível:
1. Vitrine → produto → sacola → dados fictícios → endereço CEP simulado →
   cupom → pedido R$ 84,00. A aplicação recebe uma interrupção de resposta
   IPC/HTTP depois do commit; recupera o recibo sem duplicar.
2. Acompanhamento público → operações manuais sintéticas de pagamento,
   preparo, despacho e entrega → atualização do acompanhamento.
3. Login fictício → pedidos reais do fixture → estoque → dashboard →
   campanhas. Consultas autenticadas confirmam os mesmos totais e
   uma tentativa de acesso à marca B retorna 403; a prontidão real continua
   `pilot_ready=false` e `dispatch_enabled=false`.
4. O teste automatizado compara antes/depois em 390×844, 820×1180 e 1440×900.
   Cada execução começa com 10 unidades e finaliza com 9 físicas, 0 reservadas,
   um pedido, um recibo e um resgate; nenhum provider externo. Mutação de
   operações pelo operador ocorre via serviço real no endpoint diagnóstico QA;
   não equivale a homologação de cliques de cada ação administrativa.

## Executar localmente
No checkout, instalar somente dependências já aprovadas do projeto e PGlite.
Gerar o build local (nunca publicar como produção):

```sh
cd apps/leadcapture_flutter
flutter build web --release --no-web-resources-cdn \
  --dart-define=LEADCAPTURE_LOCAL_QA=true \
  --dart-define=LEADCAPTURE_API_ORIGIN=http://127.0.0.1:8797
```

Na raiz em terminal separado:
```sh
LEADCAPTURE_QA_COMMERCE=1 LEADCAPTURE_QA_INTEGRATED=1 \
  RADAR_PGLITE_MODULE="$PWD/node_modules/@electric-sql/pglite/dist/index.js" \
  node scripts/qa-native-commerce-journey.mjs
```

Servir `build/web` em 127.0.0.1:8796 com `scripts/qa-flutter-static.mjs`
conforme a documentação R32. A entrada QA permite abrir a vitrine ou
entrar com `qa@example.invalid` / `fixture-password` (apenas credenciais
fictícias). Teste de navegador: `scripts/qa-native-commerce-browser.mjs`,
com `LEADCAPTURE_QA_COMMERCE=1 LEADCAPTURE_QA_INTEGRATED=1` e Chromium local.
O modo `LEADCAPTURE_QA_BASELINE=1` usa exclusivamente 127.0.0.1:8782 para
comparar o build R46 anterior, não é opção do instalável.

### Android local
Com Android SDK 36, build tools, NDK 27 e Flutter 3.35.7:
```sh
cd apps/leadcapture_flutter
flutter build apk --debug --target-platform android-arm64 \
  --build-name=0.1.0 --build-number=47 \
  --dart-define=LEADCAPTURE_LOCAL_QA=true \
  --dart-define=LEADCAPTURE_API_ORIGIN=http://127.0.0.1:8797
```
Em um dispositivo Android autorizado via USB, com o servidor QA local já
rodando no computador: `adb reverse tcp:8797 tcp:8797`, instalar o APK debug,
testar abertura, retorno de background/rotação, login e jornada. Sem
`adb reverse` ou servidor, o app não pode acessar produção e mostrará
indisponibilidade. Nunca instalar esse pacote por cima da aplicação real.
Não substituir o AAB assinado da loja por APK debug. iOS permanece dependente
de Mac/Xcode/dispositivo e certificados verificados.

## Vercel e Supabase: ordem de entrada em produção
A página antiga ser acessível não significa que a versão Flutter esteja
implantada nem que o backend esteja disponível. Confirmar a conta e o
projeto PostgreSQL/Supabase existente com o proprietário, sem recriar banco.
Não copiar DSN ou chaves para Flutter/PWA; só o servidor deve usar credenciais.
O frontend não substitui as funções persistentes da VPS (sessão WhatsApp,
workers, etc.). Antes de promover, usar preview próprio, validar API/CORS,
roteamento SPA e manifests/aliases dinâmicos por vitrine, migrações
selecionadas em ambiente isolado e rollback. Nenhum dado ou flag de
produção deve ser modificado pelo servidor de homologação.

## Evidência da rodada
- Flutter analyze e TypeScript: sem erros; 317 testes Flutter, 272 Node/PGlite
  e 12 testes PostgreSQL real (601 no total; os dois sentinelas locais do
  conjunto Node foram executados separadamente no PostgreSQL).
- Antes R46 e depois R47: seis jornadas completas em Chromium, cada uma
  com banco descartável próprio e os mesmos contadores. CORS e requisições
  HTTP do Flutter reais; autenticação/CEP fictícios. Zero erros de página.
- PWA QA (Chromium): 0 erros de instalabilidade, 16 entradas de shell em
  cache, nenhuma API, recarga offline direta de /login. Instalação física
  permanece pendente.
- Build web separado com API padrão de produção: 46 arquivos, 36.224.428
  bytes brutos, auditoria estática sem questões e sem marcadores de QA.
  O build é candidato, não foi publicado ou conectado a dados reais.

### Extensão de integração R47
A automação e seu editor de rascunhos foram adicionados ao mesmo fixture
com handlers Express reais. Em outras três jornadas Chromium, a navegação
passou também por /automacoes e confirmou um rascunho e uma definição
fictícios, ambos com execução desabilitada. Não há confirmação de conexão
WhatsApp ou de automação real. Total: nove jornadas de navegador, sendo
três da versão anterior e seis da versão R47 (a última série com automações).

### Higiene antes da publicação
Quatro scripts de manutenção legados continham uma conexão de banco
literal. Eles agora exigem DATABASE_URL presente no ambiente e não
possuem fallback; teste e syntax check sem abrir conexão. O histórico Git
e versões implantadas não foram alterados; cabe ao responsável pelo
Supabase confirmar a conta, rotacionar a senha antiga e atualizar os
serviços autorizados de forma coordenada. Não reescrever histórico nem
rotacionar credenciais sem essa janela de manutenção.
