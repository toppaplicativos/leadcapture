# Radar independente: autenticação restrita (R27)

O piloto de captura R17/R18 já funcionava com a API legada indisponível, mas
dependia de uma sessão existente. A R27 oferece login novo pelo próprio handler
Edge, apenas para proprietários de organizações e marcas previamente autorizados.
Não é alternativa de autenticação geral nem substituição de todos os serviços VPS.

- `RADAR_AUTH_ENABLED` no Edge e `RADAR_PILOT_LOGIN=true` no build são opt-ins;
  o fluxo padrão permanece inalterado. Exclusivamente ambiente de homologação.
- Aplicar `docs/migrations/native-radar-auth.sql` após a migração Radar e validação
  de esquema. Auditoria DBA obrigatória: SECURITY DEFINER, donos e grants mínimos,
  search_path, RLS, ausência de SELECT em password_hash para a role Edge e
  isolamento entre organizações. Não registrar parâmetros SQL, corpos de login,
  tokens nem senhas. Usar TLS verificado e revisar retenção dos logs do provedor.
- A função valida hash bcrypt cost 12 existente ($2a/$2b); outros formatos são
  recusados. Limite 72 bytes UTF-8, comparação fictícia para usuário inexistente,
  rate limit por HMAC de e-mail e global (5/60 por quinze minutos). Não cria,
  altera ou importa credenciais, nem libera organizações automaticamente.
- Segredo `RADAR_SESSION_SECRET` forte e exclusivo, separado dos tokens
  legados, tickets e worker. A chave de rate HMAC usa domínio próprio sob
  a chave de sessão (prefixo radar-login-rate). Revisar rotação e revogação
  antes de disponibilizar. Sessão até 8h, cinco simultâneas; registro de sessão
  verifica acesso ativo, marca, plano e fingerprint de senha. Desabilitação ou
  troca de senha invalida sessões observadas. Token tem issuer/audience/scope
  exclusivos para Radar e não deve ser aceito pela API legada.
- Sessão Flutter em armazenamento separado; somente /busca; sair revoga no
  servidor e limpa localmente, alerta se revogação não confirmada. Não encaminha
  token a outras ferramentas. Nenhum fallback silencioso à VPS.
- Teste local real do handler + PostgreSQL PGlite com pgcrypto, role mínima,
  duas marcas, autenticação UTF-8, rate, escopo, revogação e captura de CRM.
  Chromium 390×844, 820×1180, 1440×900: login novo, busca e seleção, seis leads
  fictícios por viewport, recibo, recarga sem duplicar, saída revogada, zero
  chamadas à API legada 503. Cache de 14–15 recursos do shell, zero API/autenticação.
  O mapa externo não foi carregado (rede externa bloqueada); lista funcionou.
- Antes da homologação cloud: revisar integração de runtime Deno, migrações,
  logs, custo/quota/termos do provedor real, autenticação de usuário de QA,
  revogação efetiva, RLS e dispositivos físicos. Nenhum deploy, chamada real,
  cobrança ou alteração em conta real realizada. O desligamento da VPS continua
  condicionado à validação dos demais serviços.
