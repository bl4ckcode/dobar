from alembic import op
import sqlalchemy as sa

revision = "dob_103_plan_allowances"
down_revision = "dob_102_business_plans"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "business_allowance_uses",
        sa.Column("id", sa.Integer, primary_key=True),
        sa.Column("bar_id", sa.Integer, sa.ForeignKey("bars.id", ondelete="CASCADE"), nullable=False),
        sa.Column("kind", sa.String(12), nullable=False),
        sa.Column("campaign_id", sa.Integer, sa.ForeignKey("advertising_campaigns.id", ondelete="SET NULL")),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index(
        "ix_business_allowance_uses_lookup", "business_allowance_uses", ["bar_id", "kind", "created_at"]
    )
    op.add_column(
        "advertising_campaigns",
        sa.Column("included_in_pro", sa.Boolean, nullable=False, server_default=sa.false()),
    )


def downgrade():
    op.drop_column("advertising_campaigns", "included_in_pro")
    op.drop_table("business_allowance_uses")
