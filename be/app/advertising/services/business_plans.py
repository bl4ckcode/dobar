import json
import logging
import os
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from uuid import uuid4

from dateutil.relativedelta import relativedelta
from sqlalchemy import select

from app.advertising.models import AdvertisingSubscription, BusinessPlanPurchase, RegionPricing
from app.advertising.pricing import DEFAULT_CREDITS, ensure_credits
from app.bars_and_restaurants.models.relational_models import Bar
from app.database import database
from app.errors import APIError, ErrorCode
from app.payment.dpe_client import get_dpe_client

purchases = BusinessPlanPurchase.__table__
subscriptions = AdvertisingSubscription.__table__
rates = RegionPricing.__table__
MONTHLY = {"pro": 4900, "master": 24900, "vip": 74900}
PRO_MONTHLY = {"master": 19900, "vip": 59900}
TTL = timedelta(minutes=30)


def enabled():
    return os.getenv("MERCADOPAGO_PLANS_ENABLED", "").lower() == "true"


def guard_legacy():
    if enabled():
        raise APIError.conflict("Use a nova tela de planos do estabelecimento.")


def offer(plan, cycle, pro, now):
    months = 12 if cycle == "annual" else 1
    list_cents = MONTHLY[plan] * months
    pro_cents = PRO_MONTHLY[plan] * months if plan in PRO_MONTHLY else None
    covered = pro and utc(pro) >= now + relativedelta(months=months - 1)
    return {
        "plan": plan,
        "cycle": cycle,
        "list_cents": list_cents,
        "pro_cents": pro_cents,
        "amount_cents": pro_cents if pro_cents and covered else list_cents,
    }


def utc(value):
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


async def lock_bar(bar_id):
    country = await database.fetch_val(select(Bar.country_code).where(Bar.id == bar_id).with_for_update())
    if country != "BR":
        raise APIError.forbidden("Planos disponíveis apenas para estabelecimentos no Brasil.")


async def active_pro(bar_id, now):
    return await database.fetch_one(
        purchases.select()
        .where(
            purchases.c.bar_id == bar_id,
            purchases.c.plan == "pro",
            purchases.c.status == "approved",
            purchases.c.ends_at > now,
        )
        .order_by(purchases.c.ends_at.desc())
        .limit(1)
    )


async def pro_until(bar_id, now):
    purchase = await active_pro(bar_id, now)
    return purchase["ends_at"] if purchase else None


async def pricing():
    result = await database.fetch_one(
        rates.select().where(rates.c.region_code == "BR", rates.c.currency == "BRL")
    )
    if not result:
        raise APIError(503, ErrorCode.SERVER_UNAVAILABLE, "Planos indisponíveis.")
    return result


def credits(region, plan):
    key = getattr(plan, "value", plan)
    value = region[f"{key}_credits"]
    return ensure_credits(json.loads(value) if isinstance(value, str) else value)


async def refresh_subscription(row, now):
    if not row or not dict(row).get("prepaid_reference"):
        return row
    end = utc(row["next_billing_date"])
    start = utc(row["billing_cycle_start"])
    if now < end and now < start + relativedelta(months=1):
        return row
    reference = row["prepaid_reference"]
    region = await pricing()
    if now >= end:
        changes = dict(
            tier="regular",
            monthly_fee=0,
            credits=dict(DEFAULT_CREDITS),
            commission_rate=region["regular_commission"],
            prepaid_reference=None,
            billing_cycle_start=now,
            next_billing_date=None,
        )
    else:
        anchor = await database.fetch_val(
            select(purchases.c.starts_at).where(purchases.c.reference == reference)
        )
        anchor = utc(anchor)
        period = anchor + relativedelta(months=relativedelta(now, anchor).months)
        if period <= start:
            return row
        changes = dict(credits=credits(region, row["tier"]), billing_cycle_start=period)
    await database.execute(
        subscriptions.update()
        .where(
            subscriptions.c.prepaid_reference == reference,
            subscriptions.c.billing_cycle_start == row["billing_cycle_start"],
        )
        .values(**changes, updated_at=now)
    )
    return await database.fetch_one(subscriptions.select().where(subscriptions.c.id == row["id"]))


async def current_ad(bar_id, now):
    row = await database.fetch_one(subscriptions.select().where(subscriptions.c.bar_id == bar_id))
    return await refresh_subscription(row, now)


async def latest(bar_id):
    return await database.fetch_one(
        purchases.select()
        .where(purchases.c.bar_id == bar_id)
        .order_by(purchases.c.created_at.desc())
        .limit(1)
    )


def status_of(row, now):
    if not row:
        return None
    if row["status"] == "pending" and utc(row["created_at"]) + TTL <= now:
        return "expired"
    return row["status"]


async def catalog(bar_id):
    now = datetime.now(timezone.utc)
    pro = await pro_until(bar_id, now)
    ad = await current_ad(bar_id, now)
    purchase = await latest(bar_id)
    status = status_of(purchase, now)
    pending = status == "pending"
    return {
        "enabled": enabled(),
        "pro_until": utc(pro) if pro else None,
        "tier": ad["tier"] if ad else "regular",
        "tier_until": utc(ad["next_billing_date"]) if ad and ad["next_billing_date"] else None,
        "pending": pending,
        "pending_plan": purchase["plan"] if pending else None,
        "pending_cycle": purchase["cycle"] if pending else None,
        "last_status": status,
        "offers": [offer(plan, cycle, pro, now) for plan in MONTHLY for cycle in ("monthly", "annual")],
    }


