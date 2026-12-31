# R24 — Console de automações e laboratório de regras

A página /automacoes consulta, sem executar, regras compostas de
`automation_definitions`, modelos globais ativos de `automation_catalog` com
estado exato em `brand_automations`, e histórico de ambas as famílias.
Cada consulta exige proprietário, organização explícita e ativa, plano e
módulo; transação somente leitura, nenhuma inicialização/seed do catálogo
ou import do scheduler, runner, socket ou provedor. Valores ausentes
permanecem desconhecidos. Catálogo sem estado nesta organização não é
tratado como pausado. Até 50 regras por página e 50 execuções recentes;
sem destinatários, identificador de pessoa, resultado, erro bruto ou config
privada.

O simulador consulta até 100 regras do evento Instagram do mesmo escopo
e aplica funções puras de `automationMatchLogic.ts`: normalização/keywords,
ordem de prioridade/especificidade, escolha por superfície (Direct/comentário),
e limites por ator/hora/dia, cooldown e janela. Os contadores e a mensagem
são fictícios e não persistidos. O resultado informa o fuso da avaliação
do motor e o instante UTC. Regra vencedora bloqueada por limite não
promove outra da mesma superfície, espelhando a seleção antes da execução.
O simulador não verifica pausa global, modo real de despacho, catálogo de
fallback, conta de canal, consentimento ou disponibilidade do provedor.
Não oferece ações de ativação, pausa, envio, edição ou execução manual.

QA: 232 Flutter + 182 Node/PGlite/HTTP. Chromium nos três tamanhos comprovou
histórico, catálogo e simulação com quatro regras fictícias (cooldown,
conflito de prioridade, passagem hipotética em outra superfície e regra
inativa). Sem execução, envio, chamada de IA, banco ou publicação real.
Para migrar criação/ativação: dependências do catálogo, controle de
consentimento e identidade/escopo de canal, segurança das configs,
revisão humana, fila/recibo e homologação de interrupção do runner.
