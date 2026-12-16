import asyncio
import logging
import os
import re
from decimal import Decimal
from functools import partial
from typing import Any, Dict, Optional, Set

from apimatic_core.authentication.header_auth import HeaderAuth
from apimatic_core.utilities.auth_helper import AuthHelper
from pagarmeapisdk.api_helper import APIHelper
from pagarmeapisdk.configuration import Environment, Server
from pagarmeapisdk.exceptions.api_exception import APIException
from pagarmeapisdk.http.auth.basic_auth import BasicAuthCredentials
from pagarmeapisdk.models.create_address_request import CreateAddressRequest
from pagarmeapisdk.models.create_cancel_charge_request import CreateCancelChargeRequest
from pagarmeapisdk.models.create_card_request import CreateCardRequest
from pagarmeapisdk.models.create_credit_card_payment_request import CreateCreditCardPaymentRequest
from pagarmeapisdk.models.create_customer_request import CreateCustomerRequest
from pagarmeapisdk.models.create_debit_card_payment_request import CreateDebitCardPaymentRequest
from pagarmeapisdk.models.create_order_item_request import CreateOrderItemRequest
from pagarmeapisdk.models.create_order_request import CreateOrderRequest
from pagarmeapisdk.models.create_payment_authentication_request import (
    CreatePaymentAuthenticationRequest,
)
from pagarmeapisdk.models.create_payment_request import CreatePaymentRequest
from pagarmeapisdk.models.create_phone_request import CreatePhoneRequest
from pagarmeapisdk.models.create_phones_request import CreatePhonesRequest
from pagarmeapisdk.models.create_pix_payment_request import CreatePixPaymentRequest
from pagarmeapisdk.models.create_three_d_secure_request import CreateThreeDSecureRequest
from pagarmeapisdk.models.pix_additional_information import PixAdditionalInformation
from pagarmeapisdk.models.update_customer_request import UpdateCustomerRequest
from pagarmeapisdk.pagarmeapisdk_client import PagarmeapisdkClient

# Trigger pagarme_sdk __init__ which inserts the bundled SDK directory into
# sys.path.  All subsequent imports use the short "pagarmeapisdk.*" path so
# Python loads each module under exactly ONE key in sys.modules.  Without this,
# importing via "dobar_payment.pagarme_sdk.pagarmeapisdk.configuration" would
# create a second, separate Environment enum class — and the SDK's internal
# environments dict lookup (self.environments[self.environment]) would raise
# KeyError(<Environment.PRODUCTION: 0>), which surfaced as
# "Unexpected error: <Environment.PRODUCTION: 0>".
import dobar_payment.pagarme_sdk  # noqa: F401  (side-effect: sys.path setup)
from dobar_payment.interfaces import GatewayCapability, PaymentGateway

_logger = logging.getLogger(__name__)

ERR_NOT_CONFIGURED = "Pagar.me credentials not configured"
ERR_CUSTOMER_REQUIRED = "Customer data is required"
ERR_PAYMENT_METHOD_REQUIRED = "Payment method data is required"
ERR_CHARGE_ID_REQUIRED = "charge_id is required"
PAYMENT_METHODS = {"credit_card", "debit_card", "pix"}
MAX_STATEMENT_DESCRIPTOR = 13


# Core v5 /orders (used by this gateway) exists only on api.pagar.me; test and
# live keys (sk_test_/sk_live_) share that host. sdx-api.pagar.me serves only the
# hosted Checkout (/paymentlinks) and answers 404 "no Route matched" for /orders.
PAGARME_BASE_URL = "https://api.pagar.me/core/v5"


def _pagarme_secret_key(config: Optional[Dict[str, Any]] = None) -> Optional[str]:
    """Secret key (sk_...) used as the Basic Auth username.

    PAGARME_USERNAME is the established name; PAGARME_SECRET_KEY (Pagar.me docs)
    and PAGARME_API_KEY are accepted aliases.
    """
    return (
        (config or {}).get("PAGARME_USERNAME")
        or os.getenv("PAGARME_USERNAME")
        or os.getenv("PAGARME_SECRET_KEY")
        or os.getenv("PAGARME_API_KEY")
    )


