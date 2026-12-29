# R36 — Editor de regras e revisões de automações

A aba **Editor** de /automacoes é um laboratório isolado. O histórico das
regras reais, catálogo e simulador R34 permanecem somente leitura. Nenhuma
definição é criada em automation_definitions, nenhum runner, agendamento,
fila de disparo ou provedor é acionado; não existe endpoint de ativação.
A barra lateral desktop R35 é mantida, com navegação protegida de rascunhos.

## Fluxo e contratos

1. Identidade e prioridade (1–1000, menor número primeiro). Gatilhos de
   evento do catálogo web canônico: Instagram, WhatsApp, Leads e E-mail.
   Eventos de WhatsApp/Leads/E-mail ainda exigem homologação da ingestão;
   a seleção não significa que o motor antigo os despacha. Palavras-chave
   normalizadas, qualquer/todas, até 20. Eventos keyword exigem uma palavra.
   Termos vazios após normalização e duplicatas são rejeitados; palavras
   válidas mantêm a correspondência por substring (promo / promoção).
   Agenda diária/semanal/mensal/uma vez/intervalo, horário local e fuso
   brasileiro. Uma hora por agendamento evita a combinação cartesiana do
   gerador de cron legado. Nenhum cron é gerado ou instalado.
2. Condições: status de lead e etiqueta opcional; consentimento por canal
   e finalidade, descadastro e revisão humana são obrigatórios. O operador
   não pode desativar esses guardas. Não se consulta público real.
3. Até 12 etapas ordenadas, compatíveis com o catálogo de cada canal, com
   conteúdo, assunto de e-mail, destino pretendido e espera. Fluxo, mídia,
   canal, instância e público ainda não estão vinculados. Nenhum ID de
   destinatário, chave, token, URL de mídia ou IA automática é configuração
   aceita neste contrato. Textos são rascunhos, não templates aprovados.
4. Limites: por pessoa, hora e dia positivos; cooldown, janela móvel e
   horário opcional (inclusive cruzando meia-noite, fuso explícito).
   Não são cotas globais ou regras de cobrança, nem controles de runtime.
5. Revisão: resumo, problemas de validação, comparação de campos entre
   versões, reaproveitamento de revisão antiga em uma nova sem sobrescrever
   histórico, arquivamento lógico. Ações externas continuam pendentes.
6. Teste fictício no servidor: mesma regra validada, mensagem/status/etiqueta
   sintéticos e quatro cenários (primeiro contato com opt-in fictício,
   consentimento ausente, retirada e saturação diária). Horário é avaliado
   no instante do servidor com o fuso planejado; início inclusivo e fim
   exclusivo. O futuro executor deve reutilizar draftHourAllowed e
   draftKeywordAllowed, revalidando revisões persistidas com
   parseAutomationDraft. Nunca reutilizar o relógio local do host no
   helper legado. O caso positivo termina em
   "Aguardaria revisão humana". Agenda não é executada; conflito entre regras,
   cooldown real, aprovação de canal, consentimento real e quotas não são
   comprovados pelo teste de uma regra. Não confundir com a matriz de regras
   existentes R34. Sem chamadas externas ou escritas no teste.

## Persistência e isolamento

Aplicar somente em staging a migration native-automation-drafts.sql. Habilitar
NATIVE_AUTOMATION_DRAFTS_ENABLED explicitamente e adicionar a organização
piloto à tabela native_automation_draft_pilot_brands. Ausência de schema
fornece estado indisponível; leitura permanece permitida quando o piloto
está desligado, gravação não. Rotas POST /api/automations-native/drafts:
list, detail (versão específica ou última), save, receipt, simulate.
Mesmo middleware de conta/organização/plano do console; exige dono da marca,
escopo explícito, marca ativa, não afiliado/plataforma. RLS e revogação
para papéis públicos; sem copiar dados ou credenciais de produção.

Até 200 projetos/organização e 100 revisões/projeto; versões imutáveis e
recibo transacional com impressão digital. Escrita serializada por dono+marca
e versão otimista; idempotência exige a mesma operação e conteúdo.
Resposta perdida: o editor bloqueia alteração/saída e permite consultar
recibo ou repetir exatamente a operação durante a sessão. Reinicialização
completa da aplicação não persiste o marcador local desta rodada: conferir
histórico, não presumir falha nem repetir como novo projeto. Fila futura
deverá ter recuperação durável de operações e estados de despacho.

## Navegação

R35 preservada. Confirmação de abertura Web precede a confirmação de saída
quando há edição; Campanhas, Fluxos, Afiliados e Configuração não descartam
mais seu estado antes do destino realmente substituir a página. Novo
editor bloqueia navegação com recibo pendente. Cancelamento mantém detalhes
e rascunhos; mudança de modalidade lateral é apenas apresentação.

## Próximos gates

Amostra de público por consentimento comprovado, deduplicação e opt-out
por canal/finalidade; instância oficial autorizada e orçamento/quota global.
Executor sandbox com provider falso e aprovação vinculada a versão,
público, marca e canal; fila com pausa, stop, lease e ACK incerto em
"Em confirmação" (sem replay de bloco), consentimento revalidado antes
de cada despacho e deduplicação de eventos. Definir dia civil versus janela móvel, pausa e
   meses sem a data planejada antes de gerar ocorrências. Nenhuma ativação real ou deploy
sem homologação e autorização específica.
