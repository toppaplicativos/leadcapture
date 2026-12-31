# R34 — Campanhas e automações: planejamento de alcance e teste de resistência

A edição de campanhas continua segregada do motor de disparo. O plano opcional
de alcance armazena segmento pretendido (somente grupos com consentimento a
verificar), data/horário local, um entre quatro fusos brasileiros, teto de
pessoas total (1–10.000) e diário (1–total). Não seleciona contatos, agenda
execução nem calcula cobrança. A data planejada pode ser histórica; uma futura
ativação deve revalidar vigência e fuso. O resumo deriva a duração mínima e
um teto teórico de etapas de contato, não de entregas, mensagens faturáveis
ou alcance de posts. Consentimento por canal, descadastro, identidade e
limites reais, revisão humana e autorização aparecem como pendências.

Aplicar `native-campaign-planning.sql` e depois
`native-campaign-strategy.sql` no ambiente isolado antes da API; o segundo
é aditivo (coluna JSONB opcional). A validação do servidor rejeita chaves
estranhas, datas inexistentes, horários inválidos, limites inconsistentes e
segmentos sem consentimento. Estratégia integra a revisão otimista e a
impressão digital do recibo transacional. Clientes antigos que omitem o campo
não apagam a estratégia. Nada é escrito em campaign_history ou campaign_leads.
O histórico mantém os contadores registrados, incluindo a entrega legada
explicitamente não verificada: o motor antigo incrementa delivered_count
no sucesso do envio, sem recibo de entrega. As três razões que dependem
desse contador permanecem desconhecidas; descadastro/envio é uma proporção
dos registros, não uma taxa verificada por pessoa. Denominador ausente,
zero ou numerador superior ao denominador também resulta em desconhecido.
Não inferir vendas, taxa por destinatário ou atribuição de campanha.

No simulador de automações, `POST /api/automations-native/simulate-matrix`
avalia as mesmas regras/escopo/mensagem/instante em uma transação de leitura
repetível: cenário informado, primeiro contato (0), repetição recente
(uma execução 60 s atrás) e saturação (10.000 contagens, sem cooldown).
Não são históricos de uma pessoa real. Seleção por superfície, prioridade,
palavra-chave e bloqueios usam o motor puro legado. A matriz recusa
respostas divergentes de identidade/ordem/seleção; atualização e troca de
marca invalidam o resultado. O fuso exibido é o do motor, não o do cliente.
A comparação não prova despacho, execução de ações, regras de outros
canais, pausa global, fallback do catálogo, credenciais ou consentimento.

## Homologação da rodada

269 testes Flutter (incluindo edição e cenários nos três tamanhos), 214 testes
Node/PGlite/HTTP, análise e typecheck sem erros no ambiente isolado. O build
JavaScript é servido com recursos locais, sem CDN. Nenhuma produção, envio,
conta real ou provedor externo foi acionado.

## Próximas entregas antes da execução real
1. Composer: segmentação por dados reais autorizados com preview somente
   de totais, opt-out e deduplicação por marca/canal, mídia aprovada e
   auditoria de templates (sem disparo).
2. Regras: editor de definições versionado em área inerte, validação de
   gatilhos, filtros, pipeline, condições, limites e comparação de revisões.
3. Orquestração: fila de execução e recibo durável, escopo estrito de
   organização/instância, consentimento no momento de despacho e stop
   seguro; executor sandbox com provider falso, sem ações externas.
4. Teste de interrupção/retomada, retries limitados, ACK perdido, conflito
   de regras, desligamento de consentimento, pause/cancel e limites globais.
   Relatório de cada evento e evidência de não duplicação.
   Timeout legado não cancela a chamada nem comprova falha: ACK perdido
   deve permanecer em confirmação, sem repetir o bloco ou iniciar o seguinte
   às cegas. Recibos repetidos/fora de ordem não incrementam entrega duas
   vezes nem regridem estado. Consentimento retirado antes do despacho
   resulta em zero chamadas; contato vindo do Radar/CRM ou consentimento
   apenas para atualização de pedido não autoriza campanha de marketing.
   Conexão via QR não comprova canal autorizado para campanha.
   Vincular revisão aprovada à versão, política de público, marca e canal.
5. Homologar canais em staging com credenciais autorizadas, orçamento
   explícito e destinatários de teste; ativação real/produção somente após
   autorização específica.
