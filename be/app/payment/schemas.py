from typing import Optional, Dict, Any, Literal
from pydantic import BaseModel, ConfigDict, EmailStr, Field, field_validator
from datetime import datetime
from enum import Enum


class CreditCard(BaseModel):
    number: str = Field(..., min_length=13, max_length=19)
    holder_name: str
    exp_month: int = Field(..., ge=1, le=12)
    exp_year: int = Field(..., ge=2024)
    cvv: str = Field(..., min_length=3, max_length=4)


class Customer(BaseModel):
    name: str
    email: EmailStr
    document: str = Field(..., min_length=11, max_length=14)


class PaymentMethod(BaseModel):
    payment_method: str
    card: Optional[CreditCard] = None


class PaymentRequest(BaseModel):
    amount: int
    currency: str = "BRL"
    customer: Customer
    payment_method: PaymentMethod


class RefundRequest(BaseModel):
    charge_id: Optional[str] = None
    payment_intent_id: Optional[str] = None
    amount: Optional[float] = None

    def model_dump(self, *args, **kwargs):
        return super().model_dump(*args, **kwargs, exclude_none=True)


class PaymentMethodType(str, Enum):
    CARD = "card"
    PIX = "pix"


class TokenProvider(str, Enum):
    APPLE_PAY = "apple_pay"
    GOOGLE_PAY = "google_pay"
    STRIPE = "stripe"
    SAVED = "saved"


class DPEPaymentMethod(BaseModel):
    type: PaymentMethodType
    token: Optional[str] = None
    payment_method_id: Optional[int] = Field(default=None, gt=0)
    provider: Optional[TokenProvider] = None
    pix_key: Optional[str] = None
    installments: int = Field(default=1, ge=1, le=24)
    # Mercado Pago one-off card (spec M01): brand id and issuer from app-side tokenization.
    provider_method_id: Optional[str] = Field(default=None, max_length=40, pattern=r"^[a-z0-9_]+$")
    issuer_id: Optional[str] = Field(default=None, max_length=20, pattern=r"^[0-9]+$")


class CustomerInfo(BaseModel):
    name: str
    email: str
    document: str
    phone: Optional[str] = None


class ProrationInfo(BaseModel):
    previous_plan: str
    new_plan: str
    credit_amount_cents: int
    cycle_start: datetime
    cycle_end: datetime
    upgrade_date: datetime


class DPEChargeRequest(BaseModel):
    order_id: int
    bar_id: int
    amount: float = Field(..., gt=0)
    currency: str = Field(default="BRL")
    country: str = Field(default="BR")
    payment_method: DPEPaymentMethod
    customer_info: Optional[CustomerInfo] = None
    metadata: Dict[str, Any] = Field(default_factory=dict)
    description: Optional[str] = None
    proration_info: Optional[ProrationInfo] = None


class DPEChargeResponse(BaseModel):
    payment_id: str
    status: str
    gateway: str
    gateway_id: str
    amount: float
    currency: str
    created_at: datetime
    pix_qr_code: Optional[str] = None
    pix_copia_e_cola: Optional[str] = None
    pix_qr_code_url: Optional[str] = None
    pix_expires_at: Optional[datetime] = None
    card_last_four: Optional[str] = None
    card_brand: Optional[str] = None
    acquirer_message: Optional[str] = None
    proration_credit_cents: Optional[int] = None


class DPERefundRequest(BaseModel):
    payment_id: str
    amount: Optional[float] = Field(None, gt=0)
    reason: Optional[str] = None


class DPERefundResponse(BaseModel):
    refund_id: str
    payment_id: str
    status: str
    amount: float
    created_at: datetime


class DPEPaymentStatusResponse(BaseModel):
    payment_id: str
    status: str
    amount: float
    currency: str
    gateway: str
    refunded_amount: float = 0.0
    created_at: datetime


class PixGenerateRequest(BaseModel):
    order_id: int
    bar_id: int
    amount: float = Field(..., gt=0)
    description: Optional[str] = None
    payer_name: Optional[str] = None
    payer_document: Optional[str] = None
    expires_in: int = Field(default=3600, ge=60, le=86400)