def _pagarme_base_url() -> str:
    """Core v5 base URL; PAGARME_BASE_URL overrides the default."""
    override = os.getenv("PAGARME_BASE_URL", "").strip().rstrip("/")
    return override or PAGARME_BASE_URL


def _credential_hint() -> str:
    """Non-secret description of the configured credential, for 401/403 logs."""
    key = _pagarme_secret_key() or ""
    prefix = key[:8] if key.startswith(("sk_test_", "sk_live_")) else key[:3] + "..."
    password_set = bool(os.getenv("PAGARME_PASSWORD"))
    return f" key_prefix={prefix} key_len={len(key)} password_set={password_set}"


_SAFE_FIELD_PATH = re.compile(r"^[A-Za-z0-9_.\[\]]{1,80}$")
_REASON_CLASSES = (
    ("not_enabled", ("not enabled", "not allowed", "disabled", "not available")),
    ("required", ("required", "blank", "empty", "must be present", "can't be")),
    ("invalid", ("invalid", "must be", "not valid", "malformed", "format")),
)


def _validation_reason(error: APIException) -> str:
    """PII-free summary of a Pagar.me 400/412/422: failing field paths + reason class.

    Provider message text is never logged: it can echo CPFs, phones or emails in
    any format. Only field paths that look like identifiers (e.g.
    "order.customer.document") and a coarse class derived from keywords are kept.
    """
    errors = getattr(error, "errors", None)
    if not isinstance(errors, dict) or not errors:
        return "no field errors"
    entries = []
    for field, messages in list(errors.items())[:10]:
        path = str(field) if _SAFE_FIELD_PATH.fullmatch(str(field)) else "<unsafe_field>"
        text = " ".join(str(m) for m in messages) if isinstance(messages, list) else str(messages)
        lowered = text.lower()
        reason = next(
            (name for name, words in _REASON_CLASSES if any(w in lowered for w in words)),
            "other",
        )
        entries.append(f"{path}={reason}")
    return ", ".join(entries)


PIX_DEFAULT_EXPIRES_IN = 3600  # seconds


def _pix_default_expires_in() -> int:
    """Seconds a Pix charge stays payable; PAGARME_PIX_EXPIRES_IN overrides (60..86400)."""
    try:
        value = int(os.getenv("PAGARME_PIX_EXPIRES_IN", ""))
    except ValueError:
        return PIX_DEFAULT_EXPIRES_IN
    return value if 60 <= value <= 86400 else PIX_DEFAULT_EXPIRES_IN


def _plain(value: Any) -> Any:
    """SDK models use APIHelper.SKIP for absent fields; treat it as None."""
    return None if value is None or value is APIHelper.SKIP else value


def _plain_dict(value: Any) -> Dict[str, Any]:
    value = _plain(value)
    return dict(value) if isinstance(value, dict) else {}


def _sdk_datetime(value: Any) -> Any:
    """Unwrap the SDK's RFC3339DateTime/CustomDate into a native datetime.

    Pagar.me responses carry created_at/expires_at as wrapper objects, which
    pydantic rejects ("Input should be a valid datetime").
    """
    return value.datetime if isinstance(value, APIHelper.CustomDate) else value


def _sdk_omit_none(value: Any) -> Any:
    """Mark unset SDK model fields as omitted.

    The vendored APIMATIC models treat a field defaulting to None as required and
    raise ValueError("The value for <field> can not be None") while serializing,
    before any HTTP request is sent. Optional absent fields must be APIHelper.SKIP.
    """
    if isinstance(value, list):
        for item in value:
            _sdk_omit_none(item)
    elif hasattr(value, "_names"):
        for name in value._names:
            field = getattr(value, name, APIHelper.SKIP)
            if field is None:
                setattr(value, name, APIHelper.SKIP)
            else:
                _sdk_omit_none(field)
    return value


