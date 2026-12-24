from sqlalchemy import Boolean, Column, DateTime, ForeignKey, Integer, JSON, String, Text, UniqueConstraint
from datetime import datetime
from ..database import Base


class IdempotencyKey(Base):
    __tablename__ = "idempotency_keys"

    id = Column(Integer, primary_key=True, index=True)
    key = Column(String(64), unique=True, index=True, nullable=False)
    user_id = Column(Integer, index=True, nullable=False)
    request_path = Column(String(255), nullable=False)
    response_status = Column(Integer, nullable=True)
    response_body = Column(JSON, nullable=True)
    created_at = Column(DateTime, default=datetime.utcnow)
    expires_at = Column(DateTime, nullable=False)


class PaymentCard(Base):
    __tablename__ = "payment_cards"
    
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, index=True, nullable=False)
    card_token = Column(String(255), unique=True, index=True, nullable=False)
    last_four = Column(String(4), nullable=False)
    brand = Column(String(50), nullable=False)
    exp_month = Column(Integer, nullable=False)
    exp_year = Column(Integer, nullable=False)
    is_default = Column(Integer, default=0) # SQLite/general boolean workaround
    # Mercado Pago cards belong to one venue's account (and the buyer's customer
    # there); rows without a provider are legacy Pagar.me cards.
    provider = Column(String(20), nullable=True, default="pagarme", server_default="pagarme")
    bar_id = Column(Integer, ForeignKey("bars.id", ondelete="CASCADE"), index=True, nullable=True)
    # The seller whose account holds the card: the venue may later connect another one.
    provider_seller_id = Column(String(40), nullable=True)
    provider_customer_id = Column(String(64), nullable=True)
    provider_card_id = Column(String(64), nullable=True)
    issuer_id = Column(String(40), nullable=True)
    consent_version = Column(String(20), nullable=True)
    consented_at = Column(DateTime, nullable=True)
    created_at = Column(DateTime, default=datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.utcnow, onupdate=datetime.utcnow)


class CardSaveAttempt(Base):
    """A Mercado Pago card save whose outcome is not recorded yet (see card_saves)."""

    __tablename__ = "card_save_attempts"

    id = Column(Integer, primary_key=True)
    user_id = Column(Integer, index=True, nullable=False)
    bar_id = Column(Integer, ForeignKey("bars.id", ondelete="CASCADE"), nullable=False)
    provider_customer_id = Column(String(64), nullable=True)
    started_at = Column(DateTime, nullable=False)
    updated_at = Column(DateTime, nullable=False)


class VenuePaymentAccount(Base):
    """A venue's own payment-provider account (Mercado Pago Split 1:1).

    ``sealed_credential`` is opaque ciphertext produced by the payment engine;
    the backend stores and forwards it but cannot read the tokens inside.
    Never log it or return it to clients.
    """

    __tablename__ = "venue_payment_accounts"
    __table_args__ = (UniqueConstraint("bar_id", "provider", name="uq_venue_payment_account_bar_provider"),)

    id = Column(Integer, primary_key=True, index=True)
    bar_id = Column(Integer, ForeignKey("bars.id", ondelete="CASCADE"), nullable=False, index=True)
    provider = Column(String(20), nullable=False, default="mercadopago")
    # connected | needs_reconnection | disconnected
    status = Column(String(20), nullable=False, index=True)
    seller_user_id = Column(String(40), nullable=True, index=True)
    sealed_credential = Column(Text, nullable=True)
    public_key = Column(String(120), nullable=True)
    live_mode = Column(Boolean, nullable=False, default=False)
    can_refresh = Column(Boolean, nullable=False, default=False)
    expires_at = Column(DateTime, nullable=True)
    refresh_after = Column(DateTime, nullable=True, index=True)
    last_error_code = Column(String(40), nullable=True)
    connected_by_user_id = Column(Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    connected_at = Column(DateTime, nullable=True)
    updated_at = Column(DateTime, nullable=True)


class PaymentOAuthState(Base):
    """Single-use OAuth ``state`` binding a provider authorization to a venue and owner."""

    __tablename__ = "payment_oauth_states"

    id = Column(Integer, primary_key=True, index=True)
    # SHA-256 of the state sent to the provider; the raw value is never stored.
    state_hash = Column(String(64), nullable=False, unique=True, index=True)
    provider = Column(String(20), nullable=False, default="mercadopago")
    bar_id = Column(Integer, ForeignKey("bars.id", ondelete="CASCADE"), nullable=False)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    code_verifier = Column(String(128), nullable=True)
    expires_at = Column(DateTime, nullable=False)
    used_at = Column(DateTime, nullable=True)
    created_at = Column(DateTime, nullable=True)
