"""Per-venue Mercado Pago saved cards with recorded LGPD consent

Revision ID: dob_99_saved_cards_per_venue
Revises: dob_98_venue_payment_accounts
Create Date: 2026-12-19 00:00:00.000000

Additive only: nullable columns on payment_cards, existing rows keep working.
Rows without provider are legacy Pagar.me cards. Mercado Pago cards live in the
venue's own account, so each row is tied to one venue (bar_id) and to the buyer's
customer there (provider_customer_id); the provider holds the card data and the
backend keeps only brand, last four and expiry. consent_version/consented_at
record which text the user accepted and when.

Rollback: rolling the application back is safe only before any Mercado Pago
card exists. The previous release treats ``mp:`` references as unusable and its
delete path removes the local row without deleting the card at the provider, so
once such cards exist reconcile them (delete at Mercado Pago) before rolling
back. A schema downgrade also drops the consent record; saved cards would remain
at Mercado Pago.
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa

revision: str = "dob_99_saved_cards_per_venue"
down_revision: Union[str, None] = "dob_98_venue_payment_accounts"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.add_column("payment_cards", sa.Column("provider", sa.String(20), nullable=True, server_default="pagarme"))
    op.add_column("payment_cards", sa.Column("bar_id", sa.Integer(), sa.ForeignKey("bars.id", ondelete="CASCADE"), nullable=True))
    op.add_column("payment_cards", sa.Column("provider_customer_id", sa.String(64), nullable=True))
    op.add_column("payment_cards", sa.Column("provider_card_id", sa.String(64), nullable=True))
    op.add_column("payment_cards", sa.Column("issuer_id", sa.String(40), nullable=True))
    op.add_column("payment_cards", sa.Column("consent_version", sa.String(20), nullable=True))
    op.add_column("payment_cards", sa.Column("consented_at", sa.DateTime(), nullable=True))
    op.create_index("ix_payment_cards_bar_id", "payment_cards", ["bar_id"])


def downgrade() -> None:
    op.drop_index("ix_payment_cards_bar_id", table_name="payment_cards")
    for column in ("consented_at", "consent_version", "issuer_id", "provider_card_id",
                   "provider_customer_id", "bar_id", "provider"):
        op.drop_column("payment_cards", column)