def _get_pagarme_client(secret_key: Optional[str] = None) -> PagarmeapisdkClient:
    """Build the Pagar.me client.

    Authentication is HTTP Basic with the secret key as username and an empty
    password. Test (sk_test_...) and live (sk_live_...) keys share one host;
    see _pagarme_base_url.
    """
    username = secret_key or _pagarme_secret_key()
    password = os.getenv("PAGARME_PASSWORD", "")

    if not username:
        raise ValueError("PAGARME_USERNAME not configured")

    is_sandbox = os.getenv("PAGARME_SANDBOX", "false").lower() in ("true", "1", "yes")
    if is_sandbox and not username.startswith("sk_test"):
        _logger.warning(
            "PAGARME_SANDBOX=true but PAGARME_USERNAME does not look like a test key "
            "(expected sk_test_...). Verify your Fly.io secrets."
        )

    client = PagarmeapisdkClient(
        basic_auth_credentials=BasicAuthCredentials(username=username, password=password),
        environment=Environment.PRODUCTION,
    )
    base_url = _pagarme_base_url()
    # Instance override of the SDK's hardcoded class-level environment map;
    # get_base_uri() is resolved per request, so the vendored SDK stays untouched.
    client.config.environments = {Environment.PRODUCTION: {Server.DEFAULT: base_url}}
    # The SDK's BasicAuth only emits a header when the password is non-empty, but
    # Pagar.me authenticates with "sk_...:" (empty password).
    client.auth_managers["httpBasic"] = HeaderAuth(
        {"Authorization": f"Basic {AuthHelper.get_base64_encoded_value(username, password)}"}
    )
    client.global_configuration = client.global_configuration.auth_managers(client.auth_managers)
    key_kind = next(
        (kind for kind in ("test", "live") if username.startswith(f"sk_{kind}")), "unrecognized"
    )
    _logger.info("Pagar.me client configured: base=%s key=%s", base_url, key_kind)
    return client


