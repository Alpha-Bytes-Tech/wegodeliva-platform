# 0015. The customer approves a prescription's price before it is placed

Date: 2026-12-28 · Status: Accepted (owner decision, 2026-12-28)

## Context
Spec 04 lets the pharmacy's price move a prescription order from `awaiting_review` straight to `placed`. For a pay-on-delivery or wallet order, the customer would then get a delivery, or a wallet debit, at a price they never saw. Spec 13 has a 60-minute review timeout but no rule for how long a priced order waits.

## Decision
- **Sending:** the customer sends 1–3 prescription files (photos or PDFs in the private `prescriptions/` folder) to an open pharmacy. Items from the store are optional, and prescription-only items are allowed here. The order waits in `awaiting_review` with no payment method. Nothing is charged and no stock is taken.
- **Pricing:** the pharmacy prices the order line by line, using its own products or named items. Products keep their VAT treatment; named items are exempt, since medicines are VAT-exempt in Nigeria. Store fees and the delivery fee quoted when the prescription was sent are added. The order moves to `awaiting_payment`, recording when it was priced.
- **Approving:** the customer always reviews the price, then approves it and chooses how to pay. Stock is taken at this point.
  - **Wallet:** debited at once, and the order is placed.
  - **Pay on delivery:** placed at once.
  - **Card, transfer or USSD:** the order waits for the existing payment flow and is placed once payment is verified.
- **Declining:** the customer declines by cancelling. The pharmacy declines with its usual reject action.
- **Timeouts:**
  - an unpriced prescription is cancelled 60 minutes after it was sent (`PRESCRIPTION_REVIEW_TIMEOUT_MINUTES`);
  - a priced order that isn't approved, or approved but not paid, is cancelled 60 minutes after pricing (`PRESCRIPTION_APPROVE_WINDOW_MINUTES`), instead of the 15-minute payment timeout.
- The spec's `awaiting_review → placed` transition stays in the state machine table, but nothing uses it.

## Consequences
- `orders.payment_method` is nullable: it is empty until a prescription's price is approved.
- New `order_attachments` table; `orders.reviewed_at` and `orders.pharmacy_note` columns.
- The pharmacy can see a priced order while it waits for the customer. Other unpaid orders stay hidden from stores.
- Coupons and tips are not offered on prescription orders yet.
