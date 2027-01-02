import asyncio
import base64
import hashlib
import logging
import os
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict

import httpx

from .dependencies import (
    gateway_registry,
    generate_pix_id,
    generate_refund_id,
    payment_store,
)
from .middleware import (
    DPE_VERSION,
    RequestContext,
    error_code_to_http_status,
)
from .schemas import (
    CaptureRequestAPI,
    CaptureResponseAPI,
    ChargeRequestAPI,
    ChargeResponseAPI,
    ErrorResponse,
    HealthResponse,
    MercadoPagoAuthorizeRequest,
    MercadoPagoCancelRequest,
    MercadoPagoPlanRequest,
    MercadoPagoAuthorizeResponse,
    MercadoPagoCredentialResponse,
    MercadoPagoExchangeRequest,
    MercadoPagoDeleteCardRequest,
    MercadoPagoListCardsRequest,
    MercadoPagoListCardsResponse,
MercadoPagoRefreshRequest,
MercadoPagoSaveCardRequest,
MercadoPagoSavedCardResponse,
    PaymentMethodTypeAPI,
    PaymentStatusResponse,
    PixGenerateRequest,
    PixGenerateResponse,
    RefundRequestAPI,
    RefundResponseAPI,
    SaveCardRequestAPI,
    SaveCardResponseAPI,
    TrialSetupRequestAPI,
    TrialSetupResponseAPI,
)

logger = logging.getLogger("dobar.payment.api")