class PixGenerateResponse(BaseModel):
    pix_id: str
    brcode: str
    qr_code_base64: str
    expires_at: datetime
    status: str = "pending"


class BillingAddress(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)

    zip_code: str
    street: str = Field(..., min_length=1, max_length=120)
    number: str = Field(..., min_length=1, max_length=20)
    complement: Optional[str] = Field(default=None, max_length=60)
    neighborhood: str = Field(..., min_length=1, max_length=80)
    city: str = Field(..., min_length=1, max_length=80)
    state: str = Field(..., min_length=2, max_length=2)
    country: Literal["BR"] = "BR"

    @field_validator("zip_code")
    @classmethod
    def validate_zip(cls, value: str) -> str:
        digits = "".join(ch for ch in value if ch.isdigit())
        if len(digits) != 8:
            raise ValueError("CEP must have 8 digits")
        return digits

    @field_validator("state")
    @classmethod
    def validate_state(cls, value: str) -> str:
        value = value.strip().upper()
        if len(value) != 2 or not value.isalpha():
            raise ValueError("State must be a 2-letter UF")
        return value

    def to_provider(self) -> dict:
        """DPE shape: Pagar.me line_1 is 'number, street, neighborhood'."""
        payload = {
            "line_1": f"{self.number.strip()}, {self.street.strip()}, {self.neighborhood.strip()}",
            "zip_code": self.zip_code,
            "city": self.city.strip(),
            "state": self.state,
            "country": self.country,
        }
        if self.complement and self.complement.strip():
            payload["line_2"] = self.complement.strip()
        return payload


class CardCreate(BaseModel):
    card_token: str
    billing_address: Optional[BillingAddress] = None
    last_four: str = Field(..., min_length=4, max_length=4)
    brand: str
    exp_month: int = Field(..., ge=1, le=12)
    exp_year: int = Field(..., ge=2024)
    is_default: bool = False

    @field_validator("card_token")
    @classmethod
    def validate_token(cls, value: str) -> str:
        value = value.strip()
        if not value.startswith("token_") or len(value) <= 6:
            raise ValueError("A fresh provider card token is required")
        return value


# Bump when the consent text shown before saving a card changes; the app sends the
# version the user accepted and it is stored with the card.
CARD_CONSENT_VERSION = "2026-12"


class MercadoPagoCardCreate(BaseModel):
    bar_id: int
    card_token: str = Field(min_length=1, max_length=256, repr=False)
    consent_version: str = Field(min_length=1, max_length=20)


class CardResponse(BaseModel):
    id: int
    user_id: int
    card_token: str
    last_four: str
    brand: str
    exp_month: int
    exp_year: int
    is_default: bool
    created_at: datetime
    updated_at: datetime | None = None
    is_usable: bool = False
    provider: str = "pagarme"
    bar_id: int | None = None
    bar_name: str | None = None
    issuer_id: str | None = None
    provider_card_id: str | None = None
    consented_at: datetime | None = None

    class Config:
        from_attributes = True


class DpeWebhookPayload(BaseModel):
    event: str
    payment_id: Optional[str] = None
    order_id: Optional[str] = None
    payout_id: Optional[str] = None
    dispute_id: Optional[str] = None
    status: str
    amount_cents: Optional[int] = None
    currency: Optional[str] = None
    gateway: Optional[str] = None
    metadata: Optional[Dict[str, Any]] = None
    created_at: Optional[datetime] = None


class TrialSetupRequest(BaseModel):
    bar_id: int
    owner_id: int
    plan: str
    trial_days: int = Field(default=7, ge=1, le=30)
    payment_method_id: str
    customer_email: str
    customer_name: str
    metadata: Dict[str, Any] = Field(default_factory=dict)


class TrialSetupResponse(BaseModel):
    setup_intent_id: str
    status: str
    client_secret: str
    stripe_customer_id: str
    trial_ends_at: datetime
    payment_method_id: str


class CaptureRequest(BaseModel):
    payment_id: str
    amount_cents: int = Field(..., gt=0)


class CaptureResponse(BaseModel):
    payment_id: str
    status: str
    amount_cents: int
    gateway: str
    captured_at: datetime