async def checkout(bar_id, choice):
    if not enabled():
        raise APIError(503, ErrorCode.SERVER_UNAVAILABLE, "Compra de planos indisponível.")
    async with database.transaction():
        await lock_bar(bar_id)
        now = datetime.now(timezone.utc)
        pro = await pro_until(bar_id, now)
        ad = await current_ad(bar_id, now)
        active = bool(pro) if choice.plan == "pro" else ad and ad["tier"] != "regular"
        if active:
            raise APIError.conflict("Já existe um plano ativo.")
        if choice.plan != "pro":
            await pricing()
        quote = offer(choice.plan, choice.cycle, pro, now)
        amount = quote["amount_cents"]
        if choice.pro_pricing != (amount < quote["list_cents"]):
            raise APIError.conflict("O preço mudou. Atualize os planos.")
        previous = await latest(bar_id)
        if status_of(previous, now) == "pending":
            if (previous["plan"], previous["cycle"], previous["amount_cents"]) == (
                choice.plan,
                choice.cycle,
                amount,
            ):
                return {"checkout_url": previous["checkout_url"]}
            raise APIError.conflict("Já existe uma compra pendente.")
        reference = str(uuid4())
        url = await get_dpe_client().plan_checkout(reference, choice.plan, choice.cycle, amount)
        await database.execute(
            purchases.insert().values(
                reference=reference,
                bar_id=bar_id,
                plan=choice.plan,
                cycle=choice.cycle,
                amount_cents=amount,
                checkout_url=url,
                created_at=now,
                status="pending",
            )
        )
        return {"checkout_url": url}


async def activate_ad(row, now, end):
    region = await pricing()
    ad = await current_ad(row["bar_id"], now)
    if ad and ad["tier"] != "regular":
        return False
    plan = row["plan"]
    values = dict(
        tier=plan,
        status="active",
        region_code="BR",
        monthly_fee=Decimal(row["amount_cents"]) / (1200 if row["cycle"] == "annual" else 100),
        commission_rate=region[f"{plan}_commission"],
        credits=row["suspended_credits"] if row["suspended_credits"] is not None else credits(region, plan),
        billing_cycle_start=utc(row["starts_at"]) if row["starts_at"] else now,
        next_billing_date=end,
        prepaid_reference=row["reference"],
        updated_at=now,
    )
    query = (
        subscriptions.update().where(subscriptions.c.id == ad["id"])
        if ad
        else subscriptions.insert().values(bar_id=row["bar_id"])
    )
    await database.execute(query.values(**values))
    return True


async def flag_duplicate(row, payment_id):
    ids = row["review_payment_ids"] or []
    if payment_id in ids:
        return
    changes = {"review_payment_ids": [*ids, payment_id]}
    if not row["payment_id"]:
        changes.update(status="in_mediation", checkout_url=None, payment_id=payment_id)
    await database.execute(
        purchases.update().where(purchases.c.reference == row["reference"]).values(**changes)
    )
    logging.getLogger(__name__).error("Duplicate plan payment requires review for bar %s", row["bar_id"])


async def reconcile(event):
    reference = str(event.reference)
    async with database.transaction():
        row = await database.fetch_one(
            purchases.select().where(purchases.c.reference == reference).with_for_update()
        )
        if not row:
            raise APIError.not_found("Compra não encontrada.")
        if event.currency != "BRL" or row["amount_cents"] != event.amount_cents:
            raise APIError.conflict("Valor divergente.")
        if row["payment_id"] and row["payment_id"] != event.payment_id:
            if event.status == "approved":
                await flag_duplicate(row, event.payment_id)
            return
        if row["status"] in ("refunded", "charged_back") or row["status"] == event.status:
            return
        await lock_bar(row["bar_id"])
        now = datetime.now(timezone.utc)
        changes = {"status": event.status}
        if event.status == "approved":
            if event.payment_id in (row["review_payment_ids"] or []):
                return
            end = (
                utc(row["ends_at"])
                if row["ends_at"]
                else now + relativedelta(months=12 if row["cycle"] == "annual" else 1)
            )
            if row["plan"] == "pro":
                if await pro_until(row["bar_id"], now):
                    return await flag_duplicate(row, event.payment_id)
            elif end > now and not await activate_ad(row, now, end):
                return await flag_duplicate(row, event.payment_id)
            changes.update(
                payment_id=event.payment_id,
                starts_at=row["starts_at"] or now,
                ends_at=end,
                checkout_url=None,
                suspended_credits=None,
            )
        elif event.status in ("refunded", "charged_back", "in_mediation"):
            changes.update(payment_id=event.payment_id, checkout_url=None)
            if row["plan"] != "pro":
                if event.status == "in_mediation":
                    changes["suspended_credits"] = await database.fetch_val(
                        select(subscriptions.c.credits)
                        .where(subscriptions.c.prepaid_reference == reference)
                        .with_for_update()
                    )
                await database.execute(
                    subscriptions.update()
                    .where(subscriptions.c.prepaid_reference == reference)
                    .values(next_billing_date=now)
                )
                await current_ad(row["bar_id"], now)
        elif row["payment_id"] or event.status not in ("rejected", "cancelled"):
            return
        await database.execute(purchases.update().where(purchases.c.reference == reference).values(**changes))

