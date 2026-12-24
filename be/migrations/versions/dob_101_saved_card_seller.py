"""Record which Mercado Pago seller holds each saved card

Revision ID: dob_101_saved_card_seller
Revises: dob_100_card_save_attempts
Create Date: 2026-12-24 00:00:00.000000

Additive only. A venue can connect a different Mercado Pago account, and cards saved
under the previous one cannot be charged by the new one.

No backfill: nothing recorded proves which seller holds an existing card, so those stay
NULL and are listed as unusable until the customer saves the card again.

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


def downgrade() -> None:
    op.drop_column("payment_cards", "provider_seller_id")
