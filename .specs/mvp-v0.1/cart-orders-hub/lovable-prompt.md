---
owner: product
spec: C07
artifact: lovable-prompt
---

# Cart and orders React design prompt

Paste everything below the line into Lovable. Criterion mapping, product decisions and Flutter translation notes are in the [source handoff](react-source-handoff.md).

---

Build an exportable React + TypeScript prototype that redesigns the customer **Cart** screen of **Dobar**, a bar and restaurant ordering app in Belo Horizonte, Brazil. The screen must also show the customer's current and past orders.

## CONTEXT

Customers check in at a venue, add items from its menu, pay, then follow the order until it is delivered. The same Cart screen opens from two places, and today it behaves identically in both, which is the problem:

1. **From a venue menu** (`/carrinho?origem=cardapio`): the customer just added items and wants to review and pay. Pushed screen with a back button and no bottom navigation.
2. **From the bottom navigation tab** (`/carrinho`): the customer left the menu, went Home, and tapped the cart icon. They may have items waiting, an order being prepared, only past orders, or nothing. Today this often shows an empty or blocked screen.

Design one screen with two modes that share the same components:

- **Focused mode** (from the menu): the cart is the whole story.
- **Hub mode** (from the tab): depends on check-in.
  - **Checked in:** active order, unpaid order, cart, recent orders, in that order.
  - **Not checked in:** only the last three orders and "Ver todos". No cart, checkout bar or hero card. Unpaid orders have expired with the check-in and do not appear anywhere.

Home, menu, check-in, checkout, the order tracking page and the full order history page already exist. Represent them only as simple labeled placeholder destinations; do not redesign them. The one addition outside this screen is the "switch venue" bottom sheet (section 8), shown over a minimal placeholder menu.

## OVERALL VIBE

Industrial Modern nightlife: confident, compact, premium, easy to read in a dark bar with one hand.

- Gold `#FFDE59` for primary actions, the active stage and selection. Text on gold is always `#0A0A0A`.
- Dark theme: page `#0A0A0A`, cards `#121212`, borders and raised surfaces `#2C2C2C`, secondary text `#B0B0B0`.
- Light theme: page `#FFFFFF`, cards `#FFFFFF` with a 1px `#E2DDD6` border, primary text `#0A0A0A`, secondary text `#6B6B7B`. Never use gold for text on light surfaces; prices are near-black there and gold in dark.
- Green `#00B37E` for ready, `#00875A` for delivered, semantic red for errors, cancellation and destructive actions.
- Lucide icons only. Cards use 16–20px radius, pills are fully rounded, shadows are subtle. No decorative gradients, no glass effect on lists.
- Express all of this as semantic CSS tokens, not colors inside components.

## PAGE STRUCTURE

### 1. Header

- Focused mode: back button, title "Seu Carrinho", venue name and item count below ("Bar do João · 3 itens"), theme toggle.
- Hub mode: no back button, title "Carrinho e pedidos", theme toggle. Below the title, a check-in line: `MapPin` + "Você está no Bar do João · Mesa 12". Omit the table when it is unknown. Without a check-in, omit this line and use the title "Seus pedidos".

### 2. Active order card (the hero of hub mode)

In hub mode, shown only when checked in and a paid order is in progress, or has just finished and has not been opened yet. The whole card is one tappable target that opens order tracking.

- Venue name, "Pedido #1042", and time since ordering ("há 12 min").
- Status as the largest text, with icon and supporting line.
- A slim 4-segment progress bar: Pedido feito, Em preparo, Pronto, Entregue. Completed segments are solid gold, the current one is highlighted, future ones are muted.
- One-line item summary ("2× Chopp Pilsen, 1× Porção de fritas +2") and total.
- Connection hint: a small dot with "Ao vivo" when connected, or "Atualização automática" when it is being refreshed periodically. Losing the live connection is not an error.
- A count badge when there are unseen status updates.
- Clear affordance: "Acompanhar pedido" with `ChevronRight`.

Statuses and exact copy:

