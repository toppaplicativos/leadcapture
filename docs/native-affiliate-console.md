# R26 — Console de afiliados e revisão interna

/afiliados reúne rede, programas, candidaturas, vendas/comissões e repasses.
Consultas exatas de proprietário/marca, sem bootstrap/seed do programa.
Programas mostram tipo/valor de comissão, atribuição, prazo, visibilidade,
ofertas, onboarding e treinamentos. Rede mostra indicadores registrados e
inscrições confirmadas no escopo. Candidaturas projetam identidade somente
a partir de vínculos compatíveis de credencial/usuário/afiliado. Não são
expostos e-mail, telefone, documentos, Pix, tokens, HTML privado, credenciais,
conteúdo de treinamento ou dados do cliente.

Totais de venda/comissão/repasse em centavos inteiros de DECIMAL, sem
arredondamento flutuante. R$ segue a apresentação do sistema legado (moeda
não gravada por lançamento). Join de afiliado e programa exige proprietário
e marca exatos; registros sem vínculo são excluídos e contados explicitamente.
A venda consulta apenas pedido canônico do mesmo proprietário/marca. Estado
marcado pago, cancelamento/estorno, vínculo ausente e evidência desconhecida
são distintos; não são comprovação de liquidação, saldo disponível, pagamento
de comissão ou direito a repasse. Divergências sinalizam revisão, nunca
aprovação automática ou cancelamento. Histórico de repasse destaca status/data
inconsistentes e não carrega dados bancários.

O piloto permite anotar **somente revisão interna** de uma candidatura ou
venda: revisar, pedir evidência, pronto para revisão, aguardar. A tabela
`native_affiliate_review_notes` não aciona as operações legadas (candidatura
aprovada pode emitir evento e enviar e-mail; comissão aprovada emite evento
financeiro). Opt-in exato da marca, RLS e sem grants públicos,
`NATIVE_AFFILIATE_REVIEW_ENABLED` desligado por padrão. Revisão otimista, hash
do estado de origem vigente, anotação marcada desatualizada se estado mudar,
recibo atômico e readback em caso de perda da resposta. Nenhuma rota de
aprovação, saque, repasse, convite, publicação ou IA.

QA: 242 Flutter + 190 Node/PGlite/HTTP. Chromium nos três tamanhos confirmou
rede, programa, candidatura, vendas divergentes, repasses, perda de ACK e
recuperação de uma anotação sem duplicata. Dados QA; sem pagamento,
aprovação, mensagem, deploy ou leitura de clientes reais.
