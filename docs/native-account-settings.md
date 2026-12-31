# Conta e marcas no Flutter (R28)
A rota /configuracoes utiliza `/api/account-settings-native`, sem reutilizar
o PUT de perfil do legado que permite mudar o e-mail sem confirmação.
A sessão de propriedade da organização e a marca explicitamente selecionada
são verificadas a cada operação. Staff, afiliados, conta de plataforma/superadmin,
marca inativa e manutenção são excluídos.

- Perfil da organização: nome e telefone opcionais conforme validação, revisão
  otimista; o e-mail permanece somente leitura. Mudança vale para todas as
  marcas, com confirmação visível. Em perda de resposta, consultar estado
  novamente; conflito exige atualização antes de editar.
- Marcas: lista de propriedade, status, padrão, contexto ativo e links para
  identidade/loja, recursos e avisos. A troca usa a API existente de ativação.
  Renomear/criar/excluir marca, mudança de e-mail confirmada e exclusão de conta
  ainda precisam de fluxos próprios; não oferecer ações prematuras.
- Senha: somente via opt-in `NATIVE_ACCOUNT_SETTINGS_ENABLED=true` e linha
  `native_account_settings_pilot_users.enabled`. Migração explícita em QA com
  auditoria de RLS e grants; sem leitura do hash no endpoint de perfil.
  Senha atual verifica bcrypt, nova senha ≥12 caracteres e ≤72 bytes, rate
  de 4 verificações de bcrypt/15min. Apenas operação confirmada altera hash e
  escreve recibo atômico; consulta e encerramento seguro (retire) impedem
  execução tardia. Marcador cliente guarda apenas ID de operação por conta,
  sem senha. Perda de ACK exige consulta/encerramento, jamais novo envio cego.
- A alteração confirmada encerra a sessão Flutter atual; o Radar dedicado
  verifica fingerprint de senha e deixa de aceitar o token. **Outras sessões
  legadas podem permanecer válidas até expirar**. Antes de implantação,
  implementar revogação geral e trilha de segurança apropriada, verificar o
  comportamento do legado concorrente e não registrar payloads de senha,
  headers/tokens ou parâmetros SQL. Revisar acessos existentes à tabela users.
- UI mobile/tablet em abas, PC painel lateral, skeleton, confirmação e
  recuperação de recibos. Testes PGlite com credenciais aleatórias de fixture,
  Flutter e Chromium com dados fictícios. Nenhuma conta real alterada,
  nenhuma migração/deploy real. O piloto não disponibiliza exclusão de conta;
  isso permanece obrigatório antes da publicação nas lojas.
