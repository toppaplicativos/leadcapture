# R38 — Fila de ensaio das campanhas
## O que foi implementado
Na versão salva e com estratégia definida, Campanhas > Plano de alcance >
Laboratório de fila. Confirmação explícita cria uma execução **sintética**
para a versão exata. Uma execução por versão, recuperável por consulta,
últimas 20 versões exibidas, máximo 100 execuções por organização. A conta
é a constante sandbox-whatsapp, nunca uma instância real. Somente blocos
WhatsApp são ensaiados; outras mídias/canais não são renderizados nem
enviados; o número de blocos omitidos é informado. O provedor falso não
tem adaptadores, chaves, números, URLs, sockets, clientes, contato externo
ou agendamento. Até 3 atores fictícios (limitados pelo teto total/diário)
e até 20 blocos por ator. Nada usa o público agregado R37 ou o CRM.
Todos os atores começam com consentimento fictício explícito, revogável.

Rota de campanha existente (autenticação, dono, marca ativa explícita no
header, entitlements, sem afiliado ou plataforma):
- POST /api/campaigns-native/sandbox-list, sandbox-detail (leitura);
- sandbox-create (synthetic:true, confirm:true, plano/versão exatos);
- sandbox-command (run_id, operation_id, revisão otimista, ação,
  cenário e ator quando aplicável).
Não há endpoint de enviar, aprovar público real ou executar em background.
A fila inicia **pausada**, Iniciar/Retomar só libera o botão de avanço
manual. Cada clique processa no máximo uma etapa; pausa impede avanço,
interromper cancela as etapas não consumidas e mantém recibos/pendências.
O usuário deve consultar o estado depois de uma resposta HTTP ambígua;
não se repete automaticamente o comando ou se cria uma segunda fila.
A listagem e os recibos permanecem no banco mesmo após fechar ou recarregar.
Revisão anterior ao novo plano não pode iniciar/retomar/avançar/repetir;
pode parar ou recuperar evidência de uma etapa já reservada.

## Máquina de estados e segurança
Migração isolada native-campaign-sandbox.sql, RLS e acesso público revogado;
NATIVE_CAMPAIGN_SANDBOX_ENABLED=true + piloto NATIVE_CAMPAIGN_PLANNING_ENABLED
e organização inscrita; sem DDL ou habilitação automática. Estado/receipts
não tocam campaign_history, campaign_leads, contatos ou módulos legados.
Escopo exato owner + brand nos cinco registros e chaves estrangeiras.
Statement timeout de 5 s e row_security=off: uma role que não pode ler
a evidência completa deve falhar, não ocultar recibos sob RLS.
Hash canônico do plano (versão, título, objetivo, segmentação, blocos,
estratégia); vinculado à versão aprovada. Payload não recebe telefone,
destino real, URL ou instância real; conteúdo não é propagado ao provedor.
Comandos por operation_id + fingerprint sem replay, revisão otimista,
bloqueio de corrida FOR UPDATE da fila e FOR SHARE do plano nas etapas
de reserva e aceitação. Limite por versão/organização, 1000 comandos
de avanço/reinício/preparação por fila, exceção para ações de proteção.

Reserva durável por 30 s + token exclusivo, um passo em ordem por ator
e por bloco na sequência original; nenhuma etapa posterior enquanto
leased/uncertain/failed. Aceitação falsa em uma segunda transação, depois
de revalidar estado, lease, consentimento fictício, versão e escopo. Um
índice único parcial garante um aceite por etapa; tentativa (máx. 3)
e recibo falso determinístico persistem. ACK é outra transação.
- Aceite normal: grava provedor falso e confirma a etapa.
- Perda de confirmação: o aceite já existe, etapa fica Em confirmação;
  resume somente após Consultar recibo. Não executar a próxima em caso
  de dúvida, não repetir o bloco.
- Falha sem aceite: evidência negativa explícita e persistida é a única
  condição de nova tentativa manual; depois do limite só parar ou bloquear.
- Interrupção após reserva: nenhum provedor chamado no ensaio; consulte
  novamente após expirar lease. Ausência de recibo = incerto, nunca prova
  de não aceite. Interromper preserva a pendência e cancela próximos passos.
- Pausa/stop/retirada entre reserva e aceite bloqueiam a aceitação;
  revalidação ocorre sob lock e retorna/revoga a reserva sem gastar tentativa
  se comprovadamente nenhuma chamada ocorreu. Retirada posterior não apaga
  aceites já registrados. Recuperação consulta a evidência exata e nunca
  inventa entrega. Simulação não valida cotas, relógio de agenda, canal
  oficial, cliente ou provedor; contagens são etapas e não mensagens reais.

## Testes / gates
Fixtures PostgreSQL/PGlite isoladas: perda de ACK, crash após commit do
aceite antes do ACK, replay idempotente, falha comprovada, lease expirado,
pausa e retirada intercaladas entre reserva e aceite, versão alterada,
escopo e HTTP, zero mudanças nas tabelas de campanha/recipientes legadas.
Flutter: carregamento, criação confirmada, cenários, recuperação HTTP
ambígua, reabertura, consulta, pausa e retomada em três tamanhos.
Nenhuma chamada real. Antes de qualquer integração de execução externa:
fonte confiável de consentimento real e revogação, canal autorizado,
aprovação vinculada a snapshot de destinatários, quotas globais/dia civil,
TZ configurado, persistência real de recibos e reconciliação de provedor,
processo de parada internacional, concorrência multiworker PostgreSQL
real, homologação de cada canal, segurança/opt-out e autorização específica.
