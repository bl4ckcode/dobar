from contextlib import asynccontextmanager
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from zoneinfo import ZoneInfo

from dateutil.relativedelta import relativedelta
from sqlalchemy import func, select

from app.advertising.models import AdvertisingCampaign, BusinessAllowanceUse
from app.advertising.pricing import CAMPAIGN_TYPE_BY_PLACEMENT
from app.advertising.schemas import BudgetTypeEnum, CampaignTypeEnum, ExtendedTargeting
from app.advertising.services import business_plans
from app.bars_and_restaurants.drink_categories import HIGHLIGHT_CATEGORIES
from app.bars_and_restaurants.models.relational_models import Bar
from app.database import database
from app.errors import APIError

uses = BusinessAllowanceUse.__table__
campaigns = AdvertisingCampaign.__table__
LIMITS = {
    "free": {"scan": 2, "campaign": 0, "highlight": 0},
    "pro": {"scan": 10, "campaign": 2, "highlight": 1},
}
CAMPAIGN_TYPES = ("featured", "map")
RADIUS_KM = 35
RUN = timedelta(days=7)
LOCAL = ZoneInfo("America/Sao_Paulo")
EXHAUSTED = {
    "scan": "Você usou todas as leituras de cardápio com IA deste período.",
    "campaign": "Você usou todas as campanhas incluídas no Dobar Pro neste período.",
    "highlight": "Você já usou o destaque incluído no Dobar Pro neste período.",
}


async def period(bar_id, now):
    pro = await business_plans.active_pro(bar_id, now)
    if pro:
        anchor = business_plans.utc(pro["starts_at"])
        elapsed = relativedelta(now, anchor)
        months = elapsed.years * 12 + elapsed.months
        end = min(anchor + relativedelta(months=months + 1), business_plans.utc(pro["ends_at"]))
        return "pro", anchor + relativedelta(months=months), end
    start = now.astimezone(LOCAL).replace(day=1, hour=0, minute=0, second=0, microsecond=0)
    return "free", start.astimezone(timezone.utc), (start + relativedelta(months=1)).astimezone(timezone.utc)


async def used(bar_id, kind, start):
    return await database.fetch_val(
        select(func.count(uses.c.id)).where(
            uses.c.bar_id == bar_id, uses.c.kind == kind, uses.c.created_at >= start
        )
    )


async def reserve(bar_id, kind, campaign_id=None):
    async with database.transaction():
        await database.fetch_val(select(Bar.id).where(Bar.id == bar_id).with_for_update())
        now = datetime.now(timezone.utc)
        plan, start, _ = await period(bar_id, now)
        limit = LIMITS[plan][kind]
        if not limit:
            raise APIError.forbidden("Este recurso requer Dobar Pro ativo.")
        if await used(bar_id, kind, start) >= limit:
            raise APIError.plan_limit_reached(EXHAUSTED[kind])
        return await database.execute(
            uses.insert().values(bar_id=bar_id, kind=kind, campaign_id=campaign_id, created_at=now)
        )


@asynccontextmanager
async def menu_scan(bar_id):
    if not business_plans.enabled():
        yield
        return
    reservation = await reserve(bar_id, "scan")
    try:
        yield
    except BaseException:
        await database.execute(uses.delete().where(uses.c.id == reservation))
        raise


async def active_highlight(bar_id, now):
    row = await database.fetch_one(
        campaigns.select()
        .join(uses, uses.c.campaign_id == campaigns.c.id)
        .where(
            uses.c.bar_id == bar_id,
            uses.c.kind == "highlight",
            campaigns.c.status == "active",
            campaigns.c.end_time > now,
        )
        .order_by(campaigns.c.end_time.desc())
        .limit(1)
    )
    if not row:
        return None
    return {"category": row["targeting"]["categories"][0], "ends_at": business_plans.utc(row["end_time"])}


async def summary(bar_id):
    now = datetime.now(timezone.utc)
    plan, start, end = await period(bar_id, now)
    return {
        "plan": plan,
        "resets_at": end,
        "used": {kind: await used(bar_id, kind, start) for kind in LIMITS[plan]},
        "limits": LIMITS,
        "radius_km": RADIUS_KM,
        "run_days": RUN.days,
        "highlight_categories": HIGHLIGHT_CATEGORIES,
        "highlight": await active_highlight(bar_id, now),
    }


async def remaining_campaigns(bar_id):
    plan, start, _ = await period(bar_id, datetime.now(timezone.utc))
    if plan != "pro":
        return None
    return max(0, LIMITS[plan]["campaign"] - await used(bar_id, "campaign", start))


def check_included(campaign_type, distribution, start, end, targeting):
    placements = {CAMPAIGN_TYPE_BY_PLACEMENT[d.placement] for d in distribution or [] if d.percentage}
    if campaign_type not in CAMPAIGN_TYPES or placements - {campaign_type}:
        raise APIError.bad_request("Campanhas incluídas no Pro aparecem na tela inicial ou no mapa, um espaço por campanha.")
    if targeting and targeting.radius_km > RADIUS_KM:
        raise APIError.bad_request(f"Campanhas incluídas no Pro alcançam até {RADIUS_KM} km.")
    if end and end - start > RUN:
        raise APIError.bad_request(f"Campanhas incluídas no Pro duram até {RUN.days} dias.")


async def include_campaign(bar_id, campaign, campaign_type):
    remaining = await remaining_campaigns(bar_id)
    if remaining is None:
        return None
    targeting = campaign.targeting or ExtendedTargeting()
    start = business_plans.utc(campaign.start_time)
    end = business_plans.utc(campaign.end_time) if campaign.end_time else start + RUN
    check_included(campaign_type, campaign.distribution, start, end, targeting)
    if not remaining:
        raise APIError.plan_limit_reached(EXHAUSTED["campaign"])
    return campaign.model_copy(
        update={
            "campaign_type": CampaignTypeEnum(campaign_type),
            "budget_type": BudgetTypeEnum.FIXED,
            "budget_amount": Decimal(0),
            "start_time": start,
            "end_time": end,
            "targeting": targeting,
            "distribution": [d.model_copy(update={"budget": Decimal(0)}) for d in campaign.distribution or []]
            or None,
        }
    )


async def has_location(bar_id):
    from app.bars_and_restaurants.models.nosql_models import bars_collection

    return bool(await bars_collection.find_one({"bar_id": bar_id, "location": {"$exists": True}}))


async def create_highlight(bar_id, category):
    from app.advertising.services.subscription_service import SubscriptionService

    if not await has_location(bar_id):
        raise APIError.bad_request("Cadastre o endereço do local no mapa antes de ativar o destaque.")
    subscription = await SubscriptionService.get_subscription(
        bar_id
    ) or await SubscriptionService.create_default_subscription(bar_id)
    async with database.transaction():
        reservation = await reserve(bar_id, "highlight")
        now = datetime.now(timezone.utc)
        campaign_id = await database.execute(
            campaigns.insert().values(
                subscription_id=subscription["id"],
                bar_id=bar_id,
                name="Destaque Dobar Pro",
                campaign_type="map",
                campaign_goal="discovery",
                status="active",
                budget_type="fixed",
                budget_amount=0,
                budget_spent=0,
                included_in_pro=True,
                start_time=now,
                end_time=now + RUN,
                targeting={"radius_km": RADIUS_KM, "categories": [category]},
                creative={},
                distribution=[],
                impressions=0,
                clicks=0,
                conversions=0,
                created_at=now,
                updated_at=now,
            )
        )
        await database.execute(
            uses.update().where(uses.c.id == reservation).values(campaign_id=campaign_id)
        )
    return await summary(bar_id)
