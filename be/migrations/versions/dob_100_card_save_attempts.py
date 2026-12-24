"""Durable record of Mercado Pago card saves in progress

Revision ID: dob_100_card_save_attempts
Revises: dob_99_saved_cards_per_venue
Create Date: 2026-12-23 00:00:00.000000

Additive only. A row is written before the provider is asked to store a card and
removed with the outcome; leftovers let the worker remove provider copies that were
never registered locally. No card data or token is stored. user_id has no foreign key
so a leftover survives account deletion.

Rollback: safe; dropping the table only loses pending clean-ups.
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa

revision: str = "dob_100_card_save_attempts"
down_revision: Union[str, None] = "dob_99_saved_cards_per_venue"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.create_table(
        "card_save_attempts",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("user_id", sa.Integer(), nullable=False),
        sa.Column("bar_id", sa.Integer(), sa.ForeignKey("bars.id", ondelete="CASCADE"), nullable=False),
        sa.Column("provider_customer_id", sa.String(64), nullable=True),
        sa.Column("started_at", sa.DateTime(), nullable=False),
        sa.Column("updated_at", sa.DateTime(), nullable=False),
    )
    op.create_index("ix_card_save_attempts_user_id", "card_save_attempts", ["user_id"])


def downgrade() -> None:
    op.drop_index("ix_card_save_attempts_user_id", table_name="card_save_attempts")
    op.drop_table("card_save_attempts")
