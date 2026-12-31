# R23 — Campanhas: histórico e laboratório de composição

A tela /campanhas consulta `campaign_history` por proprietário e marca exatos
(não inclui linhas sem marca) com paginação de 50, contadores armazenados e
valores desconhecidos como "—". Detalhe não lê destinatários, telefones,
targets, credenciais, configs ou resultados privados; projeta conteúdo e
tipos dos primeiros 20 blocos, informa as omissões e indica IA registrada no
legado sem executá-la. Os contadores não comprovam entrega independente.

O compositor preserva os canais e nomes dos tipos do legado
(`CampaignActionBlock`): WhatsApp, Instagram, e-mail e push; ordena até 20
blocos, valida opções, permite prévia local com variáveis fictícias e registra
objetivo / público pretendido. Mídia e destino são descrições de planejamento,
não arquivos ou links acionáveis. IA desligada e destinatários não são
registrados. O planejamento pode ser reaberto, revisado, arquivado ou restaurado.
Mobile: lista → detalhe/editor de tela inteira; tablet: prévia ao lado do
editor; desktop: lista, editor e prévia simultâneos (quando a largura permite).
Carregamento por skeleton, erro distinto de contagem zero, busca e filtros
nos registros carregados.

## Segurança e operação
`docs/migrations/native-campaign-planning.sql` cria tabelas segregadas,
não consumidas pelo scheduler/engine. RLS, sem grants públicos e adesão
explícita da marca; `NATIVE_CAMPAIGN_PLANNING_ENABLED` desativada por padrão.
A API exige proprietário, marca, plano e módulo ativos. Criação com ID
estável, revisão otimista, limite de 200 planos por marca, recibo transacional
por operação, conflito de fingerprint, serialização por escopo. Ao perder
a resposta, consulta recibo e versão confirmada sem repetir automaticamente;
repetição explícita usa a mesma operação. Nenhum endpoint de envio ou ativação.

## Homologação
PGlite/PostgreSQL, Express HTTP, Flutter e Chromium QA local. 227 testes
Flutter e 179 Node passaram; suíte Flutter focada repetida após refinamento
visual. Sem cliente real, ativação de campanha, IA, envio ou produção.
Antes de migrar ativação real: auditar consentimento e opt-out, destinatário
e conta de canal por marca, cobrança/limites, modos do scheduler, mídia,
recebimento de ACK e operação de pausa/cancelamento. Não importar automaticamente
planejamentos ao motor legado.
