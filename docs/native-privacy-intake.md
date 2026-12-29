# Central de privacidade e intake de pedidos (R30)

A página pública Flutter /privacidade funciona sem instalação e sem sessão,
linka a política, os termos e as orientações de integrações já publicados e
apresenta o canal de contato publicado. /privacidade/solicitacoes autentica
a conta, sem depender de marca ativa, plano pago ou entitlement de ferramenta.
Há atalho a partir das configurações da conta.

- Fluxo de **registro de solicitação de exclusão** da conta de organização,
  não de exclusão imediata. Só disponível com `NATIVE_PRIVACY_INTAKE_ENABLED`
  e opt-in individual em `native_privacy_pilot_users`. Cada titular acessa
  apenas os próprios protocolos. O papel e a conta canônica ativos são
  conferidos no banco, sem confiar em parâmetros de usuário/marca no corpo.
  Credenciais de estoque/afiliado e sessão Radar restrita não dão acesso.
- Reautenticação por senha atual (bcrypt), frase explícita, 4 verificações
  por intervalo de 15 minutos, uma solicitação aberta por conta. Registro
  atômico, idempotência por operação, marcador local contém somente ID.
  Consulta e retire recuperam operação ou impedem gravação tardia.
- Estados reais: recebida, em análise, retirada. Uma conta pode retirar
  a solicitação com senha/revisão enquanto estiver aberta. Nenhuma resposta
  simula exclusão concluída. Endpoint de fila e reconhecimento reservado
  a principal plataforma com is_super_admin canônico; nenhum endpoint de
  execução/apagamento. A fila expõe somente identificadores e estado
  necessário à equipe autorizada, não inclui senha, e-mail ou credenciais.
- Testes locais PGlite com senha aleatória de fixture, Flutter e Chromium,
  recuperação de ACK, retirada, escopo, sem marca, rate e fila. Nenhuma
  conta, dado ou pagamento real alterado. Migração não aplicada, sem deploy.

## Antes de produção e lojas (gate ainda aberto)

Esta entrega resolve a entrada e o acompanhamento, **não** a eliminação
integral nem a conformidade de publicação. A organização deve definir quem
processa os pedidos, prazo, retenções legais aplicáveis, privacidade e
comunicação ao titular. Implementar inventário de dados, revogação de todos
os tokens/sessões e integrações, tratamento de titulares adicionais,
organizações/equipe, backups, ativos, conversas e dados pessoais conforme
regras de retenção; revisar dependências e referências, criar relatório de
evidência, verificar a exclusão com dados QA e procedimento de backup.
Não ativar intake se ninguém estiver responsável pelo processamento.
O endpoint externo público deve estar publicado e funcional, com caminho
para usuários sem acesso ao app e suporte a outros papéis. A política legada
de Meta não comprova exclusão da conta; corrigir/validar o texto e o canal
de suporte antes da submissão.

Orientações oficiais verificadas em 29/12/2026:
[Google Play — pedidos de exclusão de conta e dados](https://support.google.com/googleplay/android-developer/answer/13327111),
[Apple — iniciar exclusão da conta no app](https://developer.apple.com/help/app-review/guideline-reference/5-1-1-account-deletion/).
Ambas exigem caminho acessível quando há criação de conta; a Google também
exige um caminho web. A operação de exclusão e as declarações de privacidade
devem ser verificadas antes da publicação.