| Status | Label | Supporting line | Segment |
|---|---|---|---|
| pending (paid) | Aguardando confirmação | O bar já recebeu seu pedido. | 1 |
| confirmed | Confirmado | Seu pedido foi confirmado | 1 |
| preparing | Em preparo | Seu pedido está sendo preparado | 2 |
| ready | Pronto! | Vá até o balcão ou aguarde o garçom. | 3, green |
| completed | Entregue | Seu pedido foi entregue. Aproveite! | 4, dark green |
| cancelled | Cancelado | Seu pedido foi cancelado | no progress bar, red accent |

If more than one order is in progress, show the newest as the hero card and the others as compact rows under "Outros pedidos em andamento". Only the hero card shows the live hint.

In **focused mode**, replace this card with a single-line strip under the header ("Pedido #1042 · Em preparo" + chevron) so it never competes with paying.

### 3. Unpaid order card

Shown when the latest checkout was created but not paid. It requires an active check-in at that order's venue: when the check-in ends, the unpaid order expires and disappears from both modes, with no "expired" message. It is visually different from the active order: outlined, `CreditCard` icon, no progress bar.

- "Você tem um pedido aguardando pagamento."
- Item summary, total, and the primary button "Continuar pagamento", which opens checkout.
- It replaces the cart section in both modes. Active and recent orders stay visible in hub mode.

### 4. Cart section

A cart only ever holds items from one venue. In hub mode it appears only when checked in; title the section "Carrinho" with the venue name.

- Item card: 64–80px thumbnail with a fallback icon, name, unit price, − / quantity / + controls, and remove. Decreasing from 1 removes the item.
- "Adicionar mais itens" returns to that venue's menu.
- Collapsed row "Cupom" that expands to a code field and "Aplicar". Show default, validating, applied and invalid-code examples.
- Active promotions as compact toggles, hidden when there are none.
- Collapsed row "Notas para Cozinha / Bar" with a two-line field and the hint "Alergias, gelo extra...".
- Inline notices above the items when something changed: "O preço de um item mudou. Confira o novo total.", "Um item não está mais disponível.", and "Não foi possível atualizar o carrinho." with "Tentar Novamente".

**Checkout bar**, pinned to the bottom and always reachable: total in large type, a tap to expand subtotal, discount and cashback, and the primary button "Ir para pagamento". Keep it compact. While totals are being refreshed the button shows "Atualizando..." and is disabled. In hub mode it sits directly above the bottom navigation and must not cover the center check-in button or the last item in the list.

Cart and check-in combinations:

- **Checked in at the cart's venue:** full editable cart and checkout bar.
- **Not checked in, hub mode:** the cart is not shown at all. Its items are kept and reappear after check-in.
- **Check-in expired, focused mode:** a compact read-only summary with "Faça check-in neste estabelecimento antes de fazer um pedido." and the button "Fazer check-in". No checkout bar.
- **Checked in somewhere else** (the customer left items in one venue, then checked in at another): a compact read-only summary without a checkout bar, naming both venues: "Estes itens são do Bar do João. Você está no Boteco da Praça." Actions: "Fazer check-in no Bar do João" and "Ver cardápio do Boteco da Praça". The items stay until the customer confirms the switch in section 8.
- **Checked in, empty cart:** a small inline prompt, not a full-page empty state: "Seu carrinho está vazio" with "Ver Cardápio".

### 5. Recent orders (hub mode only)

Title "Pedidos recentes", with "Ver todos" opening the existing full history. Show up to 3, newest first, across all venues.

- **Checked in:** exclude orders already shown above.
- **Not checked in:** this is the only section on the page, and it holds the last three paid or cancelled orders. A paid order in progress is a normal row with its current status pill, and still opens tracking.

- Row: venue name, localized date and time, item summary, total, status pill. Tapping opens that order.
- If the venue name is missing, lead with "Pedido #1042". Never invent a name.
- Status pills: the labels from the status table, including Entregue and Cancelado. Unpaid orders are never listed here; the only place one appears is the card in section 3.

### 6. Full empty state (hub mode)

When not checked in and there are no orders, or when checked in and there is also no cart: "Nenhum pedido ainda", "Faça seu primeiro pedido em um bar perto de você!", primary "Fazer check-in", secondary "Encontrar bares". If checked in, the primary action becomes "Ver Cardápio".

### 7. Bottom navigation (hub mode context only)

Reproduce the existing bar as context, without redesigning it: black bar with Home, Find, a raised gold center check-in button, Cart (selected, gold) and Profile. The cart icon keeps its item count badge when checked in, and hides it when not, since the tab does not show the cart then.

