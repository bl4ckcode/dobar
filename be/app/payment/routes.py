from fastapi import APIRouter, Depends, Query, Header, Request, HTTPException
from typing import Optional
from datetime import datetime, timedelta
import json
import os
import uuid
import sqlite3
import sqlalchemy.exc
from asyncpg.exceptions import UniqueViolationError
import hashlib
import httpx
import logging

from .order_payments import (
    REFUND_OPERATION,
    begin_order_refund,
    charge_order,
    complete_order_refund,
    confirm_paid_order,
    announce_paid_order,
    customer_for_payment,
    fail_order_refund,
    is_superseded,
    operation_key,
    owned_order,
    publish_payment,
    raise_payment_error,
    refundable_order,
    settle_order_rewards,
    update_attempt_status,
)

from app.errors import APIError, ErrorCode, map_gateway_error
from app.auth.dependencies import get_current_user
from app.auth.auth_models import User
from app.database import database
from app.advertising.services.business_plans import guard_legacy
from app.bars_and_restaurants.models.relational_models import Bar as BarModel, Order as OrderModel, Payout as PayoutModel, Dispute as DisputeModel
from app.bars_and_restaurants.models.cart_models import OrderStatusHistory as OrderStatusHistoryModel
from app.order_queue import OrderQueue
from .schemas import (
    PaymentRequest, RefundRequest,
    DPEChargeRequest, DPEChargeResponse,
    DPERefundRequest, DPERefundResponse,
    DPEPaymentStatusResponse,
    PixGenerateRequest, PixGenerateResponse,
    CardCreate, CardResponse, MercadoPagoCardCreate, CARD_CONSENT_VERSION,
    DpeWebhookPayload,
    TrialSetupRequest, TrialSetupResponse,
    CaptureRequest, CaptureResponse,
    ProrationInfo,
)
from .models import IdempotencyKey, PaymentCard
from . import get_payment_gateway, PaymentGateway, get_dpe_client, DPEClient
from .dpe_client import DPE_SERVICE_SECRET
from . import card_saves, venue_accounts

payment_router = APIRouter(prefix="/payments", tags=["Payments"])

logger = logging.getLogger(__name__)

IDEMPOTENCY_TTL_HOURS = 24


async def check_idempotency(key: str, user_id: int, request_path: str):
    if not key:
        return None
    
    query = IdempotencyKey.__table__.select().where(
        IdempotencyKey.key == key,
        IdempotencyKey.user_id == user_id
    )
    existing = await database.fetch_one(query)
    
    if existing:
        if existing["expires_at"] > datetime.utcnow():
            return existing["response_body"]
    return None


async def save_idempotency(key: str, user_id: int, request_path: str, response_status: int, response_body: dict):
    if not key:
        return
    
    expires_at = datetime.utcnow() + timedelta(hours=IDEMPOTENCY_TTL_HOURS)
    
    query = IdempotencyKey.__table__.insert().values(
        key=key,
        user_id=user_id,
        request_path=request_path,
        response_status=response_status,
        response_body=response_body,
        expires_at=expires_at
    )
    
    try:
        await database.execute(query)
    except Exception:
        pass


@payment_router.post("/charge")
async def create_charge(
    payment_request: PaymentRequest,
    current_user: User = Depends(get_current_user),
    gateway = Depends(get_payment_gateway),
    x_idempotency_key: Optional[str] = Header(None, alias="X-Idempotency-Key")
):
    if x_idempotency_key:
        cached = await check_idempotency(x_idempotency_key, current_user.id, "/payments/charge")
        if cached:
            return cached
    
    response = gateway.create_charge(
        amount=payment_request.amount,
        currency=payment_request.currency,
        customer=payment_request.customer.model_dump(),
        payment_method=payment_request.payment_method.model_dump()
    )

    if response.get("status") == "error":
        gateway_code = response.get("code", "unknown")
        transaction_id = response.get("transaction_id")
        raise APIError.payment_declined(
            message=response.get("message", "Payment was declined"),
            gateway_code=gateway_code,
            transaction_id=transaction_id
        )
    
    if x_idempotency_key:
        await save_idempotency(x_idempotency_key, current_user.id, "/payments/charge", 200, response)

    return response


@payment_router.post("/refund")
async def refund_charge(
    refund_request: RefundRequest,
    current_user: User = Depends(get_current_user),
    gateway: PaymentGateway = Depends(get_payment_gateway)
):
    data = refund_request.model_dump()
    
    # Compatibility fallback if neither ID is provided
    if not data.get("charge_id") and not data.get("payment_intent_id"):
        raise APIError.validation_error(
            message="You must provide either charge_id or payment_intent_id to refund",
            details={"charge_id": ["Either charge_id or payment_intent_id is required"]}
        )

    response = gateway.refund_charge(**data)
    
    if response.get("status") == "failure":
        raise APIError.refund_failed(
            message=response.get("error", "Refund could not be processed"),
            transaction_id=response.get("transaction_id")
        )
    return response


