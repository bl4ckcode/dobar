from alembic import op
import sqlalchemy as sa

revision = "dob_102_business_plans"
down_revision = "dob_101_saved_card_seller"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "business_plan_purchases",
        sa.Column("reference", sa.String(36), primary_key=True),
        sa.Column("bar_id", sa.Integer, sa.ForeignKey("bars.id"), nullable=False),
        sa.Column("plan", sa.String(12), nullable=False),
        sa.Column("cycle", sa.String(12), nullable=False),
        sa.Column("amount_cents", sa.Integer, nullable=False),
        sa.Column("payment_id", sa.String(64), unique=True),
        sa.Column("checkout_url", sa.Text),
        sa.Column("review_payment_ids", sa.JSON),
        sa.Column("suspended_credits", sa.JSON),
        sa.Column("status", sa.String(32), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("starts_at", sa.DateTime(timezone=True)),
        sa.Column("ends_at", sa.DateTime(timezone=True)),
        sa.CheckConstraint("amount_cents > 0"),
    )
    op.create_index("ix_business_plan_bar_created", "business_plan_purchases", ["bar_id", "created_at"])
    op.add_column("advertising_subscriptions", sa.Column("prepaid_reference", sa.String(36)))


def downgrade():
    op.drop_column("advertising_subscriptions", "prepaid_reference")
    op.drop_table("business_plan_purchases")