### 8. Switch venue bottom sheet (over the menu)

Shown when the customer taps + on an item while the cart holds items from another venue. Nothing changes until they choose.

- Icon `ShoppingCart`, title "Esvaziar o carrinho?".
- Body naming both venues and the new item: "Seu carrinho tem 3 itens do Bar do João. Para adicionar Chopp Pilsen, do Boteco da Praça, vamos esvaziar o carrinho atual."
- Primary button "Esvaziar e adicionar": the old items are removed and the new item becomes the only one in the cart.
- Secondary button "Manter carrinho atual": closes the sheet with the cart unchanged and the new item not added. Swiping down, tapping outside, Escape and back do the same.
- Do not show it for an empty cart or an item from the same venue.
- Trap focus while open and return it to the tapped + button on close. On desktop, keep it as a centered sheet of at most 480px.

## INTERACTIONS

- The Cart tab always opens, with or without a check-in, and never redirects to check-in. Without one it shows only the last three orders and "Ver todos".
- Cart and orders load independently. Each has its own skeleton and its own retry; one failing never hides the other.
- Pull to refresh in hub mode, plus a visible refresh control for desktop and keyboard users.
- Updates never move the page under the customer's finger or reset scroll position. Opening an order and returning keeps the scroll position.
- When the active order finishes, it stays as the hero until opened, then moves to recent orders.
- Removing an item offers a short "Desfazer".
- Mobile first at 390px, working from 320px. On tablet and desktop use a centered column of at most 600px. Do not stretch cards.
- Touch targets of at least 44px, visible focus, real buttons and headings, and text scaling to 200% without clipping. Long venue and item names truncate or wrap cleanly.
- Status is never conveyed by color alone. Status changes are announced politely to screen readers; the progress bar has a text equivalent such as "Etapa 2 de 4, Em preparo".

## ANIMATIONS

- Status change: short crossfade and progress fill, 300–500ms.
- One gentle pulse on the current segment. One brief highlight when an order becomes ready; no confetti here, since the tracking page already has it.
- Expanding rows and the checkout summary: 200–300ms.
- With reduced motion, apply every change instantly and remove the pulse.

## TECHNICAL NOTE

- Runnable React + TypeScript with separate components: `CartHubPage`, `CheckinContextLine`, `ActiveOrderCard`, `ActiveOrderStrip`, `UnpaidOrderCard`, `CartSection`, `CartItemRow`, `CheckoutBar`, `RecentOrders`, `OrderRow`, `HubEmptyState`, `SwitchVenueSheet`. The page takes a `mode: 'focused' | 'hub'` prop; do not build two pages.
- Typed deterministic fixtures with synthetic venues and items. Keep mock state outside presentational components. No APIs, real payments or stored personal data, and do not claim any backend integration.
- Dictionaries for Brazilian Portuguese (default), English and Spanish, with no copy hardcoded in components. Currency is always BRL, formatted as `R$ 48,90`.
- Put the scenario switcher on a separate `/prototipo` route, never on the customer screen. It must select mode, theme, language, reduced motion and each scenario below.
- Scenarios:
  1. Focused, full cart
  2. Focused, full cart with an active order strip
  3. Focused, unpaid order
  4. Hub, checked in, active order with empty cart
  5. Hub, active order with a cart in progress
  6. Hub, two active orders
  7. Hub, each of the six statuses, live and periodically refreshed, with and without unseen updates
  8. Hub, unpaid order with recent orders
  9. Hub, not checked in: three past orders; one of the three in progress; items waiting in a hidden cart; an expired unpaid order that must not appear
  10. Hub, checked in at a different venue from the cart
  11. Hub, checked in with an empty cart and recent orders
  12. Hub, only past orders, including delivered, cancelled and missing venue name
  13. Hub, nothing at all, checked in and not checked in
  14. Loading everything; cart failed with orders loaded; orders failed with cart loaded; offline
  15. Cart with changed price, unavailable item, invalid coupon and totals refreshing
  16. Long names, 12 items, 200% text, 320px width
  17. Menu, switch venue sheet: confirm, keep the cart, dismiss, long venue and item names
- README with run and build commands, component list, scenario list and asset sources.