class StonePaymentGateway(PaymentGateway):
    GATEWAY_NAME = "stone"
    SUPPORTED_CURRENCIES: Set[str] = {"BRL"}
    CAPABILITIES: Set[GatewayCapability] = {
        GatewayCapability.PIX,
        GatewayCapability.CREDIT_CARD,
        GatewayCapability.DEBIT_CARD,
        GatewayCapability.INSTALLMENTS,
        GatewayCapability.PARTIAL_REFUND,
        GatewayCapability.WEBHOOKS,
    }

    def __init__(self, config: Dict[str, Any]):
        super().__init__(config)
        username = _pagarme_secret_key(config)
        self._configured = bool(username)
        self._client = None
        if self._configured:
            try:
                self._client = _get_pagarme_client(username)
            except ValueError:
                self._configured = False

    @property
    def is_configured(self) -> bool:
        return self._configured

    async def _run_sync(self, func, *args, **kwargs):
        args = tuple(_sdk_omit_none(a) for a in args)
        kwargs = {k: _sdk_omit_none(v) for k, v in kwargs.items()}
        return await asyncio.to_thread(partial(func, *args, **kwargs))

    async def _provider_customer(
        self, customer: CreateCustomerRequest, idempotency_key: Optional[str]
    ) -> Any:
        if customer.code and customer.code.startswith("dobar_user_"):
            result = await self._run_sync(self._client.customers.get_customers, code=customer.code)
            if result.data:
                existing = result.data[0]
                update = UpdateCustomerRequest(
                    name=customer.name, email=customer.email, document=customer.document,
                    mtype=customer.mtype, code=customer.code, document_type=customer.document_type,
                )
                if customer.address:
                    update.address = customer.address
                if customer.phones:
                    update.phones = customer.phones
                return await self._run_sync(
                    self._client.customers.update_customer, existing.id, update,
                    idempotency_key=f"{idempotency_key}:customer" if idempotency_key else None,
                )
        return await self._run_sync(
            self._client.customers.create_customer, customer,
            idempotency_key=f"{idempotency_key}:customer" if idempotency_key else None,
        )

    def _error(self, message: str, **extra) -> Dict[str, Any]:
        return {"status": "error", "provider": self.GATEWAY_NAME, "message": message, **extra}

    def _provider_error(self, error: APIException) -> Dict[str, Any]:
        status = error.response_code
        # Status and host only: provider bodies can echo customer data.
        _logger.warning(
            "PagarMe API error status=%s base=%s%s",
            status,
            _pagarme_base_url(),
            _credential_hint() if status in (401, 403) else "",
        )
        if status in (400, 412, 422):
            _logger.warning("PagarMe rejection reason: %s", _validation_reason(error))
        if status in (400, 422):
            return self._error("PagarMe rejected payment data", error_code="VALIDATION_ERROR")
        if status in (402, 412):
            return self._error("PagarMe declined the card", error_code="PAYMENT_DECLINED")
        if status == 409:
            return self._error(
                "Payment request is already processing", error_code="IDEMPOTENCY_CONFLICT"
            )
        if status == 429:
            return self._error("PagarMe rate limit reached", error_code="RATE_LIMITED")
        return self._error("PagarMe is temporarily unavailable", error_code="GATEWAY_UNAVAILABLE")

    def _build_phone(self, data: Dict[str, Any]) -> CreatePhoneRequest:
        return CreatePhoneRequest(
            country_code=data.get("country_code", "55"),
            area_code=data.get("area_code", ""),
            number=data.get("number", "")
        )

    def _build_phones(self, phones_data: Optional[Dict[str, Any]]) -> CreatePhonesRequest:
        if not phones_data:
            return CreatePhonesRequest(home_phone=None, mobile_phone=None)
        home = self._build_phone(phones_data["home_phone"]) if "home_phone" in phones_data else None
        mobile = self._build_phone(phones_data["mobile_phone"]) if "mobile_phone" in phones_data else None
        return CreatePhonesRequest(home_phone=home, mobile_phone=mobile)

    def _build_address(self, addr: Optional[Dict[str, Any]]) -> CreateAddressRequest:
        if not addr:
            return None  # caller must guard: only pass address when not None
        city = addr.get("city", "").strip()
        state = addr.get("state", "").strip()
        zip_code = addr.get("zip_code", "").strip()
        # If all three required fields are absent, skip the address entirely
        if not city and not state and not zip_code:
            return None
        return CreateAddressRequest(
            street=addr.get("street", ""),
            number=addr.get("number", ""),
            zip_code=zip_code,
            neighborhood=addr.get("neighborhood", ""),
            city=city,
            state=state,
            country=addr.get("country", "BR"),
            complement=addr.get("complement", ""),
            line_1=addr.get("line_1", ""),
            line_2=addr.get("line_2", ""),
            metadata=addr.get("metadata", {}),
        )

    def _build_customer(self, customer: Dict[str, Any]) -> CreateCustomerRequest:
        address = self._build_address(customer.get("address"))
        phones = customer.get("phones")
        phone = re.sub(r"\D", "", customer.get("phone") or "")
        if not phones and phone:
            if len(phone) in (12, 13) and phone.startswith("55"):
                phone = phone[2:]
            if len(phone) in (10, 11):
                phones = {
                    "mobile_phone": {
                        "country_code": "55",
                        "area_code": phone[:2],
                        "number": phone[2:],
                    }
                }
        return CreateCustomerRequest(
            name=customer["name"],
            email=customer["email"],
            document=customer.get("document", ""),
            mtype=customer.get("type", "individual"),
            address=address,
            metadata=customer.get("metadata", {}),
            # Omitted when absent: Pagar.me should not receive an empty phones object.
            phones=self._build_phones(phones) if phones else None,
            code=customer.get("code", customer.get("email", "")),
            document_type=customer.get(
                "document_type", "CPF" if len(customer.get("document", "")) == 11 else "CNPJ"
            ),
        )

    @staticmethod
    def _billing_kwargs(billing: Optional[Dict[str, Any]]) -> Dict[str, Any]:
        """Billing address for a saved card; omitted entirely when not supplied."""
        if not billing or not billing.get("line_1") or not billing.get("zip_code"):
            return {}
        fields = {
            "line_1": billing["line_1"],
            "line_2": billing.get("line_2"),
            "zip_code": billing["zip_code"],
            "city": billing.get("city"),
            "state": billing.get("state"),
            "country": billing.get("country", "BR"),
        }
        return {"billing_address": CreateAddressRequest(**{k: v for k, v in fields.items() if v})}

    def _build_card(self, card: Dict[str, Any]) -> CreateCardRequest:
        return CreateCardRequest(
            number=card.get("number"), holder_name=card.get("holder_name"),
            exp_month=card.get("exp_month"), exp_year=card.get("exp_year"),
            cvv=card.get("cvv"), brand=card.get("brand"),
            holder_document=card.get("holder_document")
        )

    def _build_credit_card(self, pm: Dict[str, Any]) -> CreateCreditCardPaymentRequest:
        pm = {**pm, "card_token": pm.get("card_token") or pm.get("token")}
        card = (
            self._build_card(pm["card"])
            if "card" in pm and not pm.get("card_id") and not pm.get("card_token")
            else None
        )
        desc = pm.get("statement_descriptor", "")[:MAX_STATEMENT_DESCRIPTOR] or None
        return CreateCreditCardPaymentRequest(
            card=card,
            card_id=pm.get("card_id"),
            card_token=pm.get("card_token"),
            installments=pm.get("installments", 1),
            capture=pm.get("capture", True),
            statement_descriptor=desc,
        )

    def _build_debit_card(self, pm: Dict[str, Any]) -> CreateDebitCardPaymentRequest:
        card = self._build_card(pm["card"]) if "card" in pm and not pm.get("card_id") and not pm.get("card_token") else None
        auth = None
        if "authentication" in pm:
            a = pm["authentication"]
            tds = None
            if "threed_secure" in a:
                t = a["threed_secure"]
                tds = CreateThreeDSecureRequest(
                    mpi=t.get("mpi"), cavv=t.get("cavv"), eci=t.get("eci"),
                    transaction_id=t.get("transaction_id"),
                    ds_transaction_id=t.get("ds_transaction_id"), version=t.get("version")
                )
            auth = CreatePaymentAuthenticationRequest(mtype=a.get("type", "threed_secure"), threed_secure=tds)
        desc = pm.get("statement_descriptor", "")[:MAX_STATEMENT_DESCRIPTOR] or None
        return CreateDebitCardPaymentRequest(
            card=card, card_id=pm.get("card_id"), card_token=pm.get("card_token"),
            authentication=auth, statement_descriptor=desc
        )

    def _build_pix(self, pm: Dict[str, Any]) -> CreatePixPaymentRequest:
        kwargs = {}
        if "expires_in" in pm:
            kwargs["expires_in"] = pm["expires_in"]
        if "expires_at" in pm:
            kwargs["expires_at"] = pm["expires_at"]
        if not kwargs:
            # Pagar.me rejects a Pix payment with neither expires_in nor expires_at
            # (422 on payments[0].pix.expires_at). Default matches the standalone Pix path.
            kwargs["expires_in"] = _pix_default_expires_in()
        if "additional_information" in pm:
            kwargs["additional_information"] = [
                PixAdditionalInformation(name=i.get("name", ""), value=i.get("value", ""))
                for i in pm["additional_information"]
            ]
        return CreatePixPaymentRequest(**kwargs)

    def _build_payment(self, pm: Dict[str, Any], amount: int) -> CreatePaymentRequest:
        # Accept both 'type' (used by routes.py) and 'payment_method' (legacy) as the discriminator.
        method = pm.get("type") or pm.get("payment_method", "credit_card")
        if method == "pix":
            return CreatePaymentRequest(payment_method="pix", pix=self._build_pix(pm), amount=amount)
        if method == "debit_card":
            return CreatePaymentRequest(payment_method="debit_card", debit_card=self._build_debit_card(pm), amount=amount)
        return CreatePaymentRequest(payment_method="credit_card", credit_card=self._build_credit_card(pm), amount=amount)

    @staticmethod
    def _payment_status(status: Optional[str], transaction_status: Optional[str] = None) -> str:
        if status == "paid" or transaction_status == "captured":
            return "succeeded"
        if status in {"failed", "canceled"} or transaction_status in {
            "not_authorized",
            "failed",
            "with_error",
            "voided",
        }:
            return "failed"
        if status in {"refunded", "chargedback"}:
            return "refunded" if status == "refunded" else "disputed"
        if transaction_status == "authorized_pending_capture":
            return "authorized"
        return "pending"

    def _normalize_order(self, response: Any, method: str) -> Dict[str, Any]:
        result = {
            "status": self._payment_status(getattr(response, "status", None)),
            "provider": self.GATEWAY_NAME,
            "order_id": getattr(response, "id", None),
            "order_code": getattr(response, "code", None),
            "order_status": getattr(response, "status", None),
            "amount": getattr(response, "amount", None),
            "currency": "BRL",
            "payment_method": method,
            "created_at": _sdk_datetime(getattr(response, "created_at", None)),
        }
        charges = getattr(response, "charges", None)
        if charges and len(charges) > 0:
            charge = charges[0]
            result["charge_id"] = getattr(charge, "id", None)
            result["charge_status"] = getattr(charge, "status", None)
            tx = getattr(charge, "last_transaction", None)
            if tx:
                result["transaction_id"] = getattr(tx, "id", None)
                result["transaction_status"] = getattr(tx, "status", None)
                result["status"] = self._payment_status(
                    getattr(charge, "status", None), result["transaction_status"]
                )
                if method == "pix":
                    result["pix_qr_code"] = getattr(tx, "qr_code", None)
                    result["pix_qr_code_url"] = getattr(tx, "qr_code_url", None)
                    result["pix_copia_e_cola"] = getattr(tx, "qr_code", None)
                    result["pix_expires_at"] = _sdk_datetime(getattr(tx, "expires_at", None))
                if method in ("credit_card", "debit_card"):
                    result["acquirer_message"] = getattr(tx, "acquirer_message", None)
                    result["acquirer_return_code"] = getattr(tx, "acquirer_return_code", None)
                    result["card_last_four"] = getattr(tx, "last_four_digits", None)
                    result["card_brand"] = getattr(tx, "brand", None)
                    card = getattr(tx, "card", None)
                    if card and isinstance(getattr(card, "last_four_digits", None), str):
                        result["card_last_four"] = getattr(card, "last_four_digits", None)
                        result["card_brand"] = getattr(card, "brand", None)
        if result["status"] == "failed":
            tx = None
            if charges and len(charges) > 0:
                tx = getattr(charges[0], "last_transaction", None)
            gateway_response = getattr(tx, "gateway_response", None)
            antifraud = getattr(tx, "antifraud_response", None)
            errors = getattr(gateway_response, "errors", None)
            _logger.warning(
                "PagarMe charge failed: order_status=%s charge_status=%s "
                "transaction_status=%s acquirer_return_code=%s "
                "gateway_code=%s gateway_error_count=%s antifraud_status=%s",
                result.get("order_status"),
                result.get("charge_status"),
                result.get("transaction_status"),
                result.get("acquirer_return_code"),
                getattr(gateway_response, "code", None),
                len(errors) if isinstance(errors, list) else None,
                getattr(antifraud, "status", None),
            )
        return result

    def _normalize_charge(self, response: Any, method: str) -> Dict[str, Any]:
        result = {
            "status": self._payment_status(getattr(response, "status", None)),
            "provider": self.GATEWAY_NAME,
            "charge_id": getattr(response, "id", None),
            "charge_status": getattr(response, "status", None),
            "amount": getattr(response, "amount", None),
            "currency": "BRL",
            "payment_method": method,
            "created_at": _sdk_datetime(getattr(response, "created_at", None)),
        }
        tx = getattr(response, "last_transaction", None)
        if tx:
            result["transaction_id"] = getattr(tx, "id", None)
            result["transaction_status"] = getattr(tx, "status", None)
            result["status"] = self._payment_status(
                getattr(response, "status", None), result["transaction_status"]
            )
            if method == "pix":
                result["pix_qr_code"] = getattr(tx, "qr_code", None)
                result["pix_qr_code_url"] = getattr(tx, "qr_code_url", None)
                result["pix_copia_e_cola"] = getattr(tx, "qr_code", None)
                result["pix_expires_at"] = _sdk_datetime(getattr(tx, "expires_at", None))
            if method in ("credit_card", "debit_card"):
                result["acquirer_message"] = getattr(tx, "acquirer_message", None)
                result["acquirer_return_code"] = getattr(tx, "acquirer_return_code", None)
                result["card_last_four"] = getattr(tx, "last_four_digits", None)
                result["card_brand"] = getattr(tx, "brand", None)

        return result

    async def create_charge(
        self,
        amount: float,
        currency: str,
        customer: Optional[Dict[str, Any]] = None,
        payment_method: Optional[Dict[str, Any]] = None,
        idempotency_key: Optional[str] = None,
        **kwargs,
    ) -> Dict[str, Any]:
        if not self._configured or not self._client:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        if not customer:
            return self._error(ERR_CUSTOMER_REQUIRED, error_code="VALIDATION_ERROR")
        if not payment_method:
            return self._error(ERR_PAYMENT_METHOD_REQUIRED, error_code="VALIDATION_ERROR")
        method = payment_method.get("type") or payment_method.get("payment_method", "credit_card")
        if method == "card":
            method = "credit_card"
        if method not in PAYMENT_METHODS:
            return self._error("Unsupported payment method", error_code="INVALID_PAYMENT_METHOD")
        amount_cents = kwargs.get("amount_cents")
        if amount_cents is None:
            amount_cents = Decimal(str(amount)) * 100
            if amount_cents != amount_cents.to_integral_value():
                return self._error("Amount must contain whole cents", error_code="INVALID_AMOUNT")
            amount_cents = int(amount_cents)
        if not isinstance(amount_cents, int) or isinstance(amount_cents, bool) or amount_cents <= 0:
            return self._error(
                "Amount must contain positive integer cents", error_code="INVALID_AMOUNT"
            )
        if currency != "BRL":
            return self._error("PagarMe purchases require BRL", error_code="INVALID_CURRENCY")
        if method != "pix" and not (
            payment_method.get("card_id")
            or payment_method.get("card_token")
            or payment_method.get("token")
        ):
            return self._error("A provider card reference is required", error_code="INVALID_CARD")
        if os.getenv("PAGARME_ACCOUNT_TYPE", "gateway").lower() == "psp":
            if not customer.get("address") or not (customer.get("phone") or customer.get("phones")):
                return self._error(
                    "PagarMe PSP requires customer address and phone", error_code="VALIDATION_ERROR"
                )
            if method != "pix" and not payment_method.get("card_id"):
                return self._error(
                    "PagarMe PSP requires a saved provider card", error_code="INVALID_CARD"
                )
        try:
            customer_model = self._build_customer(customer)
            payment_model = self._build_payment(payment_method, amount_cents)
            metadata = kwargs.get("metadata", {})
            order_code = str(
                kwargs.get("order_id")
                or metadata.get("order_id")
                or idempotency_key
                or f"order_{os.urandom(8).hex()}"
            )[:52]
            customer_id = None
            if payment_method.get("card_id"):
                provider_customer = await self._provider_customer(customer_model, idempotency_key)
                customer_id = provider_customer.id
            order_item = CreateOrderItemRequest(
                amount=amount_cents,
                description=kwargs.get("description", "Payment"),
                quantity=1,
                category=kwargs.get("category", "payment"),
                # Card charges fail 412 "The item Code is required" without it.
                code=order_code,
            )
            order_request = CreateOrderRequest(
                items=[order_item],
                customer=customer_model if not customer_id else None,
                customer_id=customer_id,
                payments=[payment_model],
                code=order_code,
                closed=True,
                metadata=metadata,
            )
            response = await self._run_sync(
                self._client.orders.create_order, order_request, idempotency_key=idempotency_key
            )
            return self._normalize_order(response, method)
        except APIException as e:
            return self._provider_error(e)
        except TimeoutError:
            return self._error("PagarMe request timed out", error_code="GATEWAY_TIMEOUT")
        except Exception as e:
            _logger.error("PagarMe charge failed (%s)", type(e).__name__)
            return self._error("PagarMe request failed", error_code="GATEWAY_ERROR")

    async def save_card(
        self, user_id: str, token: str, customer: Dict[str, Any], idempotency_key: str,
        billing_address: Optional[Dict[str, Any]] = None,
    ) -> Dict[str, Any]:
        if not self._configured or not self._client:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        try:
            customer_model = self._build_customer(
                {**customer, "code": f"dobar_user_{user_id}"[:52]}
            )
            provider_customer = await self._provider_customer(customer_model, idempotency_key)
            card = await self._run_sync(
                self._client.customers.create_card,
                provider_customer.id,
                CreateCardRequest(token=token, **self._billing_kwargs(billing_address)),
                idempotency_key=idempotency_key,
            )
            return {
                "card_id": card.id,
                "customer_id": provider_customer.id,
                "brand": card.brand,
                "last_four": card.last_four_digits,
                "exp_month": card.exp_month,
                "exp_year": card.exp_year,
            }
        except APIException as e:
            return self._provider_error(e)
        except TimeoutError:
            return self._error("PagarMe request timed out", error_code="GATEWAY_TIMEOUT")
        except Exception as e:
            _logger.error("PagarMe card registration failed (%s)", type(e).__name__)
            return self._error("PagarMe card registration failed", error_code="GATEWAY_ERROR")

    async def refund_charge(
        self, charge_id: Optional[str] = None,
        payment_intent_id: Optional[str] = None,
        amount: Optional[float] = None,
        idempotency_key: Optional[str] = None, **kwargs
    ) -> Dict[str, Any]:
        if not self._configured or not self._client:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        if not charge_id:
            return self._error(ERR_CHARGE_ID_REQUIRED)
        try:
            cancel_request = CreateCancelChargeRequest(amount=int(amount * 100)) if amount else CreateCancelChargeRequest()
            response = await self._run_sync(self._client.charges.cancel_charge, charge_id, cancel_request)
            return {
                "status": "success", "provider": self.GATEWAY_NAME,
                "refund_id": getattr(response, "id", None), "charge_id": charge_id,
                "amount_refunded": getattr(response, "canceled_amount", getattr(response, "amount", None)),
                "charge_status": getattr(response, "status", None),
            }
        except APIException as e:
            return self._provider_error(e)
        except Exception as e:
            _logger.error("PagarMe request failed (%s)", type(e).__name__)
            return self._error("PagarMe request failed", error_code="GATEWAY_ERROR")

    async def capture_charge(
        self, payment_intent_id: str,
        amount: Optional[float] = None,
        idempotency_key: Optional[str] = None, **kwargs
    ) -> Dict[str, Any]:
        if not self._configured or not self._client:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        if not payment_intent_id:
            return self._error(ERR_CHARGE_ID_REQUIRED)
        try:
            capture_kwargs = {"amount": int(amount * 100)} if amount else None
            response = await self._run_sync(
                self._client.charges.capture_charge,
                charge_id=payment_intent_id, request=capture_kwargs
            )
            return {
                "status": "success", "provider": self.GATEWAY_NAME,
                "charge_id": getattr(response, "id", None),
                "charge_status": getattr(response, "status", None),
                "amount_captured": getattr(response, "amount", None),
            }
        except APIException as e:
            return self._provider_error(e)
        except Exception as e:
            _logger.error("PagarMe request failed (%s)", type(e).__name__)
            return self._error("PagarMe request failed", error_code="GATEWAY_ERROR")

    async def get_charge(self, charge_id: str, **kwargs) -> Dict[str, Any]:
        if not self._configured or not self._client:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        try:
            response = await self._run_sync(self._client.charges.get_charge, charge_id)
            method = getattr(response, "payment_method", "unknown")
            result = self._normalize_charge(response, method)
            order = getattr(response, "order", None)
            result["order_id"] = _plain(getattr(order, "id", None))
            result["order_code"] = _plain(getattr(order, "code", None)) or _plain(
                getattr(response, "code", None)
            )
            result["metadata"] = {
                **_plain_dict(getattr(order, "metadata", None)),
                **_plain_dict(getattr(response, "metadata", None)),
            }
            return result
        except APIException as e:
            return self._provider_error(e)
        except Exception as e:
            _logger.error("PagarMe request failed (%s)", type(e).__name__)
            return self._error("PagarMe request failed", error_code="GATEWAY_ERROR")

    async def get_order(self, order_id: str, **kwargs) -> Dict[str, Any]:
        """Re-read a Core v5 order (``or_...``): the source of truth for webhooks."""
        if not self._configured or not self._client:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        try:
            response = await self._run_sync(self._client.orders.get_order, order_id)
            charges = getattr(response, "charges", None) or []
            method = getattr(charges[0], "payment_method", "unknown") if charges else "unknown"
            result = self._normalize_order(response, method)
            result["metadata"] = _plain_dict(getattr(response, "metadata", None))
            result["charge_ids"] = [c.id for c in charges if _plain(getattr(c, "id", None))]
            return result
        except APIException as e:
            return self._provider_error(e)
        except Exception as e:
            _logger.error("PagarMe request failed (%s)", type(e).__name__)
            return self._error("PagarMe request failed", error_code="GATEWAY_ERROR")
