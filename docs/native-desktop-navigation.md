# R35 — Navegação lateral permanente no desktop

Pedido de Bruna: nas telas internas do LeadCapture, manter sempre a
navegação lateral, sem transformar o painel de trabalho em uma lista extra.
A barra pertence ao frame compartilhado; não é recriada em cada cabeçalho.

- **Recolhido:** 68 px, somente ícones, alvo clicável, indicação da ferramenta
  ativa, tooltip acessível e botão para todas as ferramentas.
- **Expandido:** 244 px, catálogo agrupado por área, com destaque e
  revelação da ferramenta ativa. Rotas ainda não migradas indicam abertura
  no web; continuam exigindo confirmação antes de sair do aplicativo.
- **Conversacional:** 244 px, busca local por nome/intenções simples em
  português, atalhos e acesso ao Assistente real. Digitar na navegação não
  chama modelo, não consome créditos, não envia mensagens e não executa
  operações. A pessoa escolhe o destino encontrado.
- Preferência única e persistida na instalação, compatível com os valores
  anteriores `agentic` e `icons`; adiciona `expanded`. A troca de modo não
  recria os controladores da página nem perde filtros, detalhes ou rascunhos.
  Controles podem mudar de aparência durante uma escrita, mas navegação
  continua bloqueada conforme o fluxo da página.
- Desktop a partir de 1160 px, com conteúdo redimensionável. No Assistente
  em espaços mais estreitos, histórico permanece acessível no cabeçalho e
  conversa/área de trabalho alternam sem sobreposição. CRM evita duas
  colunas quando a área disponível fica estreita. Página pública, login,
  vitrine, rastreamento e central pública de privacidade não recebem menu.
- A solicitação autenticada de privacidade passou a utilizar o mesmo frame,
  verificando a organização ativa sem ativar outra por conta própria.
  Sem acesso confirmado, a barra continua visível, mas não apresenta links
  não autorizados. Sessão exclusiva Radar não pode usar o menu para sair de
  seu escopo. Páginas de sessão expirada/login mantêm seus bloqueios.
- Todos os destinos respeitam catálogo, permissões e guardas de cada página.
  Não há alterações no backend, no cadastro, no motor de campanha ou
  automação, na base de produção, nem novas dependências.

Validação: testes de persistência, seleção local, organização e permissões,
preservação do rascunho do Assistente e do CRM, travessia de Campanhas,
Automações e Privacidade nos desktops 1160×768 e 1440×900, e ausência
da barra em 390×844/820×1180. Homologação local, sem deploy.