@payment_router.post("/capture")
async def capture_charge(
    payment_intent_id: str,
    amount: float | None = None,
    current_user: User = Depends(get_current_user),
    gateway: PaymentGateway = Depends(get_payment_gateway),
):
    response = gateway.capture_charge(payment_intent_id=payment_intent_id, amount=amount)

    if response.get("status") == "error":
        raise APIError.payment_declined(
            message=response.get("message", "Failed to capture payment"),
            gateway_code=response.get("code"),
            transaction_id=payment_intent_id
        )

    return response
   
@payment_router.post("/checkout")
async def create_checkout(
    success_url: str = Query(..., description="URL to redirect after successful payment"),
    cancel_url: str = Query(..., description="URL to redirect after cancellation"),
    current_user: User = Depends(get_current_user),
    gateway: PaymentGateway = Depends(get_payment_gateway)
):
    if not hasattr(gateway, "create_checkout_session"):
        raise APIError.bad_request(
            message="This gateway does not support hosted checkout"
        )

    response = gateway.create_checkout_session(success_url, cancel_url)
    if response.get("status") == "error":
        raise APIError.payment_declined(
            message=response.get("message", "Failed to create checkout session"),
            gateway_code=response.get("code")
        )
    return response

@payment_router.post("/setup")
async def setup_payment_method(
    customer_id: str,
    current_user: User = Depends(get_current_user),
    gateway: PaymentGateway = Depends(get_payment_gateway)
):
    response = gateway.create_setup_intent(customer_id)
    if response.get("status") == "error":
        raise APIError.payment_declined(
            message=response.get("message", "Failed to setup payment method"),
            gateway_code=response.get("code")
        )
    return response


@payment_router.post("/v2/charge", response_model=DPEChargeResponse, tags=["Payments V2 (DPE)"])
async def create_charge_v2(
    request: DPEChargeRequest,
    current_user: User = Depends(get_current_user),
    x_idempotency_key: Optional[str] = Header(None, alias="X-Idempotency-Key"),
):
    result = await charge_order(
        database, get_dpe_client(), current_user.id, request.order_id,
        request.payment_method.model_dump(mode="json", exclude_none=True),
        key=x_idempotency_key, expected_bar_id=request.bar_id,
        expected_amount=request.amount, currency=request.currency, country=request.country,
    )

    return DPEChargeResponse(
        payment_id=result["payment_id"],
        status=result["status"],
        gateway=result["gateway"],
        gateway_id=result["gateway_id"],
        amount=result["amount"],
        currency=result["currency"],
        created_at=result["created_at"],
        pix_qr_code=result.get("pix_qr_code"),
        pix_copia_e_cola=result.get("pix_copia_e_cola"),
        pix_expires_at=result.get("pix_expires_at"),
        card_last_four=result.get("card_last_four"),
        card_brand=result.get("card_brand"),
        proration_credit_cents=result.get("proration_credit_cents"),
    )


@payment_router.post("/v2/refund", response_model=DPERefundResponse, tags=["Payments V2 (DPE)"])
async def create_refund_v2(
    request: DPERefundRequest,
    current_user: User = Depends(get_current_user),
    x_idempotency_key: Optional[str] = Header(None, alias="X-Idempotency-Key"),
):
    # Authorize before any money moves: only the consumer who paid, or the
    # venue the payment was made to (order:refund there), may refund it.
    order = await refundable_order(database, current_user.id, request.payment_id)

    # Scoped to the caller so clients cannot collide on (or replay) each
    # other's keys; the same client key from the same user is the same refund.
    idempotency_key = operation_key(
        current_user.id, REFUND_OPERATION, x_idempotency_key or str(uuid.uuid4())
    )

    # Record the refund as pending *before* any money moves. If this fails the
    # request fails and DPE is never called. From here on the dashboard already
    # subtracts it, so revenue cannot be overstated whatever happens next.
    _, first_attempt = await begin_order_refund(
        database, order, idempotency_key,
        amount=request.amount, reason=request.reason,
        requested_by_user_id=current_user.id,
    )

    dpe = get_dpe_client()
    try:
        # Mercado Pago refunds run in the venue's account and need its credential.
        # Independent of the purchases flag: a payment already taken at Mercado
        # Pago must stay refundable. DPE ignores the credential for other gateways.
        seller_credential = await venue_accounts.optional_seller_credential(
            database, dpe, order["bar_id"]
        )
        result = await dpe.refund(
            payment_id=request.payment_id,
            amount=request.amount,
            reason=request.reason,
            idempotency_key=idempotency_key,
            **({"seller_credential": seller_credential} if seller_credential else {}),
        )
    except httpx.TimeoutException:
        # Outcome unknown: the refund stays pending (still subtracted) until a
        # retry with the same key or reconciliation settles it.
        raise APIError(status_code=504, error_code=ErrorCode.NETWORK_TIMEOUT,
                       message="Refund outcome is unknown; retry with the same X-Idempotency-Key")
    except httpx.HTTPError:
        raise APIError(status_code=503, error_code=ErrorCode.SERVER_UNAVAILABLE,
                       message="Payment service unavailable; retry with the same X-Idempotency-Key")

    if result.get("status") == "error":
        http_status = result.get("http_status") or 500
        if seller_credential and result.get("error_code") in venue_accounts.SELLER_ERRORS:
            # Scoped to the credential used, so a stale refusal cannot disable a newer connection.
            try:
                await venue_accounts.mark_needs_reconnection(
                    database, order["bar_id"], result["error_code"], seller_credential)
            except Exception:
                logger.exception("Could not flag venue account after refund rejection")
        # Only a first attempt rejected with a 4xx is known not to have moved
        # money. A 5xx, or an error on a retry (the original attempt may have
        # gone through), leaves it pending for reconciliation.
        if first_attempt and 400 <= http_status < 500:
            try:
                await fail_order_refund(database, idempotency_key)
            except Exception:
                logger.exception("Rejected refund for payment %s stays pending", request.payment_id)
        if http_status == 404:
            raise APIError.not_found(f"Payment {request.payment_id} not found")
        raise APIError.refund_failed(
            message=result.get("message", "Refund failed"),
        )

    # The money has moved. If storing the confirmation fails, the refund stays
    # pending - still subtracted from revenue - and is settled by a retry with
    # the same key or by reconciliation. An error response here could make the
    # client refund again with a new key, so report the refund's success.
    try:
        await complete_order_refund(database, idempotency_key, result)
    except Exception:
        logger.exception(
            "Refund %s for payment %s succeeded; confirmation not stored, left pending",
            result.get("refund_id"), request.payment_id,
        )

    return DPERefundResponse(
        refund_id=result["refund_id"],
        payment_id=result["payment_id"],
        status=result["status"],
        amount=result["amount"],
        created_at=result["created_at"],
    )


