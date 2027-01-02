"""Mercado Pago gateway: Split 1:1 (marketplace) purchases for Brazilian venues.

Each venue (seller) connects its own Mercado Pago account through OAuth. Payments
are created with the seller's access token, so the money settles in the venue's
account; Dobar's optional commission travels as ``application_fee``.

The DPE has no durable storage, so seller tokens never live here between calls:
``exchange_code``/``refresh_credential`` return an opaque, encrypted
``seller_credential`` that the backend stores and passes back on every call. The
backend never sees a plaintext token; rotating ``MP_CREDENTIAL_KEYS`` (newest
first) keeps older ciphertexts readable.

Amounts on the wire are integer cents; Mercado Pago takes decimal reais, converted
here and only here.

Docs: https://www.mercadopago.com.br/developers/pt/docs/split-payments/split-1-1/integration-configuration/integrate-marketplace
"""

from __future__ import annotations

import hashlib
import hmac
import json
import re
import logging
from datetime import datetime, timedelta, timezone
from decimal import ROUND_DOWN, Decimal
from typing import Any, Dict, Optional, Set
from urllib.parse import urlencode, urlsplit
from uuid import UUID

import httpx
from cryptography.fernet import Fernet, InvalidToken, MultiFernet

from dobar_payment.interfaces import GatewayCapability, PaymentGateway

_logger = logging.getLogger(__name__)

API_BASE = "https://api.mercadopago.com"
AUTH_BASE = "https://auth.mercadopago.com/authorization"
PAYMENT_METHODS = {"credit_card", "debit_card", "pix"}
DEFAULT_PIX_EXPIRES_IN = 30 * 60
# Refresh ahead of the 180-day expiry so a venue is never cut off mid-service.
REFRESH_MARGIN = timedelta(days=15)

ERR_NOT_CONFIGURED = "Mercado Pago credentials not configured"
ERR_SELLER_REQUIRED = "A connected seller credential is required"

# Mercado Pago payment status -> DPE status.
_STATUS = {
    "approved": "succeeded",
    "authorized": "authorized",
    "pending": "pending",
    "in_process": "pending",
    "rejected": "failed",
    "cancelled": "failed",
    "refunded": "refunded",
    "charged_back": "disputed",
    "in_mediation": "disputed",
}


class SellerCredentialError(Exception):
    """The seller credential is missing, unreadable or was sealed with an unknown key."""


def _cents_to_reais(cents: int) -> float:
    # Exact for whole cents; JSON needs a number, not a Decimal.
    return float(Decimal(cents) / Decimal(100))


def _reais_to_cents(value: Any) -> Optional[int]:
    if value is None:
        return None
    return int((Decimal(str(value)) * 100).to_integral_value())


