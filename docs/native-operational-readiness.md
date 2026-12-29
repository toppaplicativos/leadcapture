# R43 · Prontidão operacional de campanhas e automações

Entrada compartilhada nas páginas de Campanhas e Automações do Flutter, com
resumo, filtros por área/estado, evidência, motivos e links para as ferramentas
existentes. No computador, resumo à esquerda e diagnóstico navegável à direita;
em tablet/mobile, leitura vertical e atualização sempre disponível no rodapé.

## Fonte e interpretação

`POST /api/operations-native/readiness` recebe apenas `{}`, com sessão e
`x-brand-id` exatos. Exige proprietário (não afiliado/plataforma), marca ativa,
sem manutenção e pelo menos um módulo autorizado. Campanhas e Automações são
autorizadas **individualmente**: não consultar nem expor verificações de um
módulo sem acesso. O diagnóstico roda em transação PostgreSQL somente leitura,
repeatable read, timeout de 5 s por statement; se uma consulta falhar ou o
escopo não for válido, não retorna um estado aparentemente saudável.
`Cache-Control: no-store`. Nenhum endpoint de ativação, ação de provedor,
registro de consentimento, envio, crédito ou execução.

- **Conferido:** observação limitada da configuração ou de registro desta
  organização. Não equivale a pronto para envio. Colunas obrigatórias, flags
  e inscrição no piloto são verificadas separadamente; planos com estratégia,
  revisões, filas integradas, pendências e recibos são contagens agregadas.
- **Bloqueio:** flag/inscrição desligada, ausência de conexão local com
  formato elegível, tentativa QA não reconciliada, motor anterior ativo ou
  requisito da implementação ainda faltando.
- **Sem prova:** estrutura/permissão não confirmada, sem recibos QA ou replay
  não persistido. Ausência de evidência não é prova de saúde. Erro de leitura
  descarta a leitura anterior no app; atualizar antes de confiar nela.

Os números são exatos até 200; `200+` indica limite da contagem, não estimativa.
Para campanhas, a configuração de `disparos_per_month` vem de entitlements
(`-1` = sem teto no plano), não é contagem de consumo nem limite técnico
compartilhado. O relatório nunca retorna números de telefone, nomes de
destinatários, segredos, corpos de mensagens, conteúdo de regras ou provas.
Conexão local com formato de número apenas indica um registro do legado;
nenhum ping externo. Fontes de supressão/provas são verificadas por metadados
de colunas, não significam que determinado público é elegível. Uma contagem
zero de legado ativo no escopo não atesta parada de workers ou de outros
ambientes. A fila R42 e seus recibos são fictícios; o replay R39 não persiste
resultados por versão. O status de piloto e disparo é sempre falso nesta API.

## Caminho de homologação real

1. Ingresso confiável de identificação e prova/retirada do titular, separado
   do CRM, pedidos e dados sintéticos; verificar conta/remetente/permissões
   na integração oficial. O código atual de prova só o lê na conferência
   de público, não concede prova real.
2. Reserva compartilhada do orçamento entre campanhas e automações,
   controle por conta, finalidade, janela e destinatário; worker nativo,
   idempotência, verificação de consentimento novamente antes de efetuar
   tentativa, limite e parada; callback oficial verificado, conciliação.
   Não tratar o teto contratual como saldo nem a simulação como worker.
3. Homologar em ambiente separado, revisar e isolar motores anteriores
   ativos/agendados, executar concorrência multi-conexão e validar rollback,
   perda de ACK, revogação e ausência de novas tentativas. Validar permissão
   e consentimento em dispositivos reais. Somente então decidir piloto real
   com conta autorizada e audiência explicitamente aprovada. Nada é ativado
   pela tela. Sem deploy ou migração em produção.

## Verificação
`RADAR_PGLITE_MODULE=... node --test scripts/native-operational-readiness.test.mjs`
usa PGlite, esquema QA real, registros sintéticos de três organizações, testes
de colunas ausentes, filtros de acesso, limites e escopo, rota HTTP, não
mutação e fontes não lidas; não comprova acesso a banco real.
`flutter test test/operational_readiness_test.dart` valida contrato, filtros,
falha de atualização e três viewports. Nenhuma nova migração necessária
para a central; estruturas ausentes aparecem como não comprovadas.