@payment_router.get("/v2/{payment_id}", response_model=DPEPaymentStatusResponse, tags=["Payments V2 (DPE)"])
async def get_payment_status(
    payment_id: str,
    current_user: User = Depends(get_current_user),
):
    order = await database.fetch_one(OrderModel.__table__.select().where(
        OrderModel.payment_id == payment_id, OrderModel.user_id == current_user.id
    ))
    if not order:
        raise APIError.not_found("Payment")
    dpe = get_dpe_client()
    
    result = await dpe.get_payment(payment_id)
    
    if result.get("status") == "error":
        raise APIError.not_found(f"Payment {payment_id} not found")

    if order["payment_status"] == "paid":
        result["payment_status"] = "succeeded"
    
    if result["payment_status"] == "succeeded" and order["payment_status"] != "paid":
        await database.execute(OrderModel.__table__.update().where(
            OrderModel.id == order["id"], OrderModel.payment_id == payment_id,
            OrderModel.payment_status != "paid"
        ).values(payment_status="paid", updated_at=datetime.utcnow()))
        await publish_payment(order, "paid")

    if result["payment_status"] in ("failed", "declined") and order["payment_status"] != "paid":
        await database.execute(OrderModel.__table__.update().where(
            OrderModel.id == order["id"], OrderModel.payment_status != "paid"
        ).values(payment_status="failed", updated_at=datetime.utcnow()))
    await update_attempt_status(database, order["id"], payment_id, result["payment_status"])
    if result["payment_status"] == "succeeded":
        await settle_order_rewards(database, order)

    return DPEPaymentStatusResponse(
        payment_id=result["payment_id"],
        status=result["payment_status"],
        amount=result["amount"],
        currency=result["currency"],
        gateway=result["gateway"],
        refunded_amount=result.get("refunded_amount", 0.0),
        created_at=result["created_at"],
    )


@payment_router.post("/v2/{payment_id}/simulate-approval", tags=["Payments V2 (DPE)"])
async def simulate_payment_approval(
    payment_id: str,
    current_user: User = Depends(get_current_user),
):
    """Development only: mark the caller's own pending payment as paid.

    No money moves. Hidden unless PAYMENT_SIMULATION_ENABLED=true, which must
    never be set where real venues take orders.
    """
    if os.getenv("PAYMENT_SIMULATION_ENABLED", "").lower() != "true":
        raise APIError.not_found("Payment")
    order = await database.fetch_one(OrderModel.__table__.select().where(
        OrderModel.payment_id == payment_id, OrderModel.user_id == current_user.id
    ))
    if not order:
        raise APIError.not_found("Payment")
    logger.warning("Simulated payment approval for order %s", order["id"])
    return await _apply_order_payment(DpeWebhookPayload(
        event="payment.simulated", order_id=str(order["id"]),
        payment_id=payment_id, status="succeeded",
    ))


pix_router = APIRouter(prefix="/pix", tags=["PIX (Brazil)"])
subscription_router = APIRouter(prefix="/subscriptions", tags=["Subscriptions"])