class PaymentRoutes:

    @staticmethod
    async def save_card(
        request: SaveCardRequestAPI,
    ) -> tuple[SaveCardResponseAPI | ErrorResponse, int]:
        ctx = RequestContext.get_current()
        request_id = ctx.request_id if ctx else str(uuid.uuid4())
        cache_key = f"card:{request.idempotency_key}"
        fingerprint = hashlib.sha256(request.model_dump_json().encode()).hexdigest()
        if payment_store.idempotency_conflicts(cache_key, fingerprint):
            return (
                ErrorResponse(
                    error_code="IDEMPOTENCY_CONFLICT",
                    message="Card registration key was already used for another request",
                    request_id=request_id,
                ),
                409,
            )
        cached = payment_store.check_idempotency(cache_key)
        if cached:
            return SaveCardResponseAPI(**cached), 200
        gateway = gateway_registry.get("stone")
        if not gateway:
            return (
                ErrorResponse(
                    error_code="GATEWAY_UNAVAILABLE",
                    message="PagarMe is unavailable",
                    request_id=request_id,
                ),
                503,
            )
        result = await gateway.save_card(
            user_id=request.user_id,
            token=request.token,
            customer=request.customer_info.model_dump(exclude_none=True),
            idempotency_key=request.idempotency_key,
            **(
                {"billing_address": request.billing_address.model_dump(exclude_none=True)}
                if request.billing_address
                else {}
            ),
        )
        if result.get("status") == "error":
            code = result.get("error_code", "GATEWAY_ERROR")
            return ErrorResponse(
                error_code=code,
                message=result.get("message", "Card registration failed"),
                request_id=request_id,
            ), error_code_to_http_status(code)
        response = SaveCardResponseAPI(**result)
        payment_store.store_idempotency(
            cache_key, response.model_dump(mode="json"), request_fingerprint=fingerprint
        )
        return response, 200

    @staticmethod
    async def create_charge(
        request: ChargeRequestAPI,
    ) -> tuple[ChargeResponseAPI | ErrorResponse, int]:
        ctx = RequestContext.get_current()
        request_id = ctx.request_id if ctx else str(uuid.uuid4())

        # The seller credential is re-sealed on every token refresh, so a retry
        # of the same charge may carry a different one: it is not part of the
        # request's identity.
        fingerprint = hashlib.sha256(
            request.model_dump_json(exclude={"seller_credential"}).encode()
        ).hexdigest()
        if payment_store.idempotency_conflicts(request.idempotency_key, fingerprint):
            return (
                ErrorResponse(
                    error_code="IDEMPOTENCY_CONFLICT",
                    message="Payment key was already used for another request",
                    request_id=request_id,
                ),
                409,
            )
        cached = payment_store.check_idempotency(request.idempotency_key)
        if cached:
            logger.info(f"[{request_id}] Returning cached response for idempotency key")
            return ChargeResponseAPI(**cached), 200

        if request.seller_credential:
            # Split 1:1: the charge belongs to the venue's Mercado Pago account.
            marketplace = gateway_registry.get("mercadopago")
            gateway_result = ("mercadopago", marketplace) if marketplace else None
        else:
            gateway_result = gateway_registry.get_for_country(request.country)
        if not gateway_result:
            return (
                ErrorResponse(
                    error_code="GATEWAY_UNAVAILABLE",
                    message=f"No gateway available for country: {request.country}",
                    request_id=request_id,
                ),
                503,
            )

        gateway_name, gateway = gateway_result
        payment_uuid = uuid.uuid5(uuid.NAMESPACE_URL, "dobar-charge:" + request.idempotency_key)
        payment_id = f"pay_{payment_uuid.hex[:16]}"
        now = datetime.now(timezone.utc)

        proration_credit_cents = None
        if request.proration_info:
            credit = request.proration_info.credit_amount_cents
            effective = request.amount_cents - credit
            proration_credit_cents = credit

            if request.proration_info.upgrade_date < request.proration_info.cycle_start:
                return (
                    ErrorResponse(
                        error_code="VALIDATION_ERROR",
                        message="upgrade_date cannot be before cycle_start",
                        request_id=request_id,
                    ),
                    400,
                )

            if request.proration_info.upgrade_date > request.proration_info.cycle_end:
                return (
                    ErrorResponse(
                        error_code="VALIDATION_ERROR",
                        message="upgrade_date cannot be after cycle_end",
                        request_id=request_id,
                    ),
                    400,
                )

            if effective <= 0:
                response = ChargeResponseAPI(
                    payment_id=payment_id,
                    status="credit_applied",
                    gateway="internal",
                    gateway_id="proration_credit",
                    amount_cents=0,
                    currency=request.currency,
                    created_at=now,
                    proration_credit_cents=credit,
                )
                payment_store.store_payment(
                    payment_id,
                    {
                        "payment_id": payment_id,
                        "status": "credit_applied",
                        "gateway": "internal",
                        "gateway_id": "proration_credit",
                        "amount_cents": 0,
                        "original_amount_cents": request.amount_cents,
                        "proration_credit_cents": credit,
                        "currency": request.currency,
                        "order_id": request.order_id,
                        "user_id": request.user_id,
                        "bar_id": request.bar_id,
                        "proration": {
                            "previous_plan": request.proration_info.previous_plan,
                            "new_plan": request.proration_info.new_plan,
                        },
                        "refunded_amount_cents": 0,
                        "created_at": now.isoformat(),
                    },
                )
                payment_store.store_idempotency(
                    request.idempotency_key,
                    response.model_dump(mode="json"),
                    request_fingerprint=fingerprint,
                )
                logger.info(
                    f"[{request_id}] Proration credit fully covers upgrade for payment {payment_id}"
                )
                return response, 200

        try:
            payment_method = request.payment_method
            effective_amount = request.amount_cents
            if proration_credit_cents:
                effective_amount = request.amount_cents - proration_credit_cents

            charge_kwargs: Dict[str, Any] = {
                "amount": effective_amount / 100.0,
                "currency": request.currency,
                "idempotency_key": request.idempotency_key,
                "metadata": {
                    **request.metadata,
                    "order_id": request.order_id,
                    "user_id": request.user_id,
                    "bar_id": request.bar_id,
                    "dpe_payment_id": payment_id,
                },
            }
            if gateway_name in ("stone", "mercadopago"):
                charge_kwargs["amount_cents"] = effective_amount
            if gateway_name == "mercadopago":
                charge_kwargs["seller_credential"] = request.seller_credential
                charge_kwargs["order_id"] = request.order_id
                if request.description:
                    charge_kwargs["description"] = request.description

            if proration_credit_cents:
                charge_kwargs["metadata"]["proration_credit_cents"] = proration_credit_cents

            if request.customer_info:
                charge_kwargs["customer"] = {
                    "name": request.customer_info.name,
                    "email": request.customer_info.email,
                    "document": request.customer_info.document,
                    # Use explicit type if provided; derive from document length as fallback
                    "type": request.customer_info.type
                    or ("individual" if len(request.customer_info.document) == 11 else "company"),
                    "document_type": "CPF" if len(request.customer_info.document) == 11 else "CNPJ",
                }
                if request.customer_info.phone:
                    charge_kwargs["customer"]["phone"] = request.customer_info.phone
                if request.customer_info.address:
                    charge_kwargs["customer"]["address"] = request.customer_info.address.model_dump(
                        exclude_none=True
                    )
                charge_kwargs["customer"]["code"] = f"dobar_user_{request.user_id}"[:52]

            if payment_method.type == PaymentMethodTypeAPI.CARD:
                charge_kwargs["payment_method"] = {
                    "type": "card",
                    "token": payment_method.token,
                    "card_id": payment_method.card_id,
                    "installments": payment_method.installments,
                }
                if payment_method.provider_method_id:
                    charge_kwargs["payment_method"]["payment_method_id"] = (
                        payment_method.provider_method_id
                    )
                if payment_method.issuer_id:
                    charge_kwargs["payment_method"]["issuer_id"] = payment_method.issuer_id
                if payment_method.customer_id:
                    charge_kwargs["payment_method"]["customer_id"] = payment_method.customer_id
            elif payment_method.type == PaymentMethodTypeAPI.PIX:
                pm = {
                    "type": "pix",
                }
                if payment_method.expires_in:
                    pm["expires_in"] = payment_method.expires_in
                charge_kwargs["payment_method"] = pm

            result = await gateway.create_charge(**charge_kwargs)

            if result.get("status") == "error":
                error_code = result.get("error_code", "PAYMENT_DECLINED")
                return ErrorResponse(
                    error_code=error_code,
                    message=result.get("message", "Payment failed"),
                    details={
                        "gateway": gateway_name,
                        "gateway_code": result.get("gateway_code"),
                    },
                    request_id=request_id,
                ), error_code_to_http_status(error_code)

            response = ChargeResponseAPI(
                payment_id=payment_id,
                status=result.get("status", "succeeded"),
                gateway=gateway_name,
                gateway_id=result.get("charge_id")
                or result.get("transaction_id")
                or result.get("id")
                or "",
                amount_cents=request.amount_cents,
                currency=request.currency,
                created_at=now,
                pix_qr_code=result.get("pix_qr_code"),
                pix_copia_e_cola=result.get("pix_copia_e_cola"),
                pix_expires_at=result.get("pix_expires_at"),
                pix_qr_code_url=result.get("pix_qr_code_url"),
                pix_qr_code_base64=result.get("pix_qr_code_base64"),
                card_last_four=result.get("card_last_four"),
                card_brand=result.get("card_brand"),
                proration_credit_cents=proration_credit_cents,
                seller_user_id=result.get("seller_user_id"),
            )

            stored = {
                "payment_id": payment_id,
                "status": response.status,
                "gateway": gateway_name,
                "gateway_id": response.gateway_id,
                "gateway_order_id": result.get("order_id"),
                "gateway_transaction_id": result.get("transaction_id"),
                "amount_cents": request.amount_cents,
                "currency": request.currency,
                "order_id": request.order_id,
                "user_id": request.user_id,
                "bar_id": request.bar_id,
                "refunded_amount_cents": 0,
                "created_at": now.isoformat(),
            }
            if result.get("seller_user_id"):
                stored["seller_user_id"] = result["seller_user_id"]
            if proration_credit_cents:
                stored["proration_credit_cents"] = proration_credit_cents
                stored["effective_amount_cents"] = request.amount_cents - proration_credit_cents

            payment_store.store_payment(payment_id, stored)

            payment_store.store_idempotency(
                request.idempotency_key,
                response.model_dump(mode="json"),
                request_fingerprint=fingerprint,
            )

            logger.info(f"[{request_id}] Payment {payment_id} created via {gateway_name}")
            return response, 200

        except Exception as e:
            logger.error("[%s] Payment failed (%s)", request_id, type(e).__name__)
            return (
                ErrorResponse(
                    error_code="GATEWAY_ERROR",
                    message="Payment provider request failed",
                    details={"gateway": gateway_name},
                    request_id=request_id,
                ),
                502,
            )

    @staticmethod
    async def create_refund(request: RefundRequestAPI) -> tuple[RefundResponseAPI | ErrorResponse, int]:
        ctx = RequestContext.get_current()
        request_id = ctx.request_id if ctx else str(uuid.uuid4())
        
        cached = payment_store.check_idempotency(request.idempotency_key)
        if cached:
            return RefundResponseAPI(**cached), 200
        
        payment = payment_store.get_payment(request.payment_id)
        if not payment:
            return ErrorResponse(
                error_code="NOT_FOUND",
                message=f"Payment not found: {request.payment_id}",
                request_id=request_id,
            ), 404
        
        gateway_name = payment.get("gateway")
        gateway = gateway_registry.get(gateway_name)
        if not gateway:
            return ErrorResponse(
                error_code="GATEWAY_ERROR",
                message=f"Gateway not available: {gateway_name}",
                request_id=request_id,
            ), 503
        
        refund_amount_cents = request.amount_cents or payment["amount_cents"]
        remaining = payment["amount_cents"] - payment.get("refunded_amount_cents", 0)
        
        if refund_amount_cents > remaining:
            return ErrorResponse(
                error_code="VALIDATION_ERROR",
                message=f"Refund amount {refund_amount_cents} exceeds remaining {remaining}",
                request_id=request_id,
            ), 400
        
        refund_kwargs: Dict[str, Any] = {}
        if gateway_name == "mercadopago":
            if not request.seller_credential:
                return ErrorResponse(
                    error_code="SELLER_NOT_CONNECTED",
                    message="The venue's Mercado Pago credential is required",
                    request_id=request_id,
                ), 409
            refund_kwargs = {
                "seller_credential": request.seller_credential,
                "amount_cents": refund_amount_cents,
            }

        try:
            result = await gateway.refund_charge(
                charge_id=payment.get("gateway_id"),
                amount=refund_amount_cents / 100.0,
                idempotency_key=request.idempotency_key,
                **refund_kwargs,
            )
            
            if result.get("status") == "error":
                refund_error = result.get("error_code", "GATEWAY_ERROR")
                return ErrorResponse(
                    error_code=refund_error,
                    message=result.get("message", "Refund failed"),
                    request_id=request_id,
                ), (409 if refund_error.startswith("SELLER_") else 502)
            
            refund_id = generate_refund_id()
            now = datetime.now(timezone.utc)
            
            new_refunded = payment.get("refunded_amount_cents", 0) + refund_amount_cents
            new_status = "refunded" if new_refunded >= payment["amount_cents"] else "partially_refunded"
            payment_store.update_payment(request.payment_id, {
                "refunded_amount_cents": new_refunded,
                "status": new_status,
            })
            
            response = RefundResponseAPI(
                refund_id=refund_id,
                payment_id=request.payment_id,
                status="succeeded",
                amount_cents=refund_amount_cents,
                created_at=now,
            )
            
            payment_store.store_refund(refund_id, response.model_dump(mode="json"))
            payment_store.store_idempotency(
                request.idempotency_key,
                response.model_dump(mode="json"),
            )
            
            logger.info(f"[{request_id}] Refund {refund_id} created for payment {request.payment_id}")
            return response, 200
            
        except Exception as e:
            logger.exception(f"[{request_id}] Refund failed: {e}")
            return ErrorResponse(
                error_code="GATEWAY_ERROR",
                message=str(e),
                request_id=request_id,
            ), 502

    @staticmethod
    async def get_payment(payment_id: str) -> tuple[PaymentStatusResponse | ErrorResponse, int]:
        ctx = RequestContext.get_current()
        request_id = ctx.request_id if ctx else str(uuid.uuid4())

        payment = payment_store.get_payment(payment_id)
        if not payment:
            return (
                ErrorResponse(
                    error_code="NOT_FOUND",
                    message=f"Payment not found: {payment_id}",
                    request_id=request_id,
                ),
                404,
            )

        if payment.get("gateway") == "stone" and payment.get("status") in {
            "pending",
            "processing",
            "authorized",
        }:
            gateway = gateway_registry.get("stone")
            if gateway and payment.get("gateway_id"):
                result = await gateway.get_charge(payment["gateway_id"])
                if result.get("status") in {
                    "succeeded",
                    "failed",
                    "refunded",
                    "disputed",
                    "authorized",
                }:
                    payment_store.update_payment(payment_id, {"status": result["status"]})
                    payment["status"] = result["status"]

        return (
            PaymentStatusResponse(
                payment_id=payment_id,
                status=payment["status"],
                amount_cents=payment["amount_cents"],
                currency=payment["currency"],
                gateway=payment["gateway"],
                refunded_amount_cents=payment.get("refunded_amount_cents", 0),
                created_at=datetime.fromisoformat(payment["created_at"]),
            ),
            200,
        )

    @staticmethod
    async def capture_payment(request: CaptureRequestAPI) -> tuple[CaptureResponseAPI | ErrorResponse, int]:
        ctx = RequestContext.get_current()
        request_id = ctx.request_id if ctx else str(uuid.uuid4())

        cached = payment_store.check_idempotency(request.idempotency_key)
        if cached:
            return CaptureResponseAPI(**cached), 200

        payment = payment_store.get_payment(request.payment_id)
        if not payment:
            return ErrorResponse(
                error_code="NOT_FOUND",
                message=f"Payment not found: {request.payment_id}",
                request_id=request_id,
            ), 404

        capturable_statuses = {"trial_active", "requires_capture", "authorized"}
        if payment.get("status") not in capturable_statuses:
            return ErrorResponse(
                error_code="VALIDATION_ERROR",
                message=f"Payment status '{payment.get('status')}' is not capturable",
                request_id=request_id,
            ), 400

        gateway_name = payment.get("gateway", "stripe")
        gateway = gateway_registry.get(gateway_name)
        if not gateway:
            return ErrorResponse(
                error_code="GATEWAY_UNAVAILABLE",
                message=f"Gateway not available: {gateway_name}",
                request_id=request_id,
            ), 503

        try:
            gateway_id = payment.get("gateway_id", "")
            result = await gateway.capture_charge(
                payment_intent_id=gateway_id,
                amount=request.amount_cents / 100.0,
                idempotency_key=request.idempotency_key,
            )

            if result.get("status") == "error":
                return ErrorResponse(
                    error_code=result.get("error_code", "GATEWAY_ERROR"),
                    message=result.get("message", "Capture failed"),
                    details={"gateway": gateway_name},
                    request_id=request_id,
                ), 502

            now = datetime.now(timezone.utc)
            payment_store.update_payment(request.payment_id, {
                "status": "captured",
                "captured_at": now.isoformat(),
                "captured_amount_cents": request.amount_cents,
            })

            response = CaptureResponseAPI(
                payment_id=request.payment_id,
                status="captured",
                amount_cents=request.amount_cents,
                gateway=gateway_name,
                captured_at=now,
            )

            payment_store.store_idempotency(
                request.idempotency_key,
                response.model_dump(mode="json"),
            )

            logger.info(f"[{request_id}] Captured payment {request.payment_id} via {gateway_name}")
            return response, 200

        except Exception as e:
            logger.exception(f"[{request_id}] Capture failed: {e}")
            return ErrorResponse(
                error_code="GATEWAY_ERROR",
                message=str(e),
                details={"gateway": gateway_name},
                request_id=request_id,
            ), 502


