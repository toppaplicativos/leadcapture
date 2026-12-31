# R22C • Preferências de notificação e contador

A aba Preferências usa as configurações canônicas
`notification_user_preferences` (usuário e contexto admin) e os eventos ativos
em `notification_event_types`. O escopo é toda a conta admin, não a marca
selecionada: a interface informa isso antes de confirmar. O contador do sino
consulta separadamente apenas o proprietário e a marca ativos, com epoch para
descartar respostas antigas; erro ou fonte parcial não vira zero inventado.

O piloto de edição fica desativado por padrão (`NATIVE_NOTIFICATION_PREFERENCES_ENABLED`);
requer adesão da conta e marca ativa pertencente ao proprietário. O lote de no
máximo 80 eventos exige confirmação explícita, escopo, revisão, controles
suportados e protege eventos obrigatórios; transação e lock serializam mudanças.
Não altera preferências silenciosas ou e-mail ocultas. O Flutter permite descartar
o rascunho, evita perda silenciosa na navegação/mudança de marca, consulta
o estado confirmado se perder a resposta e não reenvia automaticamente.

Dispositivos: apenas contagem agregada, nunca os tokens/endpoints. Registro
nativo e push continuam desativados. O legado `/api/push/subscribe` usa conflito
por endpoint e pode sobrescrever proprietário/organização; `sendToUser` não
filtra marca e a rota de chave pública pode gerar credenciais. Antes de cadastrar
um dispositivo é necessário corrigir isolamento, propriedade, revogação,
rotação, consentimento e fanout, testar logout/troca de marca, Safari/PWA e
aparelhos físicos Android/iOS. Não chamar essas rotas durante QA.

QA local: 222 testes Flutter, 175 Node/PGlite/HTTP. Chromium nos três tamanhos
verificou confirmação explícita do escopo de conta, evento obrigatório protegido,
um único lote de escrita e consulta do contador ao entrar no workspace. Dados e
rede sintéticos; nenhuma inscrição de dispositivo, push ou alteração em produção.