@subscription_router.post("/trial/setup", response_model=TrialSetupResponse)
async def setup_trial(
    request: TrialSetupRequest,
    current_user: User = Depends(get_current_user),
    x_idempotency_key: Optional[str] = Header(None, alias="X-Idempotency-Key"),
):
    guard_legacy()
    dpe = get_dpe_client()
    idempotency_key = x_idempotency_key or str(uuid.uuid4())

    result = await dpe.trial_setup(
        bar_id=request.bar_id,
        owner_id=request.owner_id,
        plan=request.plan,
        payment_method_id=request.payment_method_id,
        customer_email=request.customer_email,
        customer_name=request.customer_name,
        trial_days=request.trial_days,
        idempotency_key=idempotency_key,
        metadata=request.metadata,
    )

    if result.get("status") == "error":
        http_status = result.get("http_status", 400)
        if http_status == 402:
            raise APIError.payment_declined(
                message=result.get("message", "Card validation failed"),
                gateway_code=result.get("error_code"),
            )
        raise APIError.bad_request(message=result.get("message", "Trial setup failed"))

    return TrialSetupResponse(
        setup_intent_id=result["setup_intent_id"],
        status=result["status"],
        client_secret=result["client_secret"],
        stripe_customer_id=result["stripe_customer_id"],
        trial_ends_at=result["trial_ends_at"],
        payment_method_id=result["payment_method_id"],
    )


@subscription_router.post("/capture", response_model=CaptureResponse)
async def capture_subscription_payment(
    request: CaptureRequest,
    current_user: User = Depends(get_current_user),
    x_idempotency_key: Optional[str] = Header(None, alias="X-Idempotency-Key"),
):
    guard_legacy()
    dpe = get_dpe_client()
    idempotency_key = x_idempotency_key or str(uuid.uuid4())

    result = await dpe.capture(
        payment_id=request.payment_id,
        amount_cents=request.amount_cents,
        idempotency_key=idempotency_key,
    )

    if result.get("status") == "error":
        raise APIError.payment_declined(
            message=result.get("message", "Capture failed"),
            gateway_code=result.get("error_code"),
        )

    return CaptureResponse(
        payment_id=result["payment_id"],
        status=result["status"],
        amount_cents=result["amount_cents"],
        gateway=result["gateway"],
        captured_at=result["captured_at"],
    )


@payment_router.post("/v2/charge/upgrade", response_model=DPEChargeResponse, tags=["Payments V2 (DPE)"])
async def prorated_upgrade_charge(
    request: DPEChargeRequest,
    current_user: User = Depends(get_current_user),
    x_idempotency_key: Optional[str] = Header(None, alias="X-Idempotency-Key"),
):
    guard_legacy()
    if not request.proration_info:
        raise APIError.validation_error(
            message="proration_info is required for upgrade charges",
            details={"proration_info": ["This field is required"]},
        )

    dpe = get_dpe_client()
    idempotency_key = x_idempotency_key or str(uuid.uuid4())

    payment_method = {
        "type": request.payment_method.type.value,
        "installments": request.payment_method.installments,
    }
    if request.payment_method.token:
        payment_method["token"] = request.payment_method.token
    if request.payment_method.provider:
        payment_method["provider"] = request.payment_method.provider.value

    proration = {
        "previous_plan": request.proration_info.previous_plan,
        "new_plan": request.proration_info.new_plan,
        "credit_amount_cents": request.proration_info.credit_amount_cents,
        "cycle_start": request.proration_info.cycle_start.isoformat(),
        "cycle_end": request.proration_info.cycle_end.isoformat(),
        "upgrade_date": request.proration_info.upgrade_date.isoformat(),
    }

    result = await dpe.charge(
        order_id=request.order_id,
        user_id=current_user.id,
        bar_id=request.bar_id,
        amount=request.amount,
        currency=request.currency,
        country=request.country,
        payment_method=payment_method,
        idempotency_key=idempotency_key,
        metadata=request.metadata,
        description=request.description,
        proration_info=proration,
    )

    if result.get("status") == "error":
        error_code = result.get("error_code", "PAYMENT_DECLINED")
        http_status = result.get("http_status", 402)
        if http_status == 402:
            raise APIError.payment_declined(
                message=result.get("message", "Upgrade payment declined"),
                gateway_code=error_code,
            )
        raise APIError.payment_declined(
            message=result.get("message", "Upgrade failed"),
            gateway_code=error_code,
        )

    return DPEChargeResponse(
        payment_id=result["payment_id"],
        status=result["status"],
        gateway=result["gateway"],
        gateway_id=result["gateway_id"],
        amount=result["amount"],
        currency=result["currency"],
        created_at=result["created_at"],
        card_last_four=result.get("card_last_four"),
        card_brand=result.get("card_brand"),
        proration_credit_cents=result.get("proration_credit_cents"),
    )



@pix_router.post("/generate", response_model=PixGenerateResponse)
async def generate_pix_code(
    request: PixGenerateRequest,
    current_user: User = Depends(get_current_user),
):
    dpe = get_dpe_client()
    
    description = request.description or f"Pedido #{request.order_id}"
    
    result = await dpe.generate_pix(
        order_id=request.order_id,
        amount=request.amount,
        description=description,
        payer_name=request.payer_name,
        payer_document=request.payer_document,
        expires_in=request.expires_in,
    )
    
    if result.get("status") == "error":
        raise APIError.service_unavailable(
            message=result.get("message", "PIX generation failed")
        )
    
    return PixGenerateResponse(
        pix_id=result["pix_id"],
        brcode=result["brcode"],
        qr_code_base64=result["qr_code_base64"],
        expires_at=result["expires_at"],
        status=result.get("pix_status", "pending"),
    )