class SubscriptionRoutes:

    @staticmethod
    async def setup_trial(request: TrialSetupRequestAPI) -> tuple[TrialSetupResponseAPI | ErrorResponse, int]:
        ctx = RequestContext.get_current()
        request_id = ctx.request_id if ctx else str(uuid.uuid4())

        cached = payment_store.check_idempotency(request.idempotency_key)
        if cached:
            return TrialSetupResponseAPI(**cached), 200

        stripe_gw = gateway_registry.get("stripe")
        if not stripe_gw:
            return ErrorResponse(
                error_code="GATEWAY_UNAVAILABLE",
                message="Stripe gateway not available for subscription operations",
                request_id=request_id,
            ), 503

        try:
            customer_result = await stripe_gw.create_customer(
                customer={
                    "email": request.customer_email,
                    "name": request.customer_name,
                },
                metadata={
                    "bar_id": request.bar_id,
                    "owner_id": request.owner_id,
                    "plan": request.plan,
                },
            )

            if customer_result.get("status") == "error":
                return ErrorResponse(
                    error_code="GATEWAY_ERROR",
                    message=customer_result.get("message", "Failed to create Stripe customer"),
                    request_id=request_id,
                ), 502

            stripe_customer_id = customer_result["customer_id"]

            setup_result = await stripe_gw.create_setup_intent(
                customer_id=stripe_customer_id,
                payment_method_types=["card"],
                metadata={
                    "trial": "true",
                    "plan": request.plan,
                    "bar_id": request.bar_id,
                    **request.metadata,
                },
            )

            if setup_result.get("status") == "error":
                return ErrorResponse(
                    error_code="GATEWAY_ERROR",
                    message=setup_result.get("message", "Failed to create SetupIntent"),
                    request_id=request_id,
                ), 502

            trial_ends_at = datetime.now(tz=timezone.utc) + timedelta(days=request.trial_days)

            payment_store.store_payment(setup_result["setup_intent_id"], {
                "type": "trial",
                "status": "trial_active",
                "gateway": "stripe",
                "gateway_id": setup_result["setup_intent_id"],
                "stripe_customer_id": stripe_customer_id,
                "payment_method_id": request.payment_method_id,
                "trial_ends_at": trial_ends_at.isoformat(),
                "plan": request.plan,
                "bar_id": request.bar_id,
                "owner_id": request.owner_id,
                "created_at": datetime.now(timezone.utc).isoformat(),
            })

            response = TrialSetupResponseAPI(
                setup_intent_id=setup_result["setup_intent_id"],
                status=setup_result.get("status", "succeeded"),
                client_secret=setup_result.get("client_secret"),
                stripe_customer_id=stripe_customer_id,
                trial_ends_at=trial_ends_at,
                payment_method_id=request.payment_method_id,
            )

            payment_store.store_idempotency(
                request.idempotency_key,
                response.model_dump(mode="json"),
            )

            logger.info(f"[{request_id}] Trial setup for bar {request.bar_id}, plan {request.plan}, ends at {trial_ends_at.isoformat()}")
            return response, 200

        except Exception as e:
            logger.exception(f"[{request_id}] Trial setup failed: {e}")
            return ErrorResponse(
                error_code="GATEWAY_ERROR",
                message=str(e),
                request_id=request_id,
            ), 502


