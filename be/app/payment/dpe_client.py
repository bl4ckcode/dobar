import os
from urllib.parse import urlsplit
import httpx
import uuid
from decimal import Decimal, ROUND_HALF_UP
from typing import Optional, Dict, Any
from datetime import datetime

DPE_URL = os.getenv("DPE_URL", "http://localhost:8001")
DPE_SERVICE_SECRET = os.getenv("DPE_SERVICE_SECRET", "dev-secret")
DPE_TIMEOUT = float(os.getenv("DPE_TIMEOUT", "30"))


def cents_to_float(cents: int) -> float:
    return cents / 100.0


def float_to_cents(amount: float) -> int:
    return int((Decimal(str(amount)) * 100).quantize(Decimal("1"), rounding=ROUND_HALF_UP))


class DPEClient:
    def __init__(self, base_url: str = None, service_secret: str = None):
        self.base_url = base_url or DPE_URL
        self.service_secret = service_secret or DPE_SERVICE_SECRET
        self._client: Optional[httpx.AsyncClient] = None
    
    async def _get_client(self) -> httpx.AsyncClient:
        if self._client is None:
            self._client = httpx.AsyncClient(
                base_url=self.base_url,
                timeout=DPE_TIMEOUT,
            )
        return self._client

    async def save_card(self, user_id: int, token: str, customer_info: dict, idempotency_key: str,
                        billing_address: dict | None = None) -> dict:
        client = await self._get_client()
        body = {"user_id": str(user_id), "token": token, "customer_info": customer_info,
                "idempotency_key": idempotency_key}
        if billing_address:
            body["billing_address"] = billing_address
        response = await client.post(
            "/cards",
            json=body,
            headers=self._headers(idempotency_key),
        )
        try:
            result = response.json()
        except ValueError:
            result = {"message": "Payment service returned an invalid response"}
        if response.status_code not in (200, 201):
            return {"status": "error", "http_status": response.status_code,
                    "error_code": result.get("error_code", "SERVER_UNAVAILABLE"),
                    "message": result.get("message", "Unable to save card")}
        return result
    
    def _headers(self, idempotency_key: str = None) -> Dict[str, str]:
        headers = {
            "X-Service-Auth": self.service_secret,
            "X-Request-ID": str(uuid.uuid4()),
            "Content-Type": "application/json",
        }
        if idempotency_key:
            headers["X-Idempotency-Key"] = idempotency_key
        return headers
    
    async def plan_checkout(self, reference: str, plan: str, cycle: str, amount_cents: int) -> str:
        # Imported here: the payment contract tests load this file without `app` on sys.path.
        from app.errors import APIError, ErrorCode

        unavailable = APIError(503, ErrorCode.SERVER_UNAVAILABLE, "Mercado Pago indisponível.")
        if not self.service_secret or self.service_secret == "dev-secret":
            raise unavailable
        client = await self._get_client()
        try:
            response = await client.post(
                "/mercadopago/plans/checkout",
                json={"reference": reference, "plan": plan, "cycle": cycle, "amount_cents": amount_cents},
                headers=self._headers(reference),
            )
            response.raise_for_status()
            url = response.json()["checkout_url"]
            if not isinstance(url, str):
                raise unavailable
            target = urlsplit(url)
            if target.scheme != "https" or target.netloc not in ("www.mercadopago.com.br", "sandbox.mercadopago.com.br"):
                raise unavailable
            return url
        except (httpx.HTTPError, ValueError, TypeError, KeyError):
            raise unavailable from None

    async def charge(
        self,
        order_id: int,
        user_id: int,
        bar_id: int,
        amount: float,
        currency: str,
        country: str,
        payment_method: Dict[str, Any],
        idempotency_key: str,
        metadata: Dict[str, Any] = None,
        description: str = None,
        customer_info: Dict[str, Any] = None,
        proration_info: Dict[str, Any] = None,
        seller_credential: Optional[str] = None,
    ) -> Dict[str, Any]:
        client = await self._get_client()
        
        payload = {
            "order_id": str(order_id),
            "user_id": str(user_id),
            "bar_id": str(bar_id),
            "amount_cents": float_to_cents(amount),
            "currency": currency,
            "country": country,
            "payment_method": payment_method,
            "idempotency_key": idempotency_key,
            "metadata": metadata or {},
        }
        if description:
            payload["description"] = description
        if customer_info:
            payload["customer_info"] = customer_info
        if proration_info:
            payload["proration_info"] = proration_info
        if seller_credential:
            # Opaque to BE; routes the charge to the venue's Mercado Pago account.
            payload["seller_credential"] = seller_credential
        
        response = await client.post(
            "/payments/charge",
            json=payload,
            headers=self._headers(idempotency_key),
        )
        
        if response.status_code == 200:
            data = response.json()
            return {
                "status": data.get("status", "succeeded"),
                "payment_id": data["payment_id"],
                "gateway": data["gateway"],
                "gateway_id": data["gateway_id"],
                "amount": cents_to_float(data["amount_cents"]),
                "currency": data["currency"],
                "created_at": data["created_at"],
                "pix_qr_code": data.get("pix_qr_code"),
                "pix_copia_e_cola": data.get("pix_copia_e_cola"),
                "pix_qr_code_url": data.get("pix_qr_code_url"),
                "pix_qr_code_base64": data.get("pix_qr_code_base64"),
                "pix_expires_at": data.get("pix_expires_at"),
                "card_last_four": data.get("card_last_four"),
                "card_brand": data.get("card_brand"),
                "acquirer_message": data.get("acquirer_message"),
                "proration_credit_cents": data.get("proration_credit_cents"),
                "seller_user_id": data.get("seller_user_id"),
            }
        
        error_data = response.json()
        return {
            "status": "error",
            "error_code": error_data.get("error_code", "UNKNOWN"),
            "message": error_data.get("message", "Payment failed"),
            "details": error_data.get("details"),
            "http_status": response.status_code,
        }
    
    async def refund(
        self,
        payment_id: str,
        amount: float = None,
        reason: str = None,
        idempotency_key: str = None,
        seller_credential: Optional[str] = None,
    ) -> Dict[str, Any]:
        client = await self._get_client()
        
        idempotency_key = idempotency_key or str(uuid.uuid4())
        
        payload = {
            "payment_id": payment_id,
            "idempotency_key": idempotency_key,
        }
        if amount is not None:
            payload["amount_cents"] = float_to_cents(amount)
        if reason:
            payload["reason"] = reason
        if seller_credential:
            payload["seller_credential"] = seller_credential
        
        response = await client.post(
            "/payments/refund",
            json=payload,
            headers=self._headers(idempotency_key),
        )
        
        if response.status_code == 200:
            data = response.json()
            return {
                "status": "succeeded",
                "refund_id": data["refund_id"],
                "payment_id": data["payment_id"],
                "amount": cents_to_float(data["amount_cents"]),
                "created_at": data["created_at"],
            }
        
        error_data = response.json()
        return {
            "status": "error",
            "error_code": error_data.get("error_code", "UNKNOWN"),
            "message": error_data.get("message", "Refund failed"),
            "http_status": response.status_code,
        }
    
    async def mercadopago_cancel_payment(self, gateway_id: str, seller_credential: str) -> Dict[str, Any]:
        return await self._mercadopago(
            "cancel", {"gateway_id": gateway_id, "seller_credential": seller_credential}, prefix="payments/")

    async def _mercadopago(self, path: str, body: Dict[str, Any], prefix: str = "oauth/") -> Dict[str, Any]:
        client = await self._get_client()
        try:
            response = await client.post(f"/mercadopago/{prefix}{path}", json=body, headers=self._headers())
        except httpx.HTTPError as exc:
            # Callers treat an error dict as a controlled failure; a transport
            # error must not surface as a 500 mid-OAuth-callback.
            return {"status": "error", "error_code": "SERVER_UNAVAILABLE",
                    "message": f"Payment engine unreachable ({type(exc).__name__})", "http_status": 503}
        try:
            data = response.json()
        except ValueError:
            data = {}
        if response.status_code == 200:
            return data
        return {
            "status": "error",
            "http_status": response.status_code,
            "error_code": data.get("error_code", "SERVER_UNAVAILABLE"),
            "message": data.get("message", "Mercado Pago authorization failed"),
        }

    async def mercadopago_authorization_url(self, state: str, code_challenge: str) -> Dict[str, Any]:
        return await self._mercadopago(
            "authorize-url", {"state": state, "code_challenge": code_challenge}
        )

    async def mercadopago_exchange(self, code: str, code_verifier: Optional[str]) -> Dict[str, Any]:
        body = {"code": code}
        if code_verifier:
            body["code_verifier"] = code_verifier
        return await self._mercadopago("exchange", body)

    async def mercadopago_refresh(self, seller_credential: str) -> Dict[str, Any]:
        return await self._mercadopago("refresh", {"seller_credential": seller_credential})

    async def mercadopago_save_card(
        self, seller_credential: str, card_token: str, customer: Dict[str, Any],
        idempotency_key: str, customer_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        body: Dict[str, Any] = {
            "seller_credential": seller_credential, "card_token": card_token,
            "customer": customer, "idempotency_key": idempotency_key,
        }
        if customer_id:
            body["customer_id"] = customer_id
        return await self._mercadopago("", body, prefix="cards")

    async def mercadopago_list_cards(
        self, seller_credential: str, customer_id: Optional[str] = None, email: Optional[str] = None
    ) -> Dict[str, Any]:
        body = {"seller_credential": seller_credential}
        body.update({"customer_id": customer_id} if customer_id else {"email": email})
        return await self._mercadopago("list", body, prefix="cards/")

    async def mercadopago_delete_card(
        self, seller_credential: str, customer_id: str, card_id: str
    ) -> Dict[str, Any]:
        return await self._mercadopago(
            "delete",
            {"seller_credential": seller_credential, "customer_id": customer_id, "card_id": card_id},
            prefix="cards/",
        )

    async def get_payment(self, payment_id: str) -> Dict[str, Any]:
        client = await self._get_client()
        
        response = await client.get(
            f"/payments/{payment_id}",
            headers=self._headers(),
        )
        
        if response.status_code == 200:
            data = response.json()
            return {
                "status": "found",
                "payment_id": data["payment_id"],
                "payment_status": data["status"],
                "amount": cents_to_float(data["amount_cents"]),
                "currency": data["currency"],
                "gateway": data["gateway"],
                "refunded_amount": cents_to_float(data.get("refunded_amount_cents", 0)),
                "created_at": data["created_at"],
            }
        
        return {
            "status": "error",
            "error_code": "NOT_FOUND",
            "message": f"Payment {payment_id} not found",
        }
    
    async def generate_pix(
        self,
        order_id: int,
        amount: float,
        description: str,
        payer_name: str = None,
        payer_document: str = None,
        expires_in: int = 3600,
    ) -> Dict[str, Any]:
        client = await self._get_client()
        
        payload = {
            "order_id": str(order_id),
            "amount_cents": float_to_cents(amount),
            "description": description,
            "expiration_seconds": expires_in,
        }
        if payer_name and payer_document:
            payload["payer_info"] = {
                "name": payer_name,
                "document": payer_document,
            }
        
        response = await client.post(
            "/pix/generate",
            json=payload,
            headers=self._headers(),
        )
        
        if response.status_code == 200:
            data = response.json()
            return {
                "status": "succeeded",
                "pix_id": data["pix_id"],
                "brcode": data["brcode"],
                "qr_code_base64": data["qr_code_base64"],
                "expires_at": data["expires_at"],
                "pix_status": data.get("status", "pending"),
            }
        
        error_data = response.json()
        return {
            "status": "error",
            "error_code": error_data.get("error_code", "GENERATION_FAILED"),
            "message": error_data.get("message", "PIX generation failed"),
        }
    
    async def health_check(self) -> Dict[str, Any]:
        client = await self._get_client()
        
        try:
            response = await client.get("/health")
            if response.status_code == 200:
                return response.json()
        except Exception as e:
            return {"status": "unhealthy", "error": str(e)}
        
        return {"status": "unhealthy"}
    
    async def close(self):
        if self._client:
            await self._client.aclose()
            self._client = None

    async def trial_setup(
        self,
        bar_id: int,
        owner_id: int,
        plan: str,
        payment_method_id: str,
        customer_email: str,
        customer_name: str,
        trial_days: int = 7,
        idempotency_key: str = None,
        metadata: Dict[str, Any] = None,
    ) -> Dict[str, Any]:
        client = await self._get_client()

        idempotency_key = idempotency_key or str(uuid.uuid4())

        payload = {
            "bar_id": str(bar_id),
            "owner_id": str(owner_id),
            "plan": plan,
            "trial_days": trial_days,
            "payment_method_id": payment_method_id,
            "customer_email": customer_email,
            "customer_name": customer_name,
            "idempotency_key": idempotency_key,
            "metadata": metadata or {},
        }

        response = await client.post(
            "/subscriptions/trial/setup",
            json=payload,
            headers=self._headers(idempotency_key),
        )

        if response.status_code == 200:
            data = response.json()
            return {
                "status": data.get("status", "succeeded"),
                "setup_intent_id": data["setup_intent_id"],
                "client_secret": data["client_secret"],
                "stripe_customer_id": data["stripe_customer_id"],
                "trial_ends_at": data["trial_ends_at"],
                "payment_method_id": data["payment_method_id"],
            }

        error_data = response.json()
        return {
            "status": "error",
            "error_code": error_data.get("error_code", "TRIAL_SETUP_FAILED"),
            "message": error_data.get("message", "Trial setup failed"),
            "http_status": response.status_code,
        }

    async def capture(
        self,
        payment_id: str,
        amount_cents: int,
        idempotency_key: str = None,
    ) -> Dict[str, Any]:
        client = await self._get_client()

        idempotency_key = idempotency_key or str(uuid.uuid4())

        payload = {
            "payment_id": payment_id,
            "amount_cents": amount_cents,
            "idempotency_key": idempotency_key,
        }

        response = await client.post(
            "/payments/capture",
            json=payload,
            headers=self._headers(idempotency_key),
        )

        if response.status_code == 200:
            data = response.json()
            return {
                "status": data.get("status", "captured"),
                "payment_id": data["payment_id"],
                "amount_cents": data["amount_cents"],
                "gateway": data["gateway"],
                "captured_at": data["captured_at"],
            }

        error_data = response.json()
        return {
            "status": "error",
            "error_code": error_data.get("error_code", "CAPTURE_FAILED"),
            "message": error_data.get("message", "Payment capture failed"),
            "http_status": response.status_code,
        }


_dpe_client: Optional[DPEClient] = None

def get_dpe_client() -> DPEClient:
    global _dpe_client
    if _dpe_client is None:
        _dpe_client = DPEClient()
    return _dpe_client

async def close_dpe_client():
    global _dpe_client
    if _dpe_client:
        await _dpe_client.close()
        _dpe_client = None
