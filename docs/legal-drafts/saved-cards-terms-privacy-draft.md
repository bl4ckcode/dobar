# DRAFT — saved cards: Terms of Use and Privacy Policy additions

**Status: draft for lawyer review. Not published. Not legal advice.**
The live files in `be/app/static/legal/` are untouched. Once reviewed, add the
sections below to the PT/EN/ES versions of both documents and bump
`CARD_CONSENT_VERSION` (backend) and `cardConsentVersion` (app) if the consent
text shown in the sheet changes.

Facts the text relies on (verify they stay true):
- Cards are saved only with an unticked opt-in, per venue, at Mercado Pago.
- Mercado Pago stores the card in the **venue's** Mercado Pago account.
- Dobar keeps brand, last 4 digits, expiry, the venue, the provider's customer/card ids,
  the consent text version and the consent timestamp. Never the card number or CVV.
- The CVV is asked on every payment (Mercado Pago does not store it).
- Removing a card in the app deletes it at Mercado Pago. If the venue disconnected
  its Mercado Pago account, Dobar removes its own record and cannot reach the provider copy.

## Termos de Uso — nova seção "Cartões salvos" (PT)

Ao pagar com cartão em um estabelecimento que utiliza o Mercado Pago, você pode,
opcionalmente, autorizar que o cartão seja salvo para novas compras **naquele
estabelecimento**. O cartão é armazenado pelo Mercado Pago na conta do
estabelecimento; a Dobar não armazena o número completo do cartão nem o código de
segurança (CVV), que será solicitado a cada pagamento. Cartões salvos em um
estabelecimento não podem ser usados em outro. Você pode remover o cartão a
qualquer momento em Formas de pagamento; a remoção também apaga o cartão no
Mercado Pago, exceto se a conta do estabelecimento não estiver mais conectada ou autorizada;
nesse caso, apenas o registro da Dobar é removido. O uso do cartão pelo Mercado Pago é regido pelos termos do Mercado Pago.

## Política de Privacidade — nova seção "Cartões salvos" (PT)

- **Dados tratados pela Dobar:** bandeira, últimos 4 dígitos, validade, identificação do
  estabelecimento, identificadores do cliente e do cartão no Mercado Pago, data/hora do
  consentimento e versão do texto aceito.
- **Dados tratados pelo Mercado Pago (operador/controlador independente):** número do cartão e
  demais dados necessários ao pagamento, conforme a política do Mercado Pago.
- **Finalidade:** permitir novas compras sem digitar o cartão novamente no mesmo estabelecimento.
- **Base legal:** consentimento (LGPD, art. 7º, I), dado de forma livre e específica, e revogável.
- **Retenção:** até você remover o cartão ou excluir sua conta; o registro de consentimento é
  mantido pelo prazo necessário para comprovar a conformidade legal.
- **Seus direitos:** revogar o consentimento e excluir o cartão a qualquer momento no app
  (Formas de pagamento), além dos direitos do art. 18 da LGPD pelo contato do encarregado (DPO).

## Terms of Use — "Saved cards" (EN)

When you pay by card at a venue that uses Mercado Pago, you may optionally allow the
card to be saved for future purchases **at that venue**. Mercado Pago stores the card
in the venue's account; Dobar does not store your full card number or security code
(CVV), which is requested on every payment. A card saved at one venue cannot be used at
another. You can remove a card at any time under Payment methods; removal also deletes
it at Mercado Pago, unless the venue's Mercado Pago account is no longer connected or
authorized, in which case only Dobar's record is removed. Mercado Pago's own terms govern its handling of the card.

## Privacy Policy — "Saved cards" (EN)

- **Data Dobar processes:** brand, last 4 digits, expiry, venue, the provider's customer and
  card identifiers, consent timestamp and the version of the text accepted.
- **Data Mercado Pago processes:** card number and payment data, under Mercado Pago's policy.
- **Purpose:** let you pay again at the same venue without retyping the card.
- **Legal basis:** consent (LGPD art. 7, I): free, specific, withdrawable.
- **Retention:** until you remove the card or delete your account; the consent record is kept as long as needed to prove compliance.
- **Your rights:** withdraw consent and delete the card at any time in the app, plus LGPD art. 18 rights via the data protection officer.

## Existing text to correct while reviewing

`PRIVACY_POLICY_EN.md` line 12 says "Dobar only stores encrypted tokens to facilitate future
purchases" and names Pagar.me/Stripe; the terms (section 3) also name Pagar.me. Pagar.me is no
longer an option; update provider names to Mercado Pago.

## Open questions for the lawyer / Mercado Pago

1. Roles under LGPD: is Mercado Pago controller or operator for cards stored in a venue's account?
2. Is Dobar's marketplace role (collecting `application_fee`) affected by the venue holding the saved card?
3. Wording for the case where a venue disconnects its account while cards are saved.