cards_router = APIRouter(prefix="/me/cards", tags=["Payment Cards"])

@payment_router.post("/webhook", status_code=200)
async def dpe_webhook(
    payload: DpeWebhookPayload,
    request: Request
):
    """Handle async payment confirmations from DPE."""
    auth_header = request.headers.get("X-Service-Auth")
    if not auth_header or auth_header != DPE_SERVICE_SECRET:
        raise HTTPException(status_code=401, detail="Unauthorized webhook")
    
    metadata = payload.metadata or {}
    
    # 1. Handle Subscription Payments
    if metadata.get("type") == "subscription":
        guard_legacy()
        if payload.status == "succeeded":
            from app.advertising.services.subscription_service import SubscriptionService
            try:
                await SubscriptionService.activate_subscription(
                    bar_id=int(metadata["bar_id"]),
                    tier=metadata["tier"],
                    billing_cycle=metadata["billing_cycle"],
                    invoice_id=int(metadata["invoice_id"]),
                    payment_id=payload.payment_id
                )
                return {"status": "processed", "type": "subscription_activated"}
            except Exception as e:
                raise HTTPException(status_code=500, detail=f"Subscription activation failed: {str(e)}")
        return {"status": "processed", "type": "subscription_failed"}
    
    # 2. Handle Payout Events
    if payload.event.startswith("payout."):
        payout_id_ext = payload.payout_id or payload.payment_id
        if not payout_id_ext:
            return {"status": "ignored", "reason": "missing_payout_id"}
            
        bar_id = int(metadata.get("bar_id", 0))
        if not bar_id:
            return {"status": "ignored", "reason": "missing_bar_id_in_metadata"}
            
        # Update or Create Payout record
        query = PayoutModel.__table__.select().where(PayoutModel.gateway_payout_id == payout_id_ext)
        existing_payout = await database.fetch_one(query)
        
        if existing_payout:
            update_query = (
                PayoutModel.__table__
                .update()
                .where(PayoutModel.id == existing_payout["id"])
                .values(
                    status=payload.status,
                    updated_at=datetime.utcnow()
                )
            )
            await database.execute(update_query)
        else:
            insert_query = (
                PayoutModel.__table__
                .insert()
                .values(
                    bar_id=bar_id,
                    amount=(payload.amount_cents or 0) / 100.0,
                    currency=payload.currency or "BRL",
                    status=payload.status,
                    gateway_payout_id=payout_id_ext,
                    gateway_name=payload.gateway,
                    created_at=datetime.utcnow(),
                    updated_at=datetime.utcnow()
                )
            )
            await database.execute(insert_query)
        return {"status": "processed", "type": "payout_updated"}

    # 3. Handle Dispute Events
    if payload.event.startswith("dispute."):
        dispute_id_ext = payload.dispute_id or payload.payment_id
        if not dispute_id_ext:
            return {"status": "ignored", "reason": "missing_dispute_id"}
            
        bar_id = int(metadata.get("bar_id", 0))
        order_id = int(metadata.get("order_id", 0)) or None
        
        query = DisputeModel.__table__.select().where(DisputeModel.gateway_dispute_id == dispute_id_ext)
        existing_dispute = await database.fetch_one(query)
        
        if existing_dispute:
            update_query = (
                DisputeModel.__table__
                .update()
                .where(DisputeModel.id == existing_dispute["id"])
                .values(
                    status=payload.status,
                    updated_at=datetime.utcnow()
                )
            )
            await database.execute(update_query)
        else:
            insert_query = (
                DisputeModel.__table__
                .insert()
                .values(
                    bar_id=bar_id,
                    order_id=order_id,
                    amount=(payload.amount_cents or 0) / 100.0,
                    currency=payload.currency or "BRL",
                    gateway_dispute_id=dispute_id_ext,
                    gateway_transaction_id=payload.payment_id, # Original payment
                    gateway_name=payload.gateway,
                    status=payload.status,
                    reason=metadata.get("reason"),
                    created_at=datetime.utcnow(),
                    updated_at=datetime.utcnow()
                )
            )
            await database.execute(insert_query)
        return {"status": "processed", "type": "dispute_updated"}

    # 4. Handle Order Payments (Default)
    return await _apply_order_payment(payload)


