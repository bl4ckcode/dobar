"""Record which Mercado Pago seller holds each saved card

Revision ID: dob_101_saved_card_seller
Revises: dob_100_card_save_attempts
Create Date: 2026-12-24 00:00:00.000000

Additive only. A venue can connect a different Mercado Pago account, and cards saved
under the previous one cannot be charged by the new one.

Backfill: a card saved since the venue's current connection belongs to that seller.
For older cards the seller is not known, so they stay NULL and are listed as unusable:
the customer types the card again.

Rollback: safe; the previous release ignores the column.
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa

revision: str = "dob_101_saved_card_seller"
down_revision: Union[str, None] = "dob_100_card_save_attempts"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.add_column("payment_cards", sa.Column("provider_seller_id", sa.String(40), nullable=True))
    op.execute("""
        UPDATE payment_cards SET provider_seller_id = (
            SELECT a.seller_user_id FROM venue_payment_accounts a
            WHERE a.bar_id = payment_cards.bar_id AND a.provider = 'mercadopago'
              AND payment_cards.created_at >= a.connected_at
        )
        WHERE provider = 'mercadopago'
    """)


def downgrade() -> None:
    op.drop_column("payment_cards", "provider_seller_id")
