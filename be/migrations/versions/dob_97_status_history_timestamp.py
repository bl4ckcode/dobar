"""Backfill order_status_history.timestamp and give it a database default

Revision ID: dob_97_status_history_timestamp
Revises: dob_96_order_refunds
Create Date: 2026-12-14 00:00:00.000000

The model declared `default=datetime.utcnow`, but the `databases` library does
not apply SQLAlchemy Python-side defaults, so every history row was written
with a NULL timestamp and GET /orders/{id}/timeline returned
`"timestamp": null` (the Flutter order tracking page crashed on it).

Backfill: NULL timestamps take the order's `created_at` for the initial
"pending" row and the order's `updated_at` otherwise (the best available
approximation; exact transition times were never stored). Rows whose order no
longer exists keep NULL.

Writers now set the timestamp explicitly; the server default is a safety net
for any writer that forgets. Values stay naive UTC like every other timestamp.

Rollback: the downgrade only drops the server default; backfilled values are
kept (they are better than NULL and nothing depends on them being NULL).
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = "dob_97_status_history_timestamp"
down_revision: Union[str, None] = "dob_96_order_refunds"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.execute(
        """
        UPDATE order_status_history AS h
        SET timestamp = CASE
            WHEN h.status = 'pending' THEN COALESCE(o.created_at, o.updated_at)
            ELSE COALESCE(o.updated_at, o.created_at)
        END
        FROM orders AS o
        WHERE h.order_id = o.id AND h.timestamp IS NULL
        """
    )
    op.alter_column(
        "order_status_history",
        "timestamp",
        existing_type=sa.DateTime(),
        server_default=sa.text("(now() AT TIME ZONE 'utc')"),
    )


def downgrade() -> None:
    op.alter_column(
        "order_status_history",
        "timestamp",
        existing_type=sa.DateTime(),
        server_default=None,
    )
