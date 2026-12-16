"""Add venue payment accounts and OAuth states for Mercado Pago Split 1:1

Revision ID: dob_98_venue_payment_accounts
Revises: dob_97_status_history_timestamp
Create Date: 2026-12-14 00:00:00.000000

Additive only: two new tables, no backfill, safe to deploy before callers.
Nothing reads them until MERCADOPAGO_PURCHASES_ENABLED is turned on; with the
flag off, purchases keep going to Pagar.me exactly as before.

venue_payment_accounts.sealed_credential is ciphertext sealed by the payment
engine (MP_CREDENTIAL_KEYS); the backend cannot decrypt it. Losing those keys
means every venue must reconnect.

Rollback: rolling the application back is safe (tables are ignored). Do not run
the schema downgrade once venues have connected: it drops their credentials and
every venue would have to reconnect through Mercado Pago.
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa

revision: str = "dob_98_venue_payment_accounts"
down_revision: Union[str, None] = "dob_97_status_history_timestamp"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.create_table(
        "venue_payment_accounts",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("bar_id", sa.Integer(), sa.ForeignKey("bars.id", ondelete="CASCADE"), nullable=False),
        sa.Column("provider", sa.String(20), nullable=False, server_default="mercadopago"),
        sa.Column("status", sa.String(20), nullable=False),
        sa.Column("seller_user_id", sa.String(40), nullable=True),
        sa.Column("sealed_credential", sa.Text(), nullable=True),
        sa.Column("public_key", sa.String(120), nullable=True),
        sa.Column("live_mode", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("can_refresh", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("expires_at", sa.DateTime(), nullable=True),
        sa.Column("refresh_after", sa.DateTime(), nullable=True),
        sa.Column("last_error_code", sa.String(40), nullable=True),
        sa.Column("connected_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL"), nullable=True),
        sa.Column("connected_at", sa.DateTime(), nullable=True),
        sa.Column("updated_at", sa.DateTime(), nullable=True),
        sa.UniqueConstraint("bar_id", "provider", name="uq_venue_payment_account_bar_provider"),
    )
    op.create_index("ix_venue_payment_accounts_id", "venue_payment_accounts", ["id"])
    op.create_index("ix_venue_payment_accounts_bar_id", "venue_payment_accounts", ["bar_id"])
    op.create_index("ix_venue_payment_accounts_status", "venue_payment_accounts", ["status"])
    op.create_index("ix_venue_payment_accounts_seller_user_id", "venue_payment_accounts", ["seller_user_id"])
    op.create_index("ix_venue_payment_accounts_refresh_after", "venue_payment_accounts", ["refresh_after"])

    op.create_table(
        "payment_oauth_states",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("state_hash", sa.String(64), nullable=False),
        sa.Column("provider", sa.String(20), nullable=False, server_default="mercadopago"),
        sa.Column("bar_id", sa.Integer(), sa.ForeignKey("bars.id", ondelete="CASCADE"), nullable=False),
        sa.Column("user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("code_verifier", sa.String(128), nullable=True),
        sa.Column("expires_at", sa.DateTime(), nullable=False),
        sa.Column("used_at", sa.DateTime(), nullable=True),
        sa.Column("created_at", sa.DateTime(), nullable=True),
    )
    op.create_index("ix_payment_oauth_states_id", "payment_oauth_states", ["id"])
    op.create_index("ix_payment_oauth_states_state_hash", "payment_oauth_states", ["state_hash"], unique=True)


def downgrade() -> None:
    op.drop_table("payment_oauth_states")
    op.drop_table("venue_payment_accounts")
