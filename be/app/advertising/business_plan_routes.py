import hmac
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Depends, Header
from pydantic import BaseModel, ConfigDict, Field, StrictBool

from app.auth.rbac_middleware import BarAuthContext, require_bar_admin_or_above
from app.errors import APIError
from app.payment.dpe_client import DPE_SERVICE_SECRET
from app.bars_and_restaurants.drink_categories import HIGHLIGHT_CATEGORIES
from .services import business_plans, plan_allowances

router = APIRouter(tags=["Business plans"])
manager = require_bar_admin_or_above()


class PlanChoice(BaseModel):
    model_config = ConfigDict(extra="forbid")
    plan: Literal["pro", "master", "vip"]
    cycle: Literal["monthly", "annual"]
    pro_pricing: StrictBool


class HighlightRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    category: Literal[tuple(HIGHLIGHT_CATEGORIES)]


class PlanPayment(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reference: UUID
    payment_id: str = Field(pattern=r"^[0-9]{1,64}$")
    status: str
    amount_cents: int = Field(gt=0, strict=True)
    currency: str


@router.get("/advertising/business-plans")
async def get_business_plans(auth: BarAuthContext = Depends(manager)):
    return {
        **await business_plans.catalog(auth.bar_id),
        "allowances": await plan_allowances.summary(auth.bar_id),
    }


@router.post("/advertising/business-plans/highlight")
async def create_highlight(request: HighlightRequest, auth: BarAuthContext = Depends(manager)):
    return await plan_allowances.create_highlight(auth.bar_id, request.category)


@router.post("/advertising/business-plans/checkout")
async def start_checkout(choice: PlanChoice, auth: BarAuthContext = Depends(manager)):
    return await business_plans.checkout(auth.bar_id, choice)


@router.post("/payments/internal/mercadopago/plans", include_in_schema=False)
async def receive_payment(event: PlanPayment, x_service_auth: str = Header("")):
    if (
        not DPE_SERVICE_SECRET
        or DPE_SERVICE_SECRET == "dev-secret"
        or not hmac.compare_digest(x_service_auth, DPE_SERVICE_SECRET)
    ):
        raise APIError.unauthorized()
    await business_plans.reconcile(event)
    return {"status": "received"}
