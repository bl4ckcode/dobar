"""Venue payment account routes (Mercado Pago Split 1:1). Spec: .specs/payment-provider/M01."""

import hmac
import os
from datetime import datetime
from typing import Optional
from urllib.parse import urlencode

from fastapi import APIRouter, Depends, Header, Query
from fastapi.responses import JSONResponse, RedirectResponse
from pydantic import BaseModel

from app.auth.dependencies import get_current_user
from app.auth.rbac_middleware import BarAuthContext, require_bar_permission, require_bar_role
from app.auth.rbac_models import BarRole, Permission
from app.database import database
from app.errors import APIError

from . import venue_accounts as accounts
from .dpe_client import DPE_SERVICE_SECRET, get_dpe_client

venue_account_router = APIRouter(tags=["Venue payment accounts"])


class VenuePaymentAccountResponse(BaseModel):
    provider: str
    status: str  # connected | needs_reconnection | disconnected | not_connected
    purchases_enabled: bool
    seller_user_id: Optional[str] = None
    live_mode: bool = False
    connected_at: Optional[datetime] = None
    expires_at: Optional[datetime] = None


class CheckoutPaymentConfig(BaseModel):
    provider: str  # mercadopago | pagarme
    available: bool
    public_key: Optional[str] = None  # the venue's Mercado Pago public key, for card tokenization
    saved_cards: bool


class ConnectResponse(BaseModel):
    authorization_url: str


@venue_account_router.get("/bars/{bar_id}/payment-account", response_model=VenuePaymentAccountResponse)
async def get_venue_payment_account(
    bar_id: int,
    auth: BarAuthContext = Depends(require_bar_permission(Permission.BILLING_VIEW)),
):
    return await accounts.account_status(database, bar_id)


@venue_account_router.get("/bars/{bar_id}/payment-config", response_model=CheckoutPaymentConfig)
async def get_checkout_payment_config(bar_id: int, current_user=Depends(get_current_user)):
    """Any signed-in customer may read this: a public key is meant for the app."""
    return await accounts.checkout_config(database, bar_id)


@venue_account_router.post(
    "/bars/{bar_id}/payment-account/mercadopago/connect", response_model=ConnectResponse
)
async def connect_mercadopago(
    bar_id: int,
    auth: BarAuthContext = Depends(require_bar_role(BarRole.OWNER)),
):
    url = await accounts.start_mercadopago_connection(database, get_dpe_client(), bar_id, auth.user.id)
    return ConnectResponse(authorization_url=url)


@venue_account_router.delete(
    "/bars/{bar_id}/payment-account/mercadopago", response_model=VenuePaymentAccountResponse
)
async def disconnect_mercadopago(
    bar_id: int,
    auth: BarAuthContext = Depends(require_bar_role(BarRole.OWNER)),
):
    await accounts.disconnect(database, bar_id)
    return await accounts.account_status(database, bar_id)


def _callback_result(result: str, bar_id: Optional[int] = None, reason: Optional[str] = None):
    params = {"mercadopago": result}
    if bar_id is not None:
        params["bar_id"] = str(bar_id)
    if reason:
        params["reason"] = reason
    # Fixed, configured destination: the callback never redirects to a caller-supplied URL.
    target = os.getenv("MP_CONNECT_RETURN_URL")
    if target:
        separator = "&" if "?" in target else "?"
        return RedirectResponse(f"{target}{separator}{urlencode(params)}", status_code=302)
    return JSONResponse(params, status_code=200 if result == "connected" else 400)


@venue_account_router.get("/payments/mercadopago/callback", include_in_schema=False)
async def mercadopago_callback(
    code: Optional[str] = Query(None, max_length=512),
    state: Optional[str] = Query(None, max_length=256),
    error: Optional[str] = Query(None, max_length=100),
):
    """Mercado Pago redirects the owner's browser here (MP_REDIRECT_URI).

    No session travels with the redirect: the single-use ``state`` created by
    the authenticated connect call is what binds this callback to venue and owner.
    """
    if error:
        return _callback_result("error", reason="denied")
    try:
        bar_id = await accounts.complete_mercadopago_connection(
            database, get_dpe_client(), state or "", code or ""
        )
    except accounts.VenueConnectionError as exc:
        return _callback_result("error", exc.bar_id, exc.reason)
    return _callback_result("connected", bar_id)


@venue_account_router.get(
    "/payments/internal/mercadopago/sellers/{seller_user_id}/credential", include_in_schema=False
)
async def seller_credential_for_dpe(
    seller_user_id: str,
    x_service_auth: Optional[str] = Header(None, alias="X-Service-Auth"),
):
    """DPE-only: the sealed credential it needs to re-read a webhook's payment."""
    if not x_service_auth or not hmac.compare_digest(x_service_auth, DPE_SERVICE_SECRET):
        raise APIError.unauthorized("Unauthorized service")
    credential = await accounts.credential_for_seller(database, seller_user_id)
    if not credential:
        raise APIError.not_found("Seller")
    return {"seller_credential": credential}