def _iso(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def verify_webhook_signature(
    secret: str,
    x_signature: Optional[str],
    x_request_id: Optional[str],
    data_id: Optional[str],
) -> bool:
    """Validate Mercado Pago's ``x-signature`` (``ts=...,v1=...``) header.

    The signed manifest is ``id:{data.id};request-id:{x-request-id};ts:{ts};`` where
    ``data.id`` comes from the notification URL's query string (lower-cased when
    alphanumeric) and absent parts are omitted.

    The age of ``ts`` is not checked: Mercado Pago retries a notification for about a
    day, and replaying one is harmless because it only makes us re-read the payment.
    """
    if not secret or not x_signature:
        return False
    parts: Dict[str, str] = {}
    for item in x_signature.split(","):
        key, _, value = item.strip().partition("=")
        if key and value:
            parts[key.strip()] = value.strip()
    ts, received = parts.get("ts"), parts.get("v1")
    if not ts or not received:
        return False
    manifest = ""
    if data_id:
        manifest += f"id:{data_id.lower() if data_id.isalnum() else data_id};"
    if x_request_id:
        manifest += f"request-id:{x_request_id};"
    manifest += f"ts:{ts};"
    expected = hmac.new(secret.encode(), manifest.encode(), hashlib.sha256).hexdigest()
    return hmac.compare_digest(expected, received)


# A saved card's customer (2002) or the card itself (2010) no longer exists in the seller's
# account. 2010 "Card not found" is undocumented; seen in the sandbox on 2026-12-27.
_SAVED_CARD_GONE = {"2002", "2010"}
_LOG_REQUEST_ID = re.compile(r"[A-Za-z0-9._-]{1,64}")
_LOG_ERROR_CODE = re.compile(r"[a-z0-9_]{1,40}")


class MercadoPagoGateway(PaymentGateway):
    GATEWAY_NAME = "mercadopago"
    SUPPORTED_CURRENCIES: Set[str] = {"BRL"}
    CAPABILITIES: Set[GatewayCapability] = {
        GatewayCapability.PIX,
        GatewayCapability.CREDIT_CARD,
        GatewayCapability.DEBIT_CARD,
        GatewayCapability.PARTIAL_REFUND,
        GatewayCapability.WEBHOOKS,
    }

    def __init__(
        self, config: Dict[str, Any], transport: Optional[httpx.AsyncBaseTransport] = None
    ):
        super().__init__(config)
        self._client_id = config.get("MP_CLIENT_ID") or ""
        self._client_secret = config.get("MP_CLIENT_SECRET") or ""
        self._redirect_uri = config.get("MP_REDIRECT_URI") or ""
        self.platform_collector = str(config.get("MP_PLATFORM_COLLECTOR_ID") or "").strip()
        self._platform_live = str(config.get("MP_PLATFORM_TEST_MODE")).strip().lower() != "true"
        self._platform_token = (config.get("MP_PLATFORM_ACCESS_TOKEN") or "").strip()
        self._plan_return = (config.get("MP_PLAN_RETURN_URL") or "").strip()
        self._notification_url = config.get("MP_NOTIFICATION_URL") or None
        self._webhook_secret = (config.get("MP_WEBHOOK_SECRET") or "").strip()
        self._fee_bps = int(config.get("MP_APPLICATION_FEE_BPS") or 0)
        self._timeout = float(config.get("MP_TIMEOUT_SECONDS") or 20)
        # Overrides _payer_email's choice for @testuser.com payers: true always
        # rewrites, false never does, unset decides from the seller's token.
        rewrite = str(config.get("MP_REWRITE_TEST_BUYER_EMAIL") or "").strip().lower()
        self._rewrite_test_buyer_email: Optional[bool] = (
            rewrite in ("1", "true", "yes") if rewrite else None
        )
        # Sandbox only: a test seller authorizing a production marketplace app needs
        # test_token=true on the code exchange, or its token is a production one.
        self._oauth_test_token = str(config.get("MP_OAUTH_TEST_TOKEN") or "").strip().lower() in (
            "1", "true", "yes",
        )
        self._transport = transport
        keys = [k.strip() for k in (config.get("MP_CREDENTIAL_KEYS") or "").split(",") if k.strip()]
        self._fernet: Optional[MultiFernet] = None
        if keys:
            try:
                self._fernet = MultiFernet([Fernet(k) for k in keys])
            except (ValueError, TypeError):
                _logger.error("MP_CREDENTIAL_KEYS is not a list of valid Fernet keys")
        self._configured = bool(
            self._client_id and self._client_secret and self._redirect_uri and self._fernet
        )

    @property
    def is_configured(self) -> bool:
        return self._configured

    # ------------------------------------------------------------------ helpers

    def _error(self, message: str, **extra: Any) -> Dict[str, Any]:
        return {"status": "error", "provider": self.GATEWAY_NAME, "message": message, **extra}

    def _http(self) -> httpx.AsyncClient:
        return httpx.AsyncClient(
            base_url=API_BASE, timeout=self._timeout, transport=self._transport
        )

    def seal_credential(self, data: Dict[str, Any]) -> str:
        if not self._fernet:
            raise SellerCredentialError("credential encryption is not configured")
        return self._fernet.encrypt(json.dumps(data, separators=(",", ":")).encode()).decode()

    def open_credential(self, sealed: Optional[str]) -> Dict[str, Any]:
        if not sealed or not self._fernet:
            raise SellerCredentialError("missing seller credential")
        try:
            data = json.loads(self._fernet.decrypt(sealed.encode()))
        except (InvalidToken, ValueError) as exc:
            raise SellerCredentialError("unreadable seller credential") from exc
        if not isinstance(data, dict) or not data.get("access_token"):
            raise SellerCredentialError("seller credential has no access token")
        return data

    def _seller_token(self, kwargs: Dict[str, Any]) -> str:
        return str(self.open_credential(kwargs.get("seller_credential"))["access_token"])

    @staticmethod
    def _cause_codes(response: httpx.Response) -> Set[str]:
        try:
            causes = response.json().get("cause") or []
        except (ValueError, AttributeError):
            return set()
        if not isinstance(causes, list):
            return set()
        return {str(c.get("code")) for c in causes if isinstance(c, dict)}

    def _provider_error(self, response: httpx.Response) -> Dict[str, Any]:
        status = response.status_code
        cause = ""
        try:
            body = response.json()
            causes = body.get("cause") or []
            # Codes only: provider bodies can echo payer data.
            cause = ",".join(str(c.get("code")) for c in causes if isinstance(c, dict))
        except ValueError:
            pass
        # Only well-formed identifiers reach the log: anything else (free text a
        # provider might echo) is dropped rather than truncated.
        request_id = response.headers.get("x-request-id") or ""
        if not _LOG_REQUEST_ID.fullmatch(request_id):
            request_id = "-"
        error = "-"
        try:
            candidate = response.json().get("error")
            if isinstance(candidate, str) and _LOG_ERROR_CODE.fullmatch(candidate):
                error = candidate
        except (ValueError, AttributeError):
            pass
        # Which call was refused, ids masked: one card save makes up to four.
        operation = f"{response.request.method} " + "/".join(
            part if part == "v1" or not any(ch.isdigit() for ch in part) else "{id}"
            for part in response.request.url.path.split("/")
        )
        _logger.warning(
            "Mercado Pago API error operation=%s status=%s error=%s causes=%s request_id=%s",
            operation, status, error, cause or "-", request_id,
        )
        if status in (400, 422):
            return self._error("Mercado Pago rejected payment data", error_code="VALIDATION_ERROR")
        if status in (401, 403):
            return self._error(
                "Seller authorization is invalid or revoked", error_code="SELLER_UNAUTHORIZED"
            )
        if status == 404:
            return self._error("Payment not found", error_code="NOT_FOUND")
        if status == 409:
            return self._error(
                "Payment request is already processing", error_code="IDEMPOTENCY_CONFLICT"
            )
        if status == 429:
            return self._error("Mercado Pago rate limit reached", error_code="RATE_LIMITED")
        return self._error(
            "Mercado Pago is temporarily unavailable", error_code="GATEWAY_UNAVAILABLE"
        )

    async def _request(
        self,
        method: str,
        path: str,
        token: Optional[str] = None,
        json_body: Optional[Dict[str, Any]] = None,
        form: Optional[Dict[str, Any]] = None,
        idempotency_key: Optional[str] = None,
    ) -> httpx.Response:
        headers: Dict[str, str] = {}
        if token:
            headers["Authorization"] = f"Bearer {token}"
        if idempotency_key:
            headers["X-Idempotency-Key"] = idempotency_key
        async with self._http() as client:
            return await client.request(method, path, headers=headers, json=json_body, data=form)

    # -------------------------------------------------------------------- OAuth

    def authorization_url(self, state: str, code_challenge: Optional[str] = None) -> str:
        """URL the venue owner opens to connect their Mercado Pago account.

        ``state`` must be an unguessable value the backend binds to the venue and
        verifies on callback.
        """
        params = {
            "client_id": self._client_id,
            "response_type": "code",
            "platform_id": "mp",
            "state": state,
            "redirect_uri": self._redirect_uri,
        }
        if code_challenge:
            params.update(code_challenge=code_challenge, code_challenge_method="S256")
        return f"{AUTH_BASE}?{urlencode(params)}"

    def _credential_result(self, body: Dict[str, Any]) -> Dict[str, Any]:
        expires_in = int(body.get("expires_in") or 0)
        expires_at = (
            datetime.now(timezone.utc) + timedelta(seconds=expires_in) if expires_in else None
        )
        sealed = self.seal_credential(
            {
                "access_token": body.get("access_token"),
                "refresh_token": body.get("refresh_token"),
                "user_id": body.get("user_id"),
                "expires_at": _iso(expires_at) if expires_at else None,
            }
        )
        return {
            "status": "success",
            "provider": self.GATEWAY_NAME,
            "seller_credential": sealed,
            "seller_user_id": str(body.get("user_id")) if body.get("user_id") is not None else None,
            "public_key": body.get("public_key"),
            "live_mode": bool(body.get("live_mode")),
            "scope": body.get("scope"),
            "can_refresh": bool(body.get("refresh_token")),
            "expires_at": _iso(expires_at) if expires_at else None,
            "refresh_after": _iso(expires_at - REFRESH_MARGIN) if expires_at else None,
        }

    async def _token(self, form: Dict[str, Any]) -> Dict[str, Any]:
        if not self._configured:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        form = {"client_id": self._client_id, "client_secret": self._client_secret, **form}
        try:
            response = await self._request("POST", "/oauth/token", form=form)
        except httpx.TimeoutException:
            return self._error("Mercado Pago request timed out", error_code="GATEWAY_TIMEOUT")
        except httpx.HTTPError as exc:
            _logger.error("Mercado Pago OAuth transport failed (%s)", type(exc).__name__)
            return self._error("Mercado Pago request failed", error_code="GATEWAY_ERROR")
        if response.status_code >= 400:
            _logger.warning("Mercado Pago OAuth error status=%s", response.status_code)
            if response.status_code in (400, 401, 403):
                return self._error(
                    "Mercado Pago authorization was rejected", error_code="SELLER_UNAUTHORIZED"
                )
            return self._error(
                "Mercado Pago is temporarily unavailable", error_code="GATEWAY_UNAVAILABLE"
            )
        return self._credential_result(response.json())

    async def exchange_code(self, code: str, code_verifier: Optional[str] = None) -> Dict[str, Any]:
        """Exchange the single-use (10 min) authorization code for a sealed credential."""
        form: Dict[str, Any] = {
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": self._redirect_uri,
        }
        if code_verifier:
            form["code_verifier"] = code_verifier
        if self._oauth_test_token:
            form["test_token"] = "true"
        return await self._token(form)

    async def refresh_credential(self, seller_credential: str) -> Dict[str, Any]:
        """Renew a seller credential. The refresh token rotates: store the new credential."""
        try:
            refresh_token = self.open_credential(seller_credential).get("refresh_token")
        except SellerCredentialError:
            return self._error(ERR_SELLER_REQUIRED, error_code="SELLER_UNAUTHORIZED")
        if not refresh_token:
            return self._error(
                "Seller credential cannot be refreshed; reconnect the account",
                error_code="SELLER_UNAUTHORIZED",
            )
        return await self._token({"grant_type": "refresh_token", "refresh_token": refresh_token})

    # ----------------------------------------------------------------- payments

    async def plan_checkout(self, reference: UUID, plan: str, cycle: str, amount_cents: int) -> str:
        if not (
            self.platform_collector.isdigit()
            and self._platform_token
            and self._webhook_secret
            and self._notification_url
            and self._notification_url.startswith("https://")
            and self._plan_return.startswith("https://")
        ):
            raise ValueError("Missing platform checkout configuration")
        now = datetime.now(timezone.utc)
        period = "anual" if cycle == "annual" else "mensal"
        body = {
            "external_reference": f"dobar-plan:{reference}",
            "items": [
                {
                    "id": f"{plan}-{cycle}",
                    "title": f"Dobar {plan.title() if plan != 'vip' else 'VIP'} · {period}",
                    "quantity": 1,
                    "currency_id": "BRL",
                    "unit_price": _cents_to_reais(amount_cents),
                }
            ],
            "payment_methods": {
                "installments": 12,
                "excluded_payment_types": [{"id": "ticket"}],
            },
            "notification_url": self._notification_url,
            "back_urls": {k: self._plan_return for k in ("success", "failure", "pending")},
            "auto_return": "approved",
            "expires": True,
            "expiration_date_from": _iso(now),
            "expiration_date_to": _iso(now + timedelta(minutes=30)),
        }
        response = await self._request(
            "POST",
            "/checkout/preferences",
            token=self._platform_token,
            json_body=body,
            idempotency_key=str(reference),
        )
        response.raise_for_status()
        result = response.json()
        url = str(result.get("init_point") or "")
        if (
            str(result.get("collector_id")) != self.platform_collector
            or urlsplit(url).netloc
            not in (
                "www.mercadopago.com.br",
                "sandbox.mercadopago.com.br",
            )
            or not url.startswith("https://")
        ):
            raise ValueError("Invalid checkout response")
        return url

    async def platform_event(self, payment_id: str) -> Optional[Dict[str, Any]]:
        if not self._platform_token or not self.platform_collector.isdigit():
            raise ValueError("Missing platform credentials")
        response = await self._request(
            "GET", f"/v1/payments/{payment_id}", token=self._platform_token
        )
        response.raise_for_status()
        payment = response.json()
        reference = str(payment.get("external_reference") or "")
        if (
            str(payment.get("id")) != payment_id
            or str(payment.get("collector_id")) != self.platform_collector
            or payment.get("live_mode") is not self._platform_live
            or payment.get("currency_id") != "BRL"
            or not reference.startswith("dobar-plan:")
        ):
            return None
        status = payment["status"]
        if status == "approved" and _reais_to_cents(payment.get("transaction_amount_refunded")):
            status = "in_mediation"
        return {
            "reference": str(UUID(reference.removeprefix("dobar-plan:"))),
            "payment_id": payment_id,
            "status": status,
            "amount_cents": _reais_to_cents(payment["transaction_amount"]),
            "currency": "BRL",
        }

    def _application_fee_cents(self, amount_cents: int, kwargs: Dict[str, Any]) -> int:
        fee = kwargs.get("application_fee_cents")
        if fee is None:
            fee = int(
                (
                    Decimal(amount_cents) * Decimal(self._fee_bps) / Decimal(10_000)
                ).to_integral_value(rounding=ROUND_DOWN)
            )
        return int(fee)

    def _payer_email(self, customer: Dict[str, Any], seller_token: str) -> str:
        """The payer email Mercado Pago accepts for this seller token.

        With a sandbox (TEST-) token the Payments API refuses its own test buyers'
        @testuser.com addresses with 2034 "Invalid users involved", and accepts any
        other address. Other tokens keep the address: there both sides must be real
        test users. Real customers never have such an address.
        """
        email = str(customer.get("email") or "")
        local, _, domain = email.rpartition("@")
        if domain.lower() != "testuser.com":
            return email
        rewrite = self._rewrite_test_buyer_email
        if rewrite is None:
            rewrite = seller_token.startswith("TEST-")
        return f"{local.replace('_', '.')}@example.com" if rewrite else email

    def _payer(self, customer: Dict[str, Any], seller_token: str) -> Dict[str, Any]:
        document = "".join(ch for ch in str(customer.get("document") or "") if ch.isdigit())
        name = (customer.get("name") or "").strip()
        first, _, last = name.partition(" ")
        email = self._payer_email(customer, seller_token)
        payer: Dict[str, Any] = {"email": email}
        if first:
            payer["first_name"] = first
        if last:
            payer["last_name"] = last
        if document:
            payer["identification"] = {
                "type": customer.get("document_type") or ("CPF" if len(document) == 11 else "CNPJ"),
                "number": document,
            }
        return payer

    def _normalize_payment(
        self, body: Dict[str, Any], method: Optional[str] = None
    ) -> Dict[str, Any]:
        mp_status = body.get("status")
        type_id = body.get("payment_type_id")
        if not method:
            method = (
                "pix"
                if body.get("payment_method_id") == "pix"
                else ("debit_card" if type_id == "debit_card" else "credit_card")
            )
        result: Dict[str, Any] = {
            "status": _STATUS.get(mp_status or "", "pending"),
            "provider": self.GATEWAY_NAME,
            "charge_id": str(body["id"]) if body.get("id") is not None else None,
            "charge_status": mp_status,
            "status_detail": body.get("status_detail"),
            "order_code": body.get("external_reference"),
            "amount": _reais_to_cents(body.get("transaction_amount")),
            "amount_refunded": _reais_to_cents(body.get("transaction_amount_refunded")),
            "currency": body.get("currency_id") or "BRL",
            "payment_method": method,
            "created_at": body.get("date_created"),
            "seller_user_id": str(body["collector_id"]) if body.get("collector_id") else None,
            "metadata": body.get("metadata") or {},
        }
        if method == "pix":
            data = (body.get("point_of_interaction") or {}).get("transaction_data") or {}
            result["pix_qr_code"] = data.get("qr_code")
            result["pix_copia_e_cola"] = data.get("qr_code")
            result["pix_qr_code_base64"] = data.get("qr_code_base64")
            result["pix_qr_code_url"] = data.get("ticket_url")
            result["pix_expires_at"] = body.get("date_of_expiration")
        else:
            card = body.get("card") or {}
            result["card_last_four"] = card.get("last_four_digits")
            result["card_brand"] = body.get("payment_method_id")
        if result["status"] == "failed":
            _logger.warning(
                "Mercado Pago payment failed: status=%s detail=%s",
                mp_status,
                body.get("status_detail"),
            )
        return result

    async def create_charge(
        self,
        amount: float,
        currency: str,
        customer: Optional[Dict[str, Any]] = None,
        payment_method: Optional[Dict[str, Any]] = None,
        idempotency_key: Optional[str] = None,
        **kwargs: Any,
    ) -> Dict[str, Any]:
        """Create a payment in the seller's account.

        Required kwargs: ``seller_credential``. Optional: ``amount_cents`` (preferred),
        ``application_fee_cents`` (else ``MP_APPLICATION_FEE_BPS``), ``order_id``,
        ``metadata``, ``description``.

        Card payments need ``payment_method.card_token`` (created in the app with
        Mercado Pago's tokenization) and ``payment_method.payment_method_id`` (brand,
        e.g. ``master``) as returned by Mercado Pago with the token.
        """
        if not self._configured:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        if not customer or not customer.get("email"):
            return self._error("Customer email is required", error_code="VALIDATION_ERROR")
        if not payment_method:
            return self._error("Payment method data is required", error_code="VALIDATION_ERROR")
        if currency != "BRL":
            return self._error("Mercado Pago purchases require BRL", error_code="INVALID_CURRENCY")
        method = payment_method.get("type") or payment_method.get("payment_method", "credit_card")
        if method == "card":
            method = "credit_card"
        if method not in PAYMENT_METHODS:
            return self._error("Unsupported payment method", error_code="INVALID_PAYMENT_METHOD")

        amount_cents = kwargs.get("amount_cents")
        if amount_cents is None:
            exact = Decimal(str(amount)) * 100
            if exact != exact.to_integral_value():
                return self._error("Amount must contain whole cents", error_code="INVALID_AMOUNT")
            amount_cents = int(exact)
        if not isinstance(amount_cents, int) or isinstance(amount_cents, bool) or amount_cents <= 0:
            return self._error(
                "Amount must contain positive integer cents", error_code="INVALID_AMOUNT"
            )
        fee_cents = self._application_fee_cents(amount_cents, kwargs)
        if fee_cents < 0 or fee_cents >= amount_cents:
            return self._error(
                "Application fee must be below the amount", error_code="INVALID_AMOUNT"
            )

        try:
            token = self._seller_token(kwargs)
        except SellerCredentialError:
            return self._error(ERR_SELLER_REQUIRED, error_code="SELLER_NOT_CONNECTED")
        if not idempotency_key:
            return self._error("An idempotency key is required", error_code="VALIDATION_ERROR")

        metadata = dict(kwargs.get("metadata") or {})
        order_code = str(kwargs.get("order_id") or metadata.get("order_id") or idempotency_key)[:64]
        body: Dict[str, Any] = {
            "transaction_amount": _cents_to_reais(amount_cents),
            "description": (kwargs.get("description") or "Dobar")[:255],
            "external_reference": order_code,
            "payer": self._payer(customer, token),
            "metadata": metadata,
        }
        if self._notification_url:
            body["notification_url"] = self._notification_url
        if fee_cents:
            body["application_fee"] = _cents_to_reais(fee_cents)
        if method == "pix":
            body["payment_method_id"] = "pix"
            expires_in = int(payment_method.get("expires_in") or DEFAULT_PIX_EXPIRES_IN)
            body["date_of_expiration"] = _iso(
                datetime.now(timezone.utc) + timedelta(seconds=expires_in)
            )
        else:
            card_token = payment_method.get("card_token") or payment_method.get("token")
            brand = payment_method.get("payment_method_id")
            if not card_token or not brand:
                return self._error(
                    "A Mercado Pago card token and payment_method_id are required",
                    error_code="INVALID_CARD",
                )
            body.update(token=card_token, payment_method_id=brand, installments=1)
            customer_id = payment_method.get("customer_id")
            if customer_id:
                # A token made from a saved card must be paid by the customer it belongs to.
                body["payer"] = {"type": "customer", "id": str(customer_id)}
            if payment_method.get("issuer_id"):
                body["issuer_id"] = payment_method["issuer_id"]
            descriptor = (payment_method.get("statement_descriptor") or "")[:13]
            if descriptor:
                body["statement_descriptor"] = descriptor

        try:
            response = await self._request(
                "POST", "/v1/payments", token=token, json_body=body, idempotency_key=idempotency_key
            )
        except httpx.TimeoutException:
            return self._error("Mercado Pago request timed out", error_code="GATEWAY_TIMEOUT")
        except httpx.HTTPError as exc:
            _logger.error("Mercado Pago charge transport failed (%s)", type(exc).__name__)
            return self._error("Mercado Pago request failed", error_code="GATEWAY_ERROR")
        if response.status_code >= 400:
            # Which accounts were paired explains 2034; no token or email is logged.
            payer = body["payer"]
            if payer.get("type") == "customer":
                payer_kind = "saved_customer"
            elif str(payer.get("email") or "").lower().endswith("@testuser.com"):
                payer_kind = "test_buyer"
            else:
                payer_kind = "other"
            seller_id = self.open_credential(kwargs.get("seller_credential")).get("user_id")
            _logger.warning(
                "Mercado Pago charge refused: seller=%s seller_token=%s payer=%s application_fee=%s",
                seller_id if str(seller_id).isdigit() else "-",
                "TEST" if token.startswith("TEST-") else "APP_USR",
                payer_kind,
                "yes" if fee_cents else "no",
            )
            error = self._provider_error(response)
            if payer_kind == "saved_customer" and (
                response.status_code == 404 or self._cause_codes(response) & _SAVED_CARD_GONE
            ):
                return self._error(
                    "Saved card is no longer available; enter the card again",
                    error_code="VALIDATION_ERROR",
                )
            return error
        result = self._normalize_payment(response.json(), method)
        result["application_fee_cents"] = fee_cents
        return result

    # -------------------------------------------------------------- saved cards
    # Customers and cards live in the seller's own account, so a card saved for one
    # venue can never be charged by another. Mercado Pago never stores the CVV.

    async def _call(self, method: str, path: str, token: str, **kw: Any):
        """Run a request; return (response, None) or (None, error dict)."""
        try:
            return await self._request(method, path, token=token, **kw), None
        except httpx.TimeoutException:
            return None, self._error("Mercado Pago request timed out", error_code="GATEWAY_TIMEOUT")
        except httpx.HTTPError as exc:
            _logger.error("Mercado Pago card request failed (%s)", type(exc).__name__)
            return None, self._error("Mercado Pago request failed", error_code="GATEWAY_ERROR")

    def _customer_email(self, customer: Dict[str, Any], token: str) -> str:
        """The email that identifies this buyer among the seller's stored customers.

        Kept apart from ``_payer_email``: that alias only has to be accepted, while two
        buyers must never share this one, so its digits come from a hash of the buyer's
        own address. The domain is not @testuser.com: a sandbox (TEST-) token belongs to
        a real seller, and ``POST /v1/customers`` refuses even the documented
        ``test_payer_<digits>@testuser.com`` there with 150 "invalid users involved"
        (seen 2026-12-24). Real addresses are used as they are.
        """
        email = str(customer.get("email") or "")
        if self._payer_email(customer, token) == email:
            return email
        digest = int(hashlib.sha256(email.lower().encode()).hexdigest(), 16) % 10**10
        return f"test.payer.{digest}@example.com"

    async def _find_customer(self, token: str, customer: Dict[str, Any]):
        """Return (customer_id or None, None) or (None, error dict)."""
        # The original address too, for customers stored before the sandbox alias.
        for email in dict.fromkeys([self._customer_email(customer, token), customer["email"]]):
            response, error = await self._call(
                "GET", f"/v1/customers/search?{urlencode({'email': email})}", token
            )
            if error:
                return None, error
            if response.status_code >= 400:
                return None, self._provider_error(response)
            for found in response.json().get("results") or []:
                # Never take a customer the provider says has another address.
                if found.get("id") and str(found.get("email") or email).lower() == email.lower():
                    return str(found["id"]), None
        return None, None

    async def _find_or_create_customer(
        self, token: str, customer: Dict[str, Any], idempotency_key: str
    ):
        """Return (customer_id, None) or (None, error dict)."""
        customer_id, error = await self._find_customer(token, customer)
        if customer_id or error:
            return customer_id, error
        payer = self._payer(customer, token)
        body = {k: v for k, v in payer.items() if k in ("first_name", "last_name")}
        body["email"] = self._customer_email(customer, token)
        if payer.get("identification"):
            body["identification"] = payer["identification"]
        response, error = await self._call(
            "POST", "/v1/customers", token, json_body=body,
            idempotency_key=f"{idempotency_key}:customer",
        )
        if error:
            return None, error
        if response.status_code >= 400:
            return None, self._provider_error(response)
        return str(response.json()["id"]), None

    async def save_card(
        self,
        card_token: str,
        customer: Optional[Dict[str, Any]] = None,
        idempotency_key: Optional[str] = None,
        **kwargs: Any,
    ) -> Dict[str, Any]:
        """Attach a freshly tokenized card to the buyer's customer in the seller account."""
        if not self._configured:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        if not card_token or not customer or not customer.get("email"):
            return self._error("Card token and customer email are required", error_code="VALIDATION_ERROR")
        if not idempotency_key:
            return self._error("An idempotency key is required", error_code="VALIDATION_ERROR")
        try:
            token = self._seller_token(kwargs)
        except SellerCredentialError:
            return self._error(ERR_SELLER_REQUIRED, error_code="SELLER_NOT_CONNECTED")
        customer_id = kwargs.get("customer_id")
        if not customer_id:
            customer_id, error = await self._find_or_create_customer(token, customer, idempotency_key)
            if error:
                return error
        response, error = await self._call(
            "POST", f"/v1/customers/{customer_id}/cards", token,
            json_body={"token": card_token}, idempotency_key=f"{idempotency_key}:card",
        )
        if error:
            return error
        if response.status_code >= 400:
            return self._provider_error(response)
        card = response.json()
        method = card.get("payment_method") or {}
        issuer = card.get("issuer") or {}
        return {
            "success": True,
            "customer_id": str(customer_id),
            "card_id": str(card.get("id")),
            "last_four": card.get("last_four_digits"),
            "brand": method.get("id"),
            "exp_month": card.get("expiration_month"),
            "exp_year": card.get("expiration_year"),
            "issuer_id": str(issuer["id"]) if issuer.get("id") else None,
        }

    async def list_cards(
        self,
        customer_id: Optional[str] = None,
        customer: Optional[Dict[str, Any]] = None,
        **kwargs: Any,
    ) -> Dict[str, Any]:
        """Ids and creation times of a customer's saved cards, found by id or email."""
        if not self._configured:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        if not customer_id and not (customer or {}).get("email"):
            return self._error("customer_id or email is required", error_code="VALIDATION_ERROR")
        try:
            token = self._seller_token(kwargs)
        except SellerCredentialError:
            return self._error(ERR_SELLER_REQUIRED, error_code="SELLER_NOT_CONNECTED")
        if not customer_id:
            customer_id, error = await self._find_customer(token, customer or {})
            if error:
                return error
            if not customer_id:
                return {"success": True, "customer_id": None, "cards": []}
        response, error = await self._call("GET", f"/v1/customers/{customer_id}/cards", token)
        if error:
            return error
        if response.status_code >= 400:
            return self._provider_error(response)
        return {
            "success": True,
            "customer_id": str(customer_id),
            "cards": [
                {"card_id": str(card["id"]), "created_at": card.get("date_created")}
                for card in response.json() or []
                if card.get("id")
            ],
        }

    async def delete_card(self, customer_id: str, card_id: str, **kwargs: Any) -> Dict[str, Any]:
        """Remove a saved card at Mercado Pago. A card that is already gone counts as deleted."""
        if not self._configured:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        if not customer_id or not card_id:
            return self._error("customer_id and card_id are required", error_code="VALIDATION_ERROR")
        try:
            token = self._seller_token(kwargs)
        except SellerCredentialError:
            return self._error(ERR_SELLER_REQUIRED, error_code="SELLER_NOT_CONNECTED")
        response, error = await self._call(
            "DELETE", f"/v1/customers/{customer_id}/cards/{card_id}", token
        )
        if error:
            return error
        if response.status_code == 404:
            return {"success": True, "already_deleted": True}
        if response.status_code >= 400:
            return self._provider_error(response)
        return {"success": True}

    async def get_charge(self, charge_id: str, **kwargs: Any) -> Dict[str, Any]:
        """Re-read a payment with the seller's token: the source of truth for webhooks."""
        if not self._configured:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        if not charge_id:
            return self._error("charge_id is required", error_code="VALIDATION_ERROR")
        try:
            token = self._seller_token(kwargs)
        except SellerCredentialError:
            return self._error(ERR_SELLER_REQUIRED, error_code="SELLER_NOT_CONNECTED")
        try:
            response = await self._request("GET", f"/v1/payments/{charge_id}", token=token)
        except httpx.TimeoutException:
            return self._error("Mercado Pago request timed out", error_code="GATEWAY_TIMEOUT")
        except httpx.HTTPError as exc:
            _logger.error("Mercado Pago read transport failed (%s)", type(exc).__name__)
            return self._error("Mercado Pago request failed", error_code="GATEWAY_ERROR")
        if response.status_code >= 400:
            return self._provider_error(response)
        return self._normalize_payment(response.json())

    async def cancel_charge(self, charge_id: str, **kwargs: Any) -> Dict[str, Any]:
        """Cancel an unpaid payment so it can no longer be paid.

        When Mercado Pago refuses (already approved or already cancelled), returns the
        payment as it stands, so the caller decides from ``charge_status``.
        """
        if not self._configured:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        try:
            token = self._seller_token(kwargs)
        except SellerCredentialError:
            return self._error(ERR_SELLER_REQUIRED, error_code="SELLER_NOT_CONNECTED")
        try:
            response = await self._request(
                "PUT", f"/v1/payments/{charge_id}", token=token, json_body={"status": "cancelled"})
        except httpx.TimeoutException:
            return self._error("Mercado Pago request timed out", error_code="GATEWAY_TIMEOUT")
        except httpx.HTTPError as exc:
            _logger.error("Mercado Pago cancel transport failed (%s)", type(exc).__name__)
            return self._error("Mercado Pago request failed", error_code="GATEWAY_ERROR")
        if response.status_code >= 400:
            return await self.get_charge(charge_id, **kwargs)
        return self._normalize_payment(response.json())

    async def refund_charge(
        self,
        charge_id: Optional[str] = None,
        payment_intent_id: Optional[str] = None,
        amount: Optional[float] = None,
        idempotency_key: Optional[str] = None,
        **kwargs: Any,
    ) -> Dict[str, Any]:
        """Full or partial refund (``amount_cents`` preferred over ``amount`` in reais).

        In Split 1:1 the refund is taken from the seller's balance; if it is short,
        Mercado Pago refunds only the marketplace's share and the venue owes the rest.
        """
        if not self._configured:
            return self._error(ERR_NOT_CONFIGURED, error_code="GATEWAY_UNAVAILABLE")
        charge_id = charge_id or payment_intent_id
        if not charge_id:
            return self._error("charge_id is required", error_code="VALIDATION_ERROR")
        if not idempotency_key:
            return self._error("An idempotency key is required", error_code="VALIDATION_ERROR")
        try:
            token = self._seller_token(kwargs)
        except SellerCredentialError:
            return self._error(ERR_SELLER_REQUIRED, error_code="SELLER_NOT_CONNECTED")
        amount_cents = kwargs.get("amount_cents")
        if amount_cents is None and amount:
            amount_cents = int((Decimal(str(amount)) * 100).to_integral_value())
        body = {"amount": _cents_to_reais(amount_cents)} if amount_cents else {}
        try:
            response = await self._request(
                "POST",
                f"/v1/payments/{charge_id}/refunds",
                token=token,
                json_body=body,
                idempotency_key=idempotency_key,
            )
        except httpx.TimeoutException:
            return self._error("Mercado Pago request timed out", error_code="GATEWAY_TIMEOUT")
        except httpx.HTTPError as exc:
            _logger.error("Mercado Pago refund transport failed (%s)", type(exc).__name__)
            return self._error("Mercado Pago request failed", error_code="GATEWAY_ERROR")
        if response.status_code >= 400:
            return self._provider_error(response)
        refund = response.json()
        return {
            "status": "success",
            "provider": self.GATEWAY_NAME,
            "refund_id": str(refund.get("id")) if refund.get("id") is not None else None,
            "charge_id": charge_id,
            "amount_refunded": _reais_to_cents(refund.get("amount")),
            "refund_status": refund.get("status"),
        }

    def verify_webhook(
        self,
        x_signature: Optional[str],
        x_request_id: Optional[str],
        data_id: Optional[str],
    ) -> bool:
        return verify_webhook_signature(self._webhook_secret, x_signature, x_request_id, data_id)

    async def health_check(self) -> Dict[str, Any]:
        return {"healthy": self._configured, "gateway": self.GATEWAY_NAME}