class PixRoutes:

    @staticmethod
    async def generate_brcode(request: PixGenerateRequest) -> tuple[PixGenerateResponse | ErrorResponse, int]:
        ctx = RequestContext.get_current()
        request_id = ctx.request_id if ctx else str(uuid.uuid4())
        
        try:
            from ..pix.brcode import PixBRCode
            
            pix_id = generate_pix_id()
            expires_at = datetime.now(timezone.utc) + timedelta(seconds=request.expiration_seconds)
            
            merchant_name = "BARZ"
            merchant_city = "SAO PAULO"
            pix_key = "pix@barz.app"
            
            brcode = PixBRCode(
                key=pix_key,
                receiver_name=merchant_name,
                receiver_city=merchant_city,
                amount=request.amount_cents / 100.0,
                txid=request.order_id,
                description=request.description,
            )
            
            brcode_str = brcode.generate()
            qr_code_base64 = f"data:image/png;base64,{base64.b64encode(brcode_str.encode()).decode()}"
            
            payment_store.store_pix(pix_id, {
                "pix_id": pix_id,
                "order_id": request.order_id,
                "amount_cents": request.amount_cents,
                "brcode": brcode_str,
                "status": "pending",
                "expires_at": expires_at.isoformat(),
            })
            
            return PixGenerateResponse(
                pix_id=pix_id,
                brcode=brcode_str,
                qr_code_base64=qr_code_base64,
                expires_at=expires_at,
                status="pending",
            ), 200
            
        except Exception as e:
            logger.exception(f"PIX BR Code generation failed: {e}")
            return ErrorResponse(
                error_code="GATEWAY_ERROR",
                message=f"Failed to generate PIX BR Code: {str(e)}",
                request_id=request_id,
            ), 500


