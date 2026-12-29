# Central in-app nativa (R22A)

**Homologação isolada, nenhuma ativação em produção.** A página Flutter
`/notificacoes` integra a mesma sessão/organização e o menu Ícones/Agêntico,
com um sino no Assistente. Mobile usa lista e detalhe em tela inteira;
tablet/desktop usam painéis lado a lado. Filtros Todas, Não lidas, Críticas,
Ação necessária, Arquivadas, categoria e busca; paginação estável, atualização
manual e consulta periódica de 25 s só com a tela em primeiro plano. Ações
de leitura, não lida, arquivo e restauração são explícitas e reversíveis.

## Fontes e autorização
O legado `/api/notifications` consulta usuário global e pode misturar marcas,
logo o novo contrato `POST /api/notifications-native/list` é independente,
sem busca ou identificador pessoal em query e sem cache. Nesta fase, exige
sessão de proprietário, marca ativa resolvida e cabeçalho de marca exato;
não afiliado, plataforma/impersonação ou inferência de equipe. Somente
`notifications.user_id` e `brand_id` exatos, `app_target=admin`, loja vinculada
quando informada, validade e registro de data. Avisos sem marca/app alvo não
são atribuídos por aproximação: permanecem na central original.
Também lê `native_order_notices` do proprietário/marca com pedido nativo
registrado, quando catálogo habilitado. O aviso histórico de novo pedido só
exige ação enquanto o pedido permanece aguardando pagamento. Não altera o
pedido nem registra recebimento. Cada aviso de pedido tem estado local ao
proprietário/marca em tabela própria; origem do aviso permanece intacta.

A projeção inclui título, texto simples, categoria, prioridade, estado de
leitura e data, sem metadados, links externos, destinatários de webhook/push,
tokens, payloads de automação ou IDs de cliente. Destinos são rotas internas
permitidas e a área de destino revalida sua sessão/organização. Nunca executa
uma ação só por abrir o aviso. Uma fonte ausente é informada como parcial;
erro de conexão não vira falsa contagem zero.

## Edição piloto e leitura em lote
Aplicar `docs/migrations/native-notifications.sql` somente após schema do
hub e pedidos em banco de QA. RLS habilitada e sem grants públicos nas
novas tabelas. As mutações exigem `NATIVE_NOTIFICATIONS_ENABLED=true` e
enrollment de proprietário/marca em `native_notifications_pilot_brands`;
por padrão a central pode consultar, mas fica bloqueada para edição.
Estados de leitura/arquivo não disparam Socket, push, WhatsApp, e-mail,
cobrança ou outro workflow. O app consulta o estado confirmado após alteração.
Marcar todas lidas exige confirmação e cutoff de snapshot emitido pelo servidor,
válido por 15 minutos: novos avisos posteriores e avisos arquivados, de outra
marca ou outro app não são afetados. O ledger implícito da alteração é o
estado idempotente, sem retry de uma ação comercial.

## Ainda a migrar
A central agora também apresenta o piloto de tarefas SLA (R22B, docs/native-platform-actions.md).
As preferências de eventos agora estão disponíveis no piloto R22C (docs/native-notification-preferences.md), com confirmação de escopo de conta. O envio/registro de push permanece desativado. Esses são fluxos distintos
das flags de ação em avisos in-app; não são marcados automaticamente como
resolvidos pelo novo botão de leitura. Push em segundo plano, aprovação do
sistema de permissões, token de dispositivo, Safari/Android/iOS físico,
preferências e som precisam de homologação específica. Não há envio real.

QA: SQL PostgreSQL isolado (PGlite), HTTP Express com auth fixtures, Flutter
e browser local com registros fictícios, nenhuma chamada à produção.