async def _apply_order_payment(payload: DpeWebhookPayload):
    """Apply a provider result to its order (webhook and dev simulation)."""
    if not payload.order_id:
        return {"status": "ignored", "reason": "missing_order_id"}
        
    order_id_str = payload.order_id
    if order_id_str.startswith("ord_"):
        order_id_str = order_id_str[4:]
    elif order_id_str.startswith("inv_"):
        # This should have been caught by metadata type 'subscription'
        # but if not, logic for plain invoices could go here
        return {"status": "ignored", "reason": "invoice_without_subscription_metadata"}

    try:
        order_id = int(order_id_str)
    except ValueError:
        return {"status": "ignored", "reason": "invalid_order_id_format"}
    
    # Start transaction
    transaction = await database.transaction()
    transaction_committed = False
    
    try:
        # Fetch order
        get_query = OrderModel.__table__.select().where(OrderModel.id == order_id).with_for_update()
        db_order = await database.fetch_one(get_query)
        
        if not db_order:
            await transaction.rollback()
            return {"status": "ignored", "reason": "order_not_found"}
        
        # The cancellation notice of a replaced Pix must not fail the order.
        if payload.status in ("failed", "declined") \
                and await is_superseded(database, order_id, payload.payment_id):
            await transaction.rollback()
            return {"status": "ignored", "reason": "superseded_payment"}

        if not payload.payment_id or (db_order["payment_id"] and db_order["payment_id"] != payload.payment_id):
            await transaction.rollback()
            raise HTTPException(status_code=409, detail="Payment does not match order")
        if payload.amount_cents is not None:
            from .dpe_client import float_to_cents
            if payload.amount_cents != float_to_cents(db_order["total_price"]):
                await transaction.rollback()
                raise HTTPException(status_code=409, detail="Payment amount does not match order")
        if payload.currency and payload.currency != "BRL":
            await transaction.rollback()
            raise HTTPException(status_code=409, detail="Payment currency does not match order")
        if db_order["payment_status"] == "paid":
            await transaction.rollback()
            transaction_committed = True
            # Before rewards: a retry must still deliver a notice a failure skipped.
            await announce_paid_order(order_id)
            await settle_order_rewards(database, db_order)
            # A synchronous card charge marks the order paid before this webhook
            # arrives; the webhook still owes the pending -> confirmed move.
            if payload.status == "succeeded" and await confirm_paid_order(
                database, order_id, f"payment webhook ({payload.event})"
            ):
                return {"status": "processed", "payment_status": "paid"}
            return {"status": "ignored", "reason": "already_processed"}
            
        if payload.status not in ("succeeded", "failed", "declined", "pending", "processing", "authorized"):
            await transaction.rollback()
            return {"status": "ignored", "reason": "unsupported_payment_status"}
        new_payment_status = "paid" if payload.status == "succeeded" else (
            "failed" if payload.status in ("failed", "declined") else "pending")
        if db_order["payment_status"] == "failed" and new_payment_status == "pending":
            await transaction.rollback()
            return {"status": "ignored", "reason": "stale_payment_status"}
        new_order_status = "confirmed" if new_payment_status == "paid" and db_order["status"] == "pending" else db_order["status"]
        
        # Update order
        update_query = (
            OrderModel.__table__
            .update()
            .where(OrderModel.id == order_id)
            .values(
                payment_status=new_payment_status,
                payment_id=payload.payment_id,
                status=new_order_status,
                updated_at=datetime.utcnow()
            )
        )
        await database.execute(update_query)
        
        if new_order_status != db_order["status"]:
            history_data = {
                "order_id": order_id,
                "status": new_order_status,
                "updated_by_user_id": db_order["user_id"],
                "notes": f"System updated status via payment webhook ({payload.event})",
                # Explicit: `databases` does not apply SQLAlchemy Python-side defaults.
                "timestamp": datetime.utcnow(),
            }
            await database.execute(
                OrderStatusHistoryModel.__table__.insert().values(**history_data)
            )
            
        await update_attempt_status(database, order_id, payload.payment_id, payload.status)
        await transaction.commit()
        transaction_committed = True

        if new_payment_status == "paid":
            # Announced before rewards so a reward failure cannot lose the notice.
            await announce_paid_order(order_id)
            await settle_order_rewards(database, db_order)
        elif new_payment_status == "failed":
            try:
                from app.bars_and_restaurants.services.pro_coupon_service import release_reserved_coupons
                await release_reserved_coupons(order_id)
            except Exception as rel_err:
                print(f"Webhook: failed pro coupon release for order {order_id}: {rel_err}")

        # If status changed, publish to WebSocket
        if new_order_status != db_order["status"]:
            await OrderQueue.publish_status_change(
                order_id=order_id,
                bar_id=db_order["bar_id"],
                old_status=db_order["status"],
                new_status=new_order_status
            )

        await publish_payment(db_order, new_payment_status)
        return {"status": "processed", "payment_status": new_payment_status}

    except HTTPException:
        raise
    except Exception:
        if not transaction_committed:
            await transaction.rollback()
        raise HTTPException(status_code=500, detail="Payment confirmation could not be processed") from None