class HealthRoutes:

    @staticmethod
    async def health_check() -> tuple[HealthResponse, int]:
        gateways_health = gateway_registry.get_health_status()
        
        gateway_status: Dict[str, str] = {}
        for name, healthy in gateways_health.items():
            gateway_status[name] = "healthy" if healthy else "degraded"
        
        all_healthy = all(gateways_health.values()) if gateways_health else True
        status = "healthy" if all_healthy else "degraded"
        
        return HealthResponse(
            status=status,
            version=DPE_VERSION,
            gateways=gateway_status,
        ), 200


async def _pagarme_provider_state(event_type: str, data: Dict[str, Any]) -> Dict[str, Any] | None:
    """Re-read the order (``order.*``) or charge (``charge.*``) a webhook names.

    Returns None when it cannot be read, so the caller answers 5xx and
    Pagar.me retries the delivery.
    """
    gateway = gateway_registry.get("stone")
    reference = data.get("id") if isinstance(data, dict) else None
    if not gateway or not isinstance(reference, str) or not reference:
        return None
    if event_type.startswith("order."):
        result = await gateway.get_order(reference)
    else:
        result = await gateway.get_charge(reference)
    if not isinstance(result, dict) or result.get("status") == "error":
        return None
    return result


class WebhookRoutes:

    @staticmethod
    async def process_gateway_webhook(
        gateway_name: str, payload_bytes: bytes, headers: dict, query: dict | None = None
    ) -> tuple[Dict[str, Any] | ErrorResponse, int]:
        ctx = RequestContext.get_current()
        request_id = ctx.request_id if ctx else str(uuid.uuid4())

        if gateway_name == "mercadopago":
            return await MercadoPagoRoutes.process_webhook(
                payload_bytes, headers, query or {}, request_id
            )

        from ..core.webhooks import WebhookHandler, WebhookVerificationError

        try:
            stripe_secret = os.getenv("STRIPE_WEBHOOK_SECRET")
            pagarme_secret = os.getenv("PAGARME_WEBHOOK_SECRET") or os.getenv("PAGARME_USERNAME")
            paypal_secret = os.getenv("PAYPAL_WEBHOOK_SECRET")

            handler = WebhookHandler(
                stripe_secret=stripe_secret,
                pagarme_secret=pagarme_secret,
                paypal_secret=paypal_secret,
                # Dashboard "Habilitar autenticação" (HTTP Basic).
                pagarme_basic_user=os.getenv("PAGARME_WEBHOOK_USER"),
                pagarme_basic_password=os.getenv("PAGARME_WEBHOOK_PASSWORD"),
            )

            # Verify and parse the payload using core webhooks implementation
            webhook_payload = handler.handle(payload_bytes, headers, gateway=gateway_name)

            logger.info(
                "[%s] Received valid webhook for %s: %s",
                request_id,
                gateway_name,
                webhook_payload.event_type,
            )

            # Determine normalized status based on the gateway's event
            normalized_status = "unknown"
            if webhook_payload.event_type in ["charge.paid", "order.paid"]:
                normalized_status = "succeeded"
            elif webhook_payload.event_type in [
                "charge.payment_failed",
                "order.payment_failed",
                "charge.failed",
            ]:
                normalized_status = "failed"
            elif webhook_payload.event_type in ["charge.refunded"]:
                normalized_status = "refunded"
            elif webhook_payload.event_type in [
                "charge.dispute.created",
                "dispute.created",
                "charge.chargedback",
            ]:
                normalized_status = "disputed"
            else:
                return {
                    "status": "ignored",
                    "reason": f"unhandled_event: {webhook_payload.event_type}",
                }, 200

            # Map the parsed webhook fields
            data = webhook_payload.data

            # Barz-Backend needs 'payment_id' and 'order_id'
            payment_id = webhook_payload.event_id
            order_id = ""
            amount_cents = data.get("amount", 0)

            from ..api.schemas import DpeBackendWebhookPayload

            # Forward to Barz-Backend
            backend_url = os.getenv("BARZ_BACKEND_URL", "http://localhost:8000")
            backend_secret = os.getenv("DPE_SERVICE_SECRET")

            if gateway_name == "stone":
                # The body only says *which* order/charge changed. Its state
                # comes from Pagar.me itself: the v5 docs define no signature.
                provider = await _pagarme_provider_state(webhook_payload.event_type, data)
                if provider is None:
                    logger.warning(
                        "[%s] Pagar.me webhook %s could not be re-read; asking for a retry",
                        request_id,
                        webhook_payload.event_type,
                    )
                    return (
                        ErrorResponse(
                            error_code="GATEWAY_UNAVAILABLE",
                            message="Payment provider state unavailable; retry later",
                            request_id=request_id,
                        ),
                        503,
                    )
                if provider.get("status") != normalized_status:
                    return {"status": "ignored", "reason": "provider_state_mismatch"}, 200
                amount_cents = provider.get("amount") or 0
                order_id = str(provider.get("order_code") or "")
                payment_id = provider.get("order_id") or provider.get("charge_id") or payment_id
                metadata = provider.get("metadata") or {}
                references = {
                    str(value)
                    for value in (
                        provider.get("order_id"),
                        provider.get("charge_id"),
                        provider.get("transaction_id"),
                        *(provider.get("charge_ids") or []),
                    )
                    if value
                }
                stored = payment_store.find_gateway_payment(gateway_name, references)
                if stored:
                    payment_id = stored["payment_id"]
                    order_id = stored["order_id"]
                    if amount_cents and amount_cents != stored.get(
                        "effective_amount_cents", stored["amount_cents"]
                    ):
                        return (
                            ErrorResponse(
                                error_code="VALIDATION_ERROR",
                                message="Webhook amount does not match payment",
                                request_id=request_id,
                            ),
                            422,
                        )
                    if stored["status"] == "succeeded" and normalized_status == "failed":
                        return {"status": "ignored", "reason": "stale_payment_failure"}, 200
                else:
                    payment_id = metadata.get("dpe_payment_id") or payment_id
                    order_id = metadata.get("order_id") or order_id

            out_payload = DpeBackendWebhookPayload(
                event=webhook_payload.event_type,
                payment_id=payment_id or "",
                order_id=order_id,
                status=normalized_status,
                amount_cents=amount_cents,
                currency="BRL",
                gateway=gateway_name,
                created_at=webhook_payload.timestamp,
            )

            async with httpx.AsyncClient() as client:
                resp = await client.post(
                    f"{backend_url}/payments/webhook",
                    json=out_payload.model_dump(mode="json"),
                    headers={
                        "X-Service-Auth": backend_secret or "",
                        "X-Request-ID": request_id,
                    },
                    timeout=10.0,
                )
                resp.raise_for_status()
            payment_store.update_payment(payment_id, {"status": normalized_status})

            logger.info(
                f"[{request_id}] Successfully forwarded {gateway_name} webhook to Barz-Backend"
            )
            return {"status": "processed"}, 200

        except WebhookVerificationError as e:
            logger.warning(f"[{request_id}] Webhook signature verification failed: {e.code}")
            return (
                ErrorResponse(
                    error_code="UNAUTHORIZED",
                    message="Invalid webhook signature",
                    request_id=request_id,
                ),
                401,
            )

        except Exception as e:
            logger.exception(f"[{request_id}] Webhook processing failed: {e}")
            return (
                ErrorResponse(
                    error_code="INTERNAL_ERROR",
                    message=str(e),
                    request_id=request_id,
                ),
                500,
            )


