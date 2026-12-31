# Instagram Studio — rodada visual 01

Implementação Flutter no mesmo aplicativo LeadCapture, tema atual, rota interna /instagram e DesktopMenuFrame existente (ícones, expandido ou conversacional). Dados de preview são sintéticos, com ativos do projeto; não contam como uma conta Meta conectada. As quatro superfícies em código foram renderizadas pelo Flutter 3.35.7 verificado por SHA-256: celular 390×844, tablet 820×1180, desktop 1440×900, mais a rolagem de prévia do compositor no celular. 13 capturas. Nenhum screenshot da implementação React original nesta rodada (não confundir com um comparativo antes/depois já executado); o baseline foi inspecionado no código organização /instagram.

## Comparação ponto a ponto com a implementação atual

| Superfície React | Rodada Flutter | Ainda obrigatório antes de homologar |
|---|---|---|
| InstagramOverviewTab + InstagramStudioShell | Visão geral com identidade do perfil, métricas registradas e próximos conteúdos; API nativa GET escopada, sem chamada Meta | Conexão OAuth efetiva no ambiente aprovado, atualização real de métricas, insights de série e diagnóstico |
| InstagramCreateTab + CreateMedia/Tags/When panels, templates, publish modal | Seleção dos 4 formatos, legenda com contador, prévia responsiva, editar cópia/rascunho temporário e planejar data; guardar na sessão e ver na fila | Persistência durável no mesmo fluxo de posts, seleção/upload de mídia, galeria, carrossel ordenável, edição, hashtags/templates, localização, marcação/colaboração, música original/licenciada, autorização de publicação e confirmação efetiva |
| PostsTab + InstagramPostQueueSheet | Fila local/registrada, filtros por status, reabertura do compositor como cópia; sem alterar registro legado | Detalhe de postagem, mídia real, duplicação/edição com revisão e recibo, exclusão controlada, relatório de publicação e exceções |
| InstagramCalendarTab | Semana selecionável, navegação por período, seleção de dia e criação planejada local | calendário mensal, editar/remarcar o post persistido, timezone, programação durável e reconciliação de publicação |
| PerformanceTab | Pendente | séries, períodos, KPIs, comparação, mídia/ranking e detalhe de insight |
| InstagramMessagesTab | Pendente | inbox, conversas, anexos, respostas, identidade exata, consentimento/política |
| InstagramAutomationsTab | Pendente | revisão por gatilho/canal, simulação, histórico, consentimento, limites/segurança |
| InstagramAiTab | Pendente | assistente, contexto, configurações e geração sob autorização/uso de saldo |

As rotas antigas permanecem no projeto; o Studio do Flutter não declara que substitui a ferramenta completa. É possível abrir o original por ação explícita, cuja disponibilidade não foi comprovada na VPS antiga. Edições/planejamentos temporários são identificados como locais; não se marca post realmente agendado ou publicado. Ao trocar marca, atualizar ou sair, edição local exige descarte confirmado. A visão geral indica “vínculo registrado”, nunca uma sessão Meta ativa sem prova; flags do piloto OAuth continuam desligadas.

## Backend e QA

`GET /api/instagram-studio-native/summary`, sessão válida, proprietário exato, header brand, entitlements Instagram ativos; transação PostgreSQL read-only, nenhuma criação de schema nem chamada externa. Projeção reduzida de conexão, últimos 100 posts e última métrica registrada, sem access_token/app_secret/media URL, sem ações de publicação. Uma conta legada inconsistente bloqueia a consulta, troca de marca descarta resposta anterior. PWA preview Express aceita /instagram e shell offline genérico; nenhuma API é cacheada, recovery Worker restrito não foi ampliado.

`flutter test --no-pub test/instagram_studio_test.dart`: quatro testes (3 tamanhos e rascunho local, atraso/resposta antiga de organização A não aparece na B desconectada). `flutter analyze --no-pub lib/src/instagram lib/main.dart lib/src/workspace/page.dart lib/src/workspace/desktop_navigation.dart test/instagram_studio_test.dart` sem problemas. `node --test scripts/native-instagram-studio.test.mjs scripts/native-pwa.test.mjs`: PGlite/Express de escopo, dados privados, ausência de mutation, HTTP, PWA. Capturas opcionais por LC_IG_CAPTURE_DIR e LC_MATERIAL_ICONS; fonte Inter e ativos do app.

Não houve publicação, conexão real, migração do banco, envio/IA, instalação física ou deploy. Não habilitar a API real antes do backup, revisão de acesso e homologação completa. Próxima rodada: compositor completo e rascunho durável, comparativo React no mesmo fixture, depois Performance/Inbox/Automações/IA.