@cards_router.post("", response_model=CardResponse, status_code=201)
async def add_card(
    card_in: CardCreate,
    current_user: User = Depends(get_current_user)
):
    customer = await customer_for_payment(database, current_user.id)
    key = hashlib.sha256(f"card:{current_user.id}:{card_in.card_token}".encode()).hexdigest()
    try:
        extra = {"billing_address": card_in.billing_address.to_provider()} if card_in.billing_address else {}
        result = await get_dpe_client().save_card(
            current_user.id, card_in.card_token, customer, key, **extra
        )
    except httpx.HTTPError:
        raise_payment_error({"status": "error", "http_status": 503, "message": "Payment service unavailable"})
    raise_payment_error(result)
    reference = result.get("card_id", "")
    if not reference.startswith("card_"):
        raise APIError.server_error("Payment provider did not return a saved card")
    try:
        async with database.transaction():
            await database.fetch_one(User.__table__.select().where(User.id == current_user.id).with_for_update())
            existing = await database.fetch_one(PaymentCard.__table__.select().where(
                PaymentCard.card_token == reference
            ))
            if existing:
                if existing["user_id"] != current_user.id:
                    raise APIError.conflict("Card already added")
                return {**existing, "is_default": bool(existing["is_default"]), "is_usable": True}
            if card_in.is_default:
                await database.execute(PaymentCard.__table__.update().where(
                    PaymentCard.user_id == current_user.id
                ).values(is_default=0))
            card_id = await database.execute(PaymentCard.__table__.insert().values(
                user_id=current_user.id, card_token=reference,
                last_four=result["last_four"], brand=result["brand"],
                exp_month=result["exp_month"], exp_year=result["exp_year"],
                is_default=int(card_in.is_default), provider="pagarme",
                created_at=datetime.utcnow(), updated_at=datetime.utcnow()
            ))
    except (sqlite3.IntegrityError, sqlalchemy.exc.IntegrityError, UniqueViolationError):
        raise APIError.conflict("Card already added") from None
    new_card = await database.fetch_one(PaymentCard.__table__.select().where(PaymentCard.id == card_id))
    return {**new_card, "is_default": bool(new_card["is_default"]), "is_usable": True}


def _card_payload(card, bar_name=None, seller_id=None):
    """``seller_id``: the Mercado Pago seller the card's venue is connected to now."""
    provider = card["provider"] or "pagarme"
    if provider == venue_accounts.PROVIDER:
        usable = seller_id is not None and card["provider_seller_id"] == seller_id
    else:
        usable = (card["card_token"] or "").startswith("card_")
    return {**card, "is_default": bool(card["is_default"]), "is_usable": bool(usable),
            "provider": provider, "bar_name": bar_name}


@cards_router.post("/mercadopago", response_model=CardResponse, status_code=201)
async def add_mercadopago_card(
    card_in: MercadoPagoCardCreate,
    current_user: User = Depends(get_current_user)
):
    """Save a card in this venue's Mercado Pago account, after explicit consent.

    The card number never reaches us: the app tokenizes it with the venue's public
    key. Mercado Pago keeps the card; we keep brand, last four, expiry and the
    consent record.
    """
    if card_in.consent_version != CARD_CONSENT_VERSION:
        raise APIError.validation_error(
            "Review the updated card storage terms", details={"consent_version": ["outdated"]})
    if not venue_accounts.mercadopago_purchases_enabled():
        raise APIError.validation_error("Saved cards are not available")
    dpe = get_dpe_client()
    account = await venue_accounts.connected_account(database, card_in.bar_id)
    credential = await venue_accounts.usable_credential(database, dpe, account) if account else None
    if not credential:
        raise venue_accounts.venue_payments_unavailable()
    seller_id = account["seller_user_id"]
    customer = await customer_for_payment(database, current_user.id)
    # Customers live in the seller's account: one from an earlier seller is unknown to this one.
    earlier = await database.fetch_one(PaymentCard.__table__.select().where(
        PaymentCard.user_id == current_user.id, PaymentCard.bar_id == card_in.bar_id,
        PaymentCard.provider == venue_accounts.PROVIDER,
        PaymentCard.provider_seller_id == seller_id,
        PaymentCard.provider_customer_id.isnot(None)))
    key = hashlib.sha256(f"mpcard:{current_user.id}:{card_in.bar_id}:{card_in.card_token}".encode()).hexdigest()
    customer_id = earlier["provider_customer_id"] if earlier else None
    # Recorded first: if the outcome is lost, the worker removes the provider's copy.
    attempt_id = await card_saves.begin(database, current_user.id, card_in.bar_id, customer_id)
    try:
        result = await dpe.mercadopago_save_card(
            credential, card_in.card_token, customer, key, customer_id=customer_id)
    except httpx.HTTPError:
        raise_payment_error({"status": "error", "http_status": 503, "message": "Payment service unavailable"})
    if card_saves.was_rejected(result):
        await card_saves.settle(database, attempt_id)
    if result.get("error_code") in venue_accounts.SELLER_ERRORS:
        await venue_accounts.mark_needs_reconnection(
            database, card_in.bar_id, result["error_code"], credential)
    raise_payment_error(result)
    provider_card_id = str(result.get("card_id") or "")
    if not provider_card_id or not result.get("last_four") or not result.get("brand"):
        raise APIError.server_error("Payment provider did not return a saved card")
    reference = card_saves.card_reference(card_in.bar_id, provider_card_id)
    now = datetime.utcnow()
    try:
        async with database.transaction():
            await database.fetch_one(User.__table__.select().where(User.id == current_user.id).with_for_update())
            existing = await database.fetch_one(PaymentCard.__table__.select().where(
                PaymentCard.card_token == reference))
            if existing:
                if existing["user_id"] != current_user.id:
                    raise APIError.conflict("Card already added")
                # This seller just confirmed it holds the card: repair an unknown or older owner.
                await database.execute(PaymentCard.__table__.update().where(
                    PaymentCard.id == existing["id"]).values(
                    provider_seller_id=seller_id, provider_customer_id=result["customer_id"],
                    updated_at=now))
                await card_saves.settle(database, attempt_id)
                return _card_payload(
                    {**existing, "provider_seller_id": seller_id, "updated_at": now}, seller_id=seller_id)
            card_id = await database.execute(PaymentCard.__table__.insert().values(
                user_id=current_user.id, card_token=reference, last_four=result["last_four"],
                brand=result["brand"], exp_month=result.get("exp_month") or 1,
                exp_year=result.get("exp_year") or now.year, is_default=0,
                provider=venue_accounts.PROVIDER, bar_id=card_in.bar_id, provider_seller_id=seller_id,
                provider_customer_id=result["customer_id"], provider_card_id=provider_card_id,
                issuer_id=result.get("issuer_id"), consent_version=card_in.consent_version,
                consented_at=now, created_at=now, updated_at=now))
            await card_saves.settle(database, attempt_id)
    except (sqlite3.IntegrityError, sqlalchemy.exc.IntegrityError, UniqueViolationError):
        raise APIError.conflict("Card already added") from None
    created = await database.fetch_one(PaymentCard.__table__.select().where(PaymentCard.id == card_id))
    return _card_payload(created, seller_id=seller_id)


