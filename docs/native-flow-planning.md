# R25 — Fluxos: grafo visual e laboratório de percursos

/fluxos consulta `flow_automations` e histórico de execuções por proprietário
e marca exatos. Não inclui linhas legadas sem marca. Projetamos até 80 nós,
160 conexões e 50 execuções sem configuração, contato, contexto, payload,
outputs ou logs. A visão é estrutural; não promete execução ou paridade de
todos os subtipos do motor legado.

O laboratório independente permite criar/editar/arquivar/restaurar desenhos
com até 40 blocos e 80 conexões. Gatilhos, ações planejadas, condições
estáticas, espera, coleta, atraso e encerramento seguem nomes do catálogo
canônico. Inserção após uma saída principal, conexões main/yes/no, remoção,
configuração de cada nó, ciclo bloqueado, rascunho incompleto permitido.
Validação de completude reutiliza `validateFlowGraph` e `graphHasCycle` com
regras adicionais de alcance, saídas e unicidade. Desktop: lista, grafo
pan/zoom/ajustar, inspector; tablet: grafo e inspector adaptados; celular:
ordem topológica em cards com ramos e editor em painel. Simulação apresenta
traço destacado, resultado e cenários de score, valor, tags, status, cidade,
pagamento, espera e confirmação fictícia. Usa `resolveNextConnections` e
semântica estática dos subtipos suportados, **sem avaliar expressões**, sem
aplicar ações, sem alterar o cenário após ação planejada, sem ler cliente,
produto ou pedido real. Não executa o FlowExecutor, sessões ou scheduler.
Não simula IA, webhook, envio, estado dinâmico ou conteúdo de mídia.

`native_flow_plans` não equivale a `flow_automations` publicado. RLS, sem
grants públicos e opt-in de marca; `NATIVE_FLOW_PLANNING_ENABLED` default
desativado. Revisão otimista, ID estável, recibo atômico por operação, conflito
de fingerprint e readback após resposta perdida; sem reenvio automático.

QA: 237 Flutter + 186 PGlite/Node/HTTP, suíte focada repetida após ajustes de
layout. Chromium PC/tablet/mobile: grafo, alterar score de 70 para 80, cenário
75 segue ramo Não para fim alternativo, ACK perdido recuperado em uma única
gravação. Suíte testa ciclo, ramos, espera, arquitetura inerte e ausência de
rotas de publicação/execução. Sem banco real, envio, ativação ou produção.
Antes da ativação: homologar sessões multi-turno, dedup/ACK, pausa, recuperação
durável, consentimento, instâncias e identidade por marca; a simulação
estática não é essa homologação.