_MP_FINAL_STATUSES = {"succeeded", "failed", "refunded", "disputed"}
_MP_PAYMENT_LOCKS: dict = {}


def _mp_payment_lock(payment_ref: str) -> "asyncio.Lock":
    return _MP_PAYMENT_LOCKS.setdefault(payment_ref, asyncio.Lock())


def _backend_target() -> tuple[str, str]:
    return (
        os.getenv("BARZ_BACKEND_URL", "http://localhost:8000"),
        os.getenv("DPE_SERVICE_SECRET") or "",
    )


class MercadoPagoRoutes:
    """Split 1:1 onboarding (OAuth) and webhooks for venue-owned Mercado Pago accounts.

    The DPE never stores seller tokens: OAuth results come back sealed for the
    backend to keep, and webhooks fetch the sealed credential from the backend
    to re-read the payment from Mercado Pago before anything is forwarded.
    """

    @staticmethod
    def _gateway() -> Any:
        return gateway_registry.get("mercadopago")

    @staticmethod
    async def plan_checkout(
        request: MercadoPagoPlanRequest,
    ) -> tuple[Dict[str, Any] | ErrorResponse, int]:
        request_id = MercadoPagoRoutes._request_id()
        gateway = MercadoPagoRoutes._gateway()
        if not gateway:
            return MercadoPagoRoutes._unavailable(request_id)
        key = f"mp-plan:{request.reference}"
        fingerprint = hashlib.sha256(request.model_dump_json().encode()).hexdigest()
        async with _mp_payment_lock(key):
            if payment_store.idempotency_conflicts(key, fingerprint):
                return (
                    ErrorResponse(
                        error_code="IDEMPOTENCY_CONFLICT",
                        message="Plan checkout reference already used",
                        request_id=request_id,
                    ),
                    409,
                )
            cached = payment_store.check_idempotency(key)
            if cached:
                return cached, 200
            try:
                url = await gateway.plan_checkout(**request.model_dump())
            except (ValueError, httpx.HTTPError):
                return MercadoPagoRoutes._unavailable(request_id)
            result = {"checkout_url": url}
            payment_store.store_idempotency(key, result, request_fingerprint=fingerprint)
            return result, 200

    @staticmethod
    async def cancel_payment(request: MercadoPagoCancelRequest) -> tuple[Dict[str, Any] | ErrorResponse, int]:
        ctx = RequestContext.get_current()
        request_id = ctx.request_id if ctx else str(uuid.uuid4())
        gateway = MercadoPagoRoutes._gateway()
        if not gateway:
            return MercadoPagoRoutes._unavailable(request_id)
        result = await gateway.cancel_charge(
            request.gateway_id, seller_credential=request.seller_credential)
        if result.get("status") == "error":
            return ErrorResponse(
                error_code=result.get("error_code", "GATEWAY_ERROR"),
                message="The payment could not be cancelled",
                request_id=request_id,
            ), 502
        stored = payment_store.find_gateway_payment("mercadopago", {request.gateway_id})
        if stored and result.get("charge_status") == "cancelled":
            payment_store.update_payment(stored["payment_id"], {"status": "failed"})
        return {"charge_status": result.get("charge_status")}, 200

    @staticmethod
    def _unavailable(request_id: str) -> tuple[ErrorResponse, int]:
        return (
            ErrorResponse(
                error_code="GATEWAY_UNAVAILABLE",
                message="Mercado Pago is unavailable",
                request_id=request_id,
            ),
            503,
        )

    @staticmethod
    def _request_id() -> str:
        ctx = RequestContext.get_current()
        return ctx.request_id if ctx else str(uuid.uuid4())

    @staticmethod
    def _credential_response(
        result: Dict[str, Any], request_id: str
    ) -> tuple[MercadoPagoCredentialResponse | ErrorResponse, int]:
        if result.get("status") == "error":
            code = result.get("error_code", "GATEWAY_ERROR")
            return (
                ErrorResponse(
                    error_code=code,
                    message=result.get("message", "Mercado Pago authorization failed"),
                    request_id=request_id,
                ),
                error_code_to_http_status(code),
            )
        return MercadoPagoCredentialResponse.model_validate({
            key: result.get(key)
            for key in MercadoPagoCredentialResponse.model_fields
            if result.get(key) is not None
        }), 200

    @staticmethod
    async def authorization_url(
        request: MercadoPagoAuthorizeRequest,
    ) -> tuple[MercadoPagoAuthorizeResponse | ErrorResponse, int]:
        gateway = MercadoPagoRoutes._gateway()
        if not gateway:
            return MercadoPagoRoutes._unavailable(MercadoPagoRoutes._request_id())
        url = gateway.authorization_url(request.state, code_challenge=request.code_challenge)
        return MercadoPagoAuthorizeResponse(authorization_url=url), 200

    @staticmethod
    async def exchange(
        request: MercadoPagoExchangeRequest,
    ) -> tuple[MercadoPagoCredentialResponse | ErrorResponse, int]:
        request_id = MercadoPagoRoutes._request_id()
        gateway = MercadoPagoRoutes._gateway()
        if not gateway:
            return MercadoPagoRoutes._unavailable(request_id)
        result = await gateway.exchange_code(request.code, code_verifier=request.code_verifier)
        return MercadoPagoRoutes._credential_response(result, request_id)

    @staticmethod
    async def refresh(
        request: MercadoPagoRefreshRequest,
    ) -> tuple[MercadoPagoCredentialResponse | ErrorResponse, int]:
        request_id = MercadoPagoRoutes._request_id()
        gateway = MercadoPagoRoutes._gateway()
        if not gateway:
            return MercadoPagoRoutes._unavailable(request_id)
        result = await gateway.refresh_credential(request.seller_credential)
        return MercadoPagoRoutes._credential_response(result, request_id)

    @staticmethod
    def _plain_error(result: Dict[str, Any], request_id: str) -> tuple[ErrorResponse, int]:
        code = result.get("error_code", "GATEWAY_ERROR")
        return (
            ErrorResponse(
                error_code=code,
                message=result.get("message", "Mercado Pago request failed"),
                request_id=request_id,
            ),
            error_code_to_http_status(code),
        )

    @staticmethod
    async def save_card(
        request: MercadoPagoSaveCardRequest,
    ) -> tuple[MercadoPagoSavedCardResponse | ErrorResponse, int]:
        request_id = MercadoPagoRoutes._request_id()
        gateway = MercadoPagoRoutes._gateway()
        if not gateway:
            return MercadoPagoRoutes._unavailable(request_id)
        result = await gateway.save_card(
            request.card_token,
            customer=request.customer,
            idempotency_key=request.idempotency_key,
            seller_credential=request.seller_credential,
            customer_id=request.customer_id,
        )
        if result.get("status") == "error":
            return MercadoPagoRoutes._plain_error(result, request_id)
        return MercadoPagoSavedCardResponse.model_validate(
            {k: v for k, v in result.items() if k in MercadoPagoSavedCardResponse.model_fields and v is not None}
        ), 200

    @staticmethod
    async def list_cards(
        request: MercadoPagoListCardsRequest,
    ) -> tuple[MercadoPagoListCardsResponse | ErrorResponse, int]:
        request_id = MercadoPagoRoutes._request_id()
        gateway = MercadoPagoRoutes._gateway()
        if not gateway:
            return MercadoPagoRoutes._unavailable(request_id)
        result = await gateway.list_cards(
            customer_id=request.customer_id,
            customer={"email": request.email} if request.email else None,
            seller_credential=request.seller_credential,
        )
        if result.get("status") == "error":
            return MercadoPagoRoutes._plain_error(result, request_id)
        return MercadoPagoListCardsResponse.model_validate(result), 200

    @staticmethod
    async def delete_card(
        request: MercadoPagoDeleteCardRequest,
    ) -> tuple[Dict[str, Any] | ErrorResponse, int]:
        request_id = MercadoPagoRoutes._request_id()
        gateway = MercadoPagoRoutes._gateway()
        if not gateway:
            return MercadoPagoRoutes._unavailable(request_id)
        result = await gateway.delete_card(
            request.customer_id, request.card_id, seller_credential=request.seller_credential
        )
        if result.get("status") == "error":
            return MercadoPagoRoutes._plain_error(result, request_id)
        return {"deleted": True}, 200

    @staticmethod
    async def process_webhook(
        payload_bytes: bytes, headers: Dict[str, Any], query: Dict[str, Any], request_id: str
    ) -> tuple[Dict[str, Any] | ErrorResponse, int]:
        import json

        from .schemas import DpeBackendWebhookPayload

        gateway = MercadoPagoRoutes._gateway()
        if not gateway:
            return MercadoPagoRoutes._unavailable(request_id)
        try:
            body = json.loads(payload_bytes or b"{}")
        except ValueError:
            body = {}
        if not isinstance(body, dict):
            body = {}
        data: Dict[str, Any] = body["data"] if isinstance(body.get("data"), dict) else {}
        topic = query.get("type") or query.get("topic") or body.get("type")
        data_id = str(query.get("data.id") or data.get("id") or "")

        headers = {str(k).lower(): v for k, v in headers.items()}
        if not gateway.verify_webhook(
            headers.get("x-signature"), headers.get("x-request-id"), data_id
        ):
            logger.warning(
                "[%s] Mercado Pago webhook signature rejected: %s request_id_header=%s",
                request_id,
                "does not match" if headers.get("x-signature") else "header missing",
                "yes" if headers.get("x-request-id") else "no",
            )
            return (
                ErrorResponse(
                    error_code="UNAUTHORIZED",
                    message="Invalid webhook signature",
                    request_id=request_id,
                ),
                401,
            )
        if topic != "payment" or not data_id:
            return {"status": "ignored", "reason": f"unhandled_topic: {topic}"}, 200
        seller_user_id = str(body.get("user_id") or "")
        if not seller_user_id.isdigit() or not data_id.isdigit():
            return {"status": "ignored", "reason": "missing_seller"}, 200

        backend_url, backend_secret = _backend_target()
        auth_headers = {"X-Service-Auth": backend_secret, "X-Request-ID": request_id}
        if seller_user_id == gateway.platform_collector:
            if not backend_secret or backend_secret == "dev-secret":
                return MercadoPagoRoutes._unavailable(request_id)
            if api_key := os.getenv("BARZ_BACKEND_API_KEY"):
                auth_headers["X-API-Key"] = api_key
            async with _mp_payment_lock(data_id):
                try:
                    event = await gateway.platform_event(data_id)
                    if not event:
                        return {"status": "ignored", "reason": "unrelated_payment"}, 200
                    async with httpx.AsyncClient(timeout=10.0) as client:
                        forwarded = await client.post(
                            f"{backend_url}/payments/internal/mercadopago/plans",
                            json=event,
                            headers=auth_headers,
                        )
                        forwarded.raise_for_status()
                except (httpx.HTTPError, ValueError, KeyError):
                    return MercadoPagoRoutes._unavailable(request_id)
                return {"status": "processed"}, 200
        try:
            async with httpx.AsyncClient(timeout=10.0) as client:
                lookup = await client.get(
                    f"{backend_url}/payments/internal/mercadopago/sellers/{seller_user_id}/credential",
                    headers=auth_headers,
                )
        except httpx.HTTPError:
            lookup = None
        if lookup is not None and lookup.status_code == 404:
            return {"status": "ignored", "reason": "unknown_seller"}, 200
        if lookup is None or lookup.status_code != 200:
            return (
                ErrorResponse(
                    error_code="GATEWAY_UNAVAILABLE",
                    message="Venue credential unavailable; retry later",
                    request_id=request_id,
                ),
                503,
            )
        credential = lookup.json().get("seller_credential")

        # One notification per payment at a time: provider read, forward and local
        # write are one unit, so an older observation cannot overwrite a newer one.
        async with _mp_payment_lock(data_id):
                # The body only says which payment changed; its state comes from Mercado Pago.
                provider = await gateway.get_charge(data_id, seller_credential=credential)
                if provider.get("status") == "error":
                    if provider.get("error_code") == "NOT_FOUND":
                        return {"status": "ignored", "reason": "payment_not_found"}, 200
                    return (
                        ErrorResponse(
                            error_code="GATEWAY_UNAVAILABLE",
                            message="Payment provider state unavailable; retry later",
                            request_id=request_id,
                        ),
                        503,
                    )
                if str(provider.get("order_code") or "").startswith("dobar-plan:"):
                    return {"status": "ignored", "reason": "unrelated_payment"}, 200
                status = provider.get("status")
                if status not in _MP_FINAL_STATUSES:
                    return {"status": "ignored", "reason": f"not_final: {status}"}, 200

                metadata = provider.get("metadata") or {}
                amount_cents = provider.get("amount") or 0
                payment_id = str(metadata.get("dpe_payment_id") or "")
                order_id = str(metadata.get("order_id") or provider.get("order_code") or "")
                stored = payment_store.find_gateway_payment("mercadopago", {data_id})
                if stored:
                    payment_id, order_id = stored["payment_id"], stored["order_id"]
                    if amount_cents and amount_cents != stored.get(
                        "effective_amount_cents", stored["amount_cents"]
                    ):
                        return (
                            ErrorResponse(
                                error_code="VALIDATION_ERROR",
                                message="Webhook amount does not match payment",
                                request_id=request_id,
                            ),
                            422,
                        )
                    if stored["status"] == "succeeded" and status == "failed":
                        return {"status": "ignored", "reason": "stale_payment_failure"}, 200
                if not payment_id:
                    return {"status": "ignored", "reason": "unknown_payment"}, 200

                event_fields = {}
                if status == "disputed":
                    # The backend records disputes only for ``dispute.*`` events
                    # and needs the venue in metadata.
                    bar_id = (stored or {}).get("bar_id") or metadata.get("bar_id")
                    event_fields = {
                        "event": "dispute.opened",
                        "dispute_id": data_id,
                        "metadata": {"bar_id": str(bar_id or ""), "order_id": order_id,
                                     "reason": "mercadopago_dispute"},
                    }
                out = DpeBackendWebhookPayload(
                    **{"event": f"payment.{status}", **event_fields},
                    payment_id=payment_id,
                    order_id=order_id,
                    status=status,
                    amount_cents=amount_cents,
                    currency="BRL",
                    gateway="mercadopago",
                    created_at=datetime.now(timezone.utc),
                )
                try:
                    async with httpx.AsyncClient(timeout=10.0) as client:
                        forwarded = await client.post(
                            f"{backend_url}/payments/webhook",
                            json=out.model_dump(mode="json"),
                            headers=auth_headers,
                        )
                        forwarded.raise_for_status()
                except httpx.HTTPError:
                    logger.warning("[%s] Backend did not accept Mercado Pago event", request_id)
                    return (
                        ErrorResponse(
                            error_code="GATEWAY_UNAVAILABLE",
                            message="Backend unavailable; retry later",
                            request_id=request_id,
                        ),
                        503,
                    )
                if stored:
                    payment_store.update_payment(payment_id, {"status": status})
                logger.info("[%s] Forwarded Mercado Pago payment %s (%s)", request_id, data_id, status)
                return {"status": "processed"}, 200