@cards_router.get("", response_model=list[CardResponse])
async def list_cards(
    current_user: User = Depends(get_current_user)
):
    """List all saved credit cards for the current user."""
    query = PaymentCard.__table__.select().where(
        PaymentCard.user_id == current_user.id
    ).order_by(PaymentCard.created_at.desc())

    cards = await database.fetch_all(query)
    bar_ids = {card["bar_id"] for card in cards if card["bar_id"]}
    names, sellers = {}, {}
    if bar_ids:
        sellers = await venue_accounts.sellers_by_bar(database, bar_ids)
        rows = await database.fetch_all(BarModel.__table__.select().where(BarModel.id.in_(bar_ids)))
        names = {row["id"]: row["name"] for row in rows}
    return [_card_payload(card, names.get(card["bar_id"]), sellers.get(card["bar_id"])) for card in cards]


@cards_router.delete("/{card_id}", status_code=204)
async def delete_card(
    card_id: int,
    current_user: User = Depends(get_current_user)
):
    """Delete a saved card; a Mercado Pago card is removed at the provider first."""
    query = PaymentCard.__table__.select().where(
        PaymentCard.id == card_id,
        PaymentCard.user_id == current_user.id
    )
    existing = await database.fetch_one(query)
    if not existing:
        raise APIError.not_found("Card not found")

    if existing["provider"] == venue_accounts.PROVIDER:
        dpe = get_dpe_client()
        account = await venue_accounts.connected_account(database, existing["bar_id"])
        # Known to be held by an earlier seller, which this credential cannot reach. With
        # an unknown seller the provider is still asked: it answers "not found" if not its own.
        if account and existing["provider_seller_id"] not in (None, account["seller_user_id"]):
            account = None
        credential = await venue_accounts.usable_credential(database, dpe, account) if account else None
        if credential and existing["provider_customer_id"] and existing["provider_card_id"]:
            try:
                result = await dpe.mercadopago_delete_card(
                    credential, existing["provider_customer_id"], existing["provider_card_id"])
            except httpx.HTTPError:
                result = {"status": "error", "error_code": "SERVER_UNAVAILABLE", "http_status": 503}
            code = result.get("error_code")
            if result.get("status") == "error" and code not in venue_accounts.SELLER_ERRORS \
                    and code != "NOT_FOUND":
                # Keep the row so the user can retry: never claim a card is gone while the provider still holds it.
                raise APIError(status_code=503, error_code=ErrorCode.SERVER_UNAVAILABLE,
                               message="Could not remove the card right now; try again")
            if code in venue_accounts.SELLER_ERRORS:
                await venue_accounts.mark_needs_reconnection(
                    database, existing["bar_id"], code, credential)
                logging.getLogger(__name__).warning(
                    "Card %s removed locally; venue %s authorization unusable", card_id, existing["bar_id"])
        else:
            logging.getLogger(__name__).warning(
                "Card %s removed locally; venue %s is not connected to its seller", card_id, existing["bar_id"])

    delete_query = PaymentCard.__table__.delete().where(PaymentCard.id == card_id)
    await database.execute(delete_query)
